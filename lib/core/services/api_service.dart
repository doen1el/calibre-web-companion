import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:calibre_web_companion/core/exceptions/api_v1_exception.dart';
import 'package:calibre_web_companion/core/exceptions/redirect_exception.dart';
import 'package:calibre_web_companion/core/services/connection_diagnostics.dart';
import 'package:calibre_web_companion/core/services/digest_auth.dart';
import 'package:calibre_web_companion/core/services/session_reauth_service.dart';
import 'package:calibre_web_companion/core/utils/http_header_utils.dart';
import 'package:calibre_web_companion/core/utils/upload_file_name.dart';
import 'package:calibre_web_companion/features/book_view/data/datasources/book_view_remote_datasource.dart';
import 'package:html/parser.dart' as parser;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml2json/xml2json.dart';

enum AuthMethod { none, cookie, basic, auto }

class ApiService {
  static const Map<String, String> browserAcceptHeaders = {
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };

  final Logger _logger = Logger();
  HttpClient? _httpClient;
  static const _connectionTimeout = Duration(seconds: 20);
  http.Client? _client;
  String? _baseUrl;
  String? _cookie;
  String? _username;
  String? _password;
  String? _basePath;
  String? _userAgent;

  bool _allowSelfSigned = false;
  bool _isSsoSession = false;
  Future<bool>? _reauthFuture;
  final DigestAuth _digest = DigestAuth();

  static const _apiV1ServerKey = 'api_v1_server';
  // Null until the server has answered a book list request.
  bool? _usesApiV1;
  Future<bool>? _apiDetection;

  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;

  ApiService._internal();

  /// Returns the base URL with base path if available
  String getBaseUrl() {
    if (_baseUrl == null) {
      return '';
    }
    if (_basePath == null || _basePath!.isEmpty) {
      return _baseUrl!;
    } else {
      final normalizedBasePath = _basePath!.trim();
      String basePath = normalizedBasePath;

      if (basePath.startsWith('/')) {
        basePath = basePath.substring(1);
      }
      if (basePath.endsWith('/')) {
        basePath = basePath.substring(0, basePath.length - 1);
      }

      final fullUrl = basePath.isEmpty ? _baseUrl : '$_baseUrl/$basePath';

      // _logger.d('Base URL with path: $fullUrl');
      return fullUrl!;
    }
  }

  /// Returns the username or an empty string
  String getUsername() {
    return _username ?? '';
  }

  /// Returns the password or an empty string
  String getPassword() {
    return _password ?? '';
  }

  String? getUserAgent() => _userAgent;

  /// Initializes the API service with credentials from shared preferences
  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _baseUrl = prefs.getString('base_url');

    final storedCookieHeader = prefs.getString('calibre_web_cookie');
    final storedSetCookie = prefs.getString('calibre_web_session');

    if (storedCookieHeader != null && storedCookieHeader.isNotEmpty) {
      final sanitized = sanitizeCookieHeader(storedCookieHeader);
      _cookie = sanitized.isEmpty ? storedCookieHeader : sanitized;
    } else if (storedSetCookie != null && storedSetCookie.isNotEmpty) {
      final normalized = buildCookieHeaderFromSetCookie(storedSetCookie);
      _cookie = normalized.isEmpty ? storedSetCookie : normalized;
    } else {
      _cookie = null;
    }

    if (_cookie != null) {
      await prefs.setString('calibre_web_cookie', _cookie!);
    }

    _username = prefs.getString('username');
    _password = prefs.getString('password');
    _basePath = prefs.getString('base_path') ?? '';
    _userAgent = prefs.getString('user_agent'); // User Agent laden
    _allowSelfSigned = prefs.getBool('allow_self_signed') ?? false;
    _isSsoSession = prefs.getBool('is_sso_session') ?? false;
    _usesApiV1 = _storedApiVersion(prefs);

    _digest.reset();

    // Also bounds the TLS handshake, which a plain-HTTP server (https:// on
    // a Calibre-Web port) never finishes, so a login does not spin forever.
    _httpClient = HttpClient()..connectionTimeout = _connectionTimeout;
    if (_allowSelfSigned) {
      _logger.w('Allowing self-signed certificates.');
      _httpClient!.badCertificateCallback = (cert, host, port) => true;
    }
    _client?.close();
    _client = IOClient(_httpClient!);
  }

  void dispose() {
    _client!.close();
    _httpClient?.close(force: true);
  }

  http.Client _createClient() {
    final httpClient = HttpClient()..connectionTimeout = _connectionTimeout;
    if (_allowSelfSigned) {
      httpClient.badCertificateCallback = (cert, host, port) => true;
    }
    return IOClient(httpClient);
  }

  Future<void> reset() async {
    _logger.i('Resetting ApiService state.');
    _baseUrl = null;
    _cookie = null;
    _username = null;
    _password = null;
    _basePath = null;
    _userAgent = null; // Reset User Agent
    _client?.close();
    _httpClient?.close(force: true);
    _client = null;
    _httpClient = null;
    await initialize();
  }

  static const Set<String> _cookieAttributes = {
    'path',
    'expires',
    'max-age',
    'domain',
    'secure',
    'httponly',
    'samesite',
    'partitioned',
  };

  /// Build a Cookie header value from a Set-Cookie header string.
  /// Extracts all cookie-name=cookie-value pairs and joins them with '; '.
  String buildCookieHeaderFromSetCookie(String? setCookieHeader) {
    if (setCookieHeader == null || setCookieHeader.isEmpty) return '';
    final cookiePairs = <String>[];
    // package:http joins repeated headers with ',' and no space. Requiring
    // ', ' dropped every cookie but the first (#249).
    final regex = RegExp(r'(?:^|,)\s*([^=;,\s]+)=([^;,]+)');
    for (final match in regex.allMatches(setCookieHeader)) {
      final name = match.group(1);
      final value = match.group(2);
      if (name != null && value != null) {
        if (_cookieAttributes.contains(name.toLowerCase())) {
          continue;
        }
        cookiePairs.add('$name=$value');
      }
    }
    return cookiePairs.join('; ');
  }

  /// Drop attributes from an existing Cookie header, keeping every cookie.
  ///
  /// A Cookie header separates cookies with ';', a Set-Cookie header separates
  /// them with ',' and uses ';' for the attributes of a single cookie. Running
  /// one through the parser of the other keeps only the first cookie, which is
  /// fatal for SSO sessions that carry both a proxy and a Calibre-Web cookie.
  String sanitizeCookieHeader(String cookieHeader) {
    final cookies = _parseCookieHeader(
      cookieHeader,
    )..removeWhere((name, _) => _cookieAttributes.contains(name.toLowerCase()));
    return cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// Extract CSRF token from HTML using multiple fallback selectors
  String? _extractCsrfFromHtml(String html, String preferredSelector) {
    try {
      final document = parser.parse(html);
      final preferred = document.querySelector(preferredSelector);
      if (preferred != null) {
        final value = preferred.attributes['value'];
        if (value != null && value.trim().isNotEmpty) return value.trim();
      }
      const selectors = [
        'input[name="csrf_token"]',
        'input[name="csrf-token"]',
        'input[name="_csrf"]',
        'meta[name="csrf-token"]',
        'meta[name="_csrf"]',
      ];
      for (final sel in selectors) {
        final el = document.querySelector(sel);
        if (el != null) {
          final value = el.attributes['content'] ?? el.attributes['value'];
          if (value != null && value.trim().isNotEmpty) return value.trim();
        }
      }
    } catch (_) {}
    return null;
  }

  /// Parse a Cookie header string into a map
  Map<String, String> _parseCookieHeader(String cookieHeader) {
    final map = <String, String>{};
    for (final part in cookieHeader.split(';')) {
      final kv = part.trim();
      if (kv.isEmpty) continue;
      final idx = kv.indexOf('=');
      if (idx <= 0) continue;
      final k = kv.substring(0, idx).trim();
      final v = kv.substring(idx + 1).trim();
      if (k.isEmpty) continue;
      map[k] = v;
    }
    return map;
  }

  /// Makes an authenticated GET request
  /// Returns the parsed JSON response or throws an exception
  ///
  /// Parameters:
  ///
  /// - `endpoint`: The API endpoint to request
  /// - `authMethod`: The authentication method to use
  /// - `queryParams`: Optional query parameters
  Future<Map<String, dynamic>> getJson({
    String endpoint = '',
    AuthMethod authMethod = AuthMethod.basic,
    Map<String, String> queryParams = const {},
  }) async {
    var response = await get(
      endpoint: endpoint,
      authMethod: authMethod,
      queryParams: queryParams,
    );

    var parsed = _tryDecodeJsonMap(response.body);
    if (parsed != null) return parsed;

    final withoutSession = cookieWithoutCalibreWebSession(_cookie);
    if (_looksLikeHtml(response.body) && withoutSession != null) {
      _logger.w(
        'Got HTML from "$endpoint"; retrying with the remember cookie only.',
      );
      response = await get(
        endpoint: endpoint,
        authMethod: authMethod,
        queryParams: queryParams,
        extraHeaders: {'Cookie': withoutSession},
      );
      parsed = _tryDecodeJsonMap(response.body);
      if (parsed != null) return parsed;
    }

    if (_looksLikeHtml(response.body) && _canReauthenticate) {
      _logger.w(
        'Got HTML instead of JSON from "$endpoint", session likely lost; re-authenticating and retrying.',
      );
      if (await _reauthenticate()) {
        response = await get(
          endpoint: endpoint,
          authMethod: authMethod,
          queryParams: queryParams,
        );
        parsed = _tryDecodeJsonMap(response.body);
        if (parsed != null) return parsed;
      }
    }

    _logger.e('Invalid JSON from "$endpoint" (status ${response.statusCode})');
    if (_looksLikeHtml(response.body)) {
      if (_isSsoSession) {
        _logger.w('SSO session lost; requesting re-auth web view.');
        unawaited(SessionReauthService().requestReauth());
      }
      throw Exception(
        'Session not accepted by the server (received a login page instead of data).',
      );
    }
    throw const FormatException('Invalid JSON response');
  }

  bool _looksLikeHtml(String body) {
    final t = body.trimLeft().toLowerCase();
    return t.startsWith('<!doctype html') ||
        t.startsWith('<html') ||
        t.contains('name="username"') ||
        t.contains('id="login"');
  }

  bool _isHtmlContentType(String? contentType) =>
      contentType?.toLowerCase().contains('text/html') ?? false;

  bool get _hasStoredCredentials =>
      (_username?.isNotEmpty ?? false) && (_password?.isNotEmpty ?? false);

  bool get _canReauthenticate =>
      _hasStoredCredentials || cookieWithoutCalibreWebSession(_cookie) != null;

  /// Calibre-Web's "Strong" session protection drops the whole session as
  /// soon as the client IP or User-Agent differs from the login (a phone
  /// switching between IPv4 and IPv6 is enough). A request that carries only
  /// the remember cookie is logged in again from it in that same request, so
  /// this returns the cookie header minus the Flask session, or null when
  /// there is no remember cookie to fall back on (#83, #154).
  static String? cookieWithoutCalibreWebSession(String? cookieHeader) {
    if (cookieHeader == null || cookieHeader.isEmpty) return null;
    const rememberSuffix = 'remember_token';
    final cookies = <String, String>{};
    for (final part in cookieHeader.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      cookies[part.substring(0, idx).trim()] = part.substring(idx + 1).trim();
    }
    String? remember;
    for (final name in cookies.keys) {
      if (name.endsWith(rememberSuffix) && cookies[name]!.isNotEmpty) {
        remember = name;
        break;
      }
    }
    if (remember == null) return null;
    // COOKIE_PREFIX applies to both cookie names.
    final prefix = remember.substring(
      0,
      remember.length - rememberSuffix.length,
    );
    if (cookies.remove('${prefix}session') == null) return null;
    return cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  Future<bool> _reauthenticate() async {
    if (!_canReauthenticate) return false;

    final inFlight = _reauthFuture;
    if (inFlight != null) return inFlight;

    final future = _performReauthentication();
    _reauthFuture = future;
    try {
      return await future;
    } finally {
      _reauthFuture = null;
    }
  }

  Future<bool> _performReauthentication() async {
    if (await _renewSessionFromRememberCookie()) return true;
    if (!_hasStoredCredentials) return false;
    try {
      if (await usesApiV1()) {
        await loginApiV1(_username!, _password!);
        _logger.i('Re-authentication successful');
        return true;
      }
      final response = await post(
        endpoint: '/login',
        body: {
          'username': _username!,
          'password': _password!,
          'remember_me': 'on',
        },
        authMethod: AuthMethod.none,
        contentType: 'application/x-www-form-urlencoded',
        useCsrf: true,
      );

      final ok =
          (response.statusCode == 200 || response.statusCode == 302) &&
          !response.body.contains('flash_danger');
      final setCookie = response.headers['set-cookie'];
      if (ok && setCookie != null && setCookie.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('calibre_web_session', setCookie);
        await initialize();
        _logger.i('Re-authentication successful');
        return true;
      }
      _logger.w('Re-authentication failed (status ${response.statusCode})');
      return false;
    } catch (e) {
      _logger.e('Re-authentication error: $e');
      return false;
    }
  }

  Future<bool> _renewSessionFromRememberCookie() async {
    final withoutSession = cookieWithoutCalibreWebSession(_cookie);
    if (withoutSession == null) return false;
    try {
      // get() merges the new session cookie the server answers with.
      final response = await probeBookList(
        extraHeaders: {'Cookie': withoutSession},
      );
      final ok =
          response.statusCode == 200 &&
          _tryDecodeJsonMap(response.body) != null;
      _logger.i('Session renewal from the remember cookie: $ok');
      return ok;
    } catch (e) {
      _logger.w('Session renewal from the remember cookie failed: $e');
      return false;
    }
  }

  bool? _storedApiVersion(SharedPreferences prefs) {
    final stored = prefs.getString(_apiV1ServerKey);
    final url = getBaseUrl();
    if (url.isEmpty) return null;
    if (stored == 'v1 $url') return true;
    if (stored == 'classic $url') return false;
    return null;
  }

  Future<void> _rememberApiVersion(bool usesV1) async {
    if (_usesApiV1 == usesV1) return;
    _usesApiV1 = usesV1;
    _logger.i('Server uses ${usesV1 ? '/api/v1' : 'the classic endpoints'}');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _apiV1ServerKey,
      '${usesV1 ? 'v1' : 'classic'} ${getBaseUrl()}',
    );
  }

  /// Whether the server dropped Calibre-Web's classic endpoints in favour of
  /// `/api/v1`, as Calibre-Web Automated 5.0 did (#251).
  ///
  /// Decided by the missing `/ajax/listbooks`, not by the presence of
  /// `/api/v1`: Calibre-Web-NextGen has both and keeps the classic path.
  Future<bool> usesApiV1() async {
    await _ensureInitialized();
    final known = _usesApiV1;
    if (known != null) return known;

    final prefs = await SharedPreferences.getInstance();
    final serverType = prefs.getString('server_type');
    if (serverType != null && serverType != 'calibreWeb') return false;

    return _apiDetection ??= _detectApiVersion().whenComplete(
      () => _apiDetection = null,
    );
  }

  /// OPDS needs a password unless a proxy signs the user in, so accounts
  /// without one read shelves through the session on `/api/v1` servers.
  Future<T> opdsOrApiV1<T>(
    Future<T> Function() opds,
    Future<T> Function() apiV1,
  ) async {
    try {
      return await opds();
    } catch (e) {
      if (getPassword().isNotEmpty || !await usesApiV1()) rethrow;
      _logger.i('OPDS is not accessible without a password, using /api/v1');
      return apiV1();
    }
  }

  /// Makes the next request find out again. A login must not rely on what the
  /// server was before an upgrade or downgrade.
  Future<void> forgetApiVersion() async {
    _usesApiV1 = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_apiV1ServerKey);
  }

  /// Reads `"<status> <body>"` of `/api/v1/auth/me`; null when the answer did
  /// not come from that API.
  static bool? signedInFromAuthMe(String answer) {
    final separator = answer.indexOf(' ');
    if (separator < 0) return null;
    final Object? body;
    try {
      body = json.decode(answer.substring(separator + 1));
    } on FormatException {
      return null;
    }
    if (body is! Map) return null;
    return switch (answer.substring(0, separator)) {
      '200' when body['role'] is Map => true,
      '401' when body['error'] is Map => false,
      _ => null,
    };
  }

  Future<bool> _detectApiVersion() async {
    try {
      await probeBookList();
    } catch (e) {
      _logger.w('Could not detect the server API: $e');
    }
    return _usesApiV1 ?? false;
  }

  /// Requests a single book from whichever book list the server has. Also
  /// notices when the server was upgraded or downgraded in the meantime.
  Future<http.Response> probeBookList({
    AuthMethod authMethod = AuthMethod.cookie,
    bool followRedirects = true,
    Map<String, String> extraHeaders = const {},
  }) async {
    await _ensureInitialized();

    Future<http.Response> request(bool v1) => get(
      endpoint: v1 ? '/api/v1/books' : '/ajax/listbooks',
      authMethod: authMethod,
      queryParams: v1 ? const {'per_page': '1'} : const {'limit': '1'},
      followRedirects: followRedirects,
      extraHeaders: extraHeaders,
      checkStatus: false,
    );

    final triedV1 = _usesApiV1 ?? false;
    final response = await request(triedV1);

    if (response.statusCode == 200 && !_looksLikeHtml(response.body)) {
      await _rememberApiVersion(triedV1);
    } else if (response.statusCode == 404) {
      if (triedV1) {
        final classic = await request(false);
        if (classic.statusCode != 404) {
          await _rememberApiVersion(false);
          return classic;
        }
      } else if (await _hasApiV1()) {
        await _rememberApiVersion(true);
        return request(true);
      }
    }
    return response;
  }

  Future<bool> _hasApiV1() async {
    final response = await get(
      endpoint: '/api/v1/health',
      authMethod: AuthMethod.cookie,
      checkStatus: false,
    );
    return response.statusCode == 200 &&
        _tryDecodeJsonMap(response.body)?['api'] == 'v1';
  }

  Future<void> _storeCookies(http.BaseResponse response) async {
    final setCookie = response.headers['set-cookie'];
    if (setCookie == null) return;
    final merged = mergeCookieHeaders(
      _cookie ?? '',
      buildCookieHeaderFromSetCookie(setCookie),
    );
    if (merged.trim().isEmpty) return;
    _cookie = merged;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('calibre_web_cookie', merged);
  }

  /// Signs in through `/api/v1`. Throws [ApiV1Exception] when refused.
  Future<void> loginApiV1(String username, String password) async {
    await _ensureInitialized();
    // A session that is still valid would be answered with its own account
    // instead of the one signing in. Proxy cookies have to stay.
    final cookies = _parseCookieHeader(
      cookieWithoutCalibreWebSession(_cookie) ?? _cookie ?? '',
    )..removeWhere(
      (name, _) => name == 'session' || name.endsWith('remember_token'),
    );
    _cookie = cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

    await requestApiV1(
      'POST',
      '/auth/login',
      body: {'username': username, 'password': password, 'remember': true},
      allowReauth: false,
    );
  }

  Future<String> _fetchApiV1CsrfToken() async {
    // get() keeps the session cookie the token belongs to.
    final response = await get(
      endpoint: '/api/v1/auth/csrf',
      authMethod: AuthMethod.cookie,
      checkStatus: false,
    );
    final token = _tryDecodeJsonMap(response.body)?['csrf_token'];
    if (response.statusCode != 200 || token is! String) {
      throw Exception('Failed to fetch CSRF token: ${response.statusCode}');
    }
    return token;
  }

  /// Calls [path] below `/api/v1` and returns the decoded JSON, or null for an
  /// empty answer. Throws [ApiV1Exception] with the server's reason on errors.
  Future<dynamic> requestApiV1(
    String method,
    String path, {
    Map<String, String> queryParams = const {},
    Map<String, dynamic>? body,
    http.MultipartFile Function()? file,
    bool allowReauth = true,
  }) async {
    await _ensureInitialized();
    final uri = _buildUri(endpoint: '/api/v1$path', queryParams: queryParams);

    Future<http.Response> send() async {
      final csrfToken = method == 'GET' ? null : await _fetchApiV1CsrfToken();
      final headers = {
        ...getAuthHeaders(authMethod: AuthMethod.cookie),
        'Accept': 'application/json',
        if (csrfToken != null) 'X-CSRFToken': csrfToken,
        if (_userAgent != null) 'User-Agent': _userAgent!,
        ...await resolveCustomHeaders(),
      };

      final http.BaseRequest request;
      if (file != null) {
        request = http.MultipartRequest(method, uri)..files.add(file());
      } else {
        final plain = http.Request(method, uri);
        if (method != 'GET' && method != 'DELETE') {
          plain.headers['Content-Type'] = 'application/json';
          plain.body = json.encode(body ?? const <String, dynamic>{});
        }
        request = plain;
      }
      request.headers.addAll(headers);

      final response = await http.Response.fromStream(
        await _client!.send(request),
      );
      _logger.d('$method $uri -> ${response.statusCode}');
      await _storeCookies(response);
      return response;
    }

    // An SSO proxy answers an expired session with its own HTML page.
    bool sessionLost(http.Response r) =>
        r.statusCode == 401 || (r.statusCode < 400 && _looksLikeHtml(r.body));

    var response = await send();
    if (allowReauth && sessionLost(response)) {
      if (_canReauthenticate && await _reauthenticate()) {
        response = await send();
      }
      if (sessionLost(response) && _isSsoSession) {
        _logger.w('SSO session lost; requesting re-auth web view.');
        unawaited(SessionReauthService().requestReauth());
      }
    }

    if (response.statusCode < 400) {
      if (response.body.trim().isEmpty) return null;
      if (_looksLikeHtml(response.body)) {
        throw Exception(
          'Session not accepted by the server (received a login page instead of data).',
        );
      }
      return json.decode(response.body);
    }
    throw ApiV1Exception.fromResponse(response.statusCode, response.body);
  }

  Map<String, dynamic>? _tryDecodeJsonMap(String responseBody) {
    try {
      return json.decode(responseBody) as Map<String, dynamic>;
    } catch (e) {
      _logger.w('Failed to parse JSON response: $e');

      try {
        String sanitized = responseBody;

        sanitized = sanitized.replaceAllMapped(
          RegExp(r'[\u0000-\u001F\u007F-\u009F]'),
          (match) => '',
        );

        return json.decode(sanitized) as Map<String, dynamic>;
      } catch (sanitizationError) {
        _logger.e('Error during sanitization process: $sanitizationError');
        return null;
      }
    }
  }

  /// Makes an authenticated GET request and converts XML response to JSON using Parker format
  /// Returns the parsed JSON response or throws an exception
  ///
  /// Parameters:
  ///
  /// - `endpoint`: The API endpoint to request
  /// - `authMethod`: The authentication method to use
  /// - `queryParams`: Optional query parameters
  Future<Map<String, dynamic>> getXmlAsJson({
    String endpoint = '',
    AuthMethod authMethod = AuthMethod.basic,
    Map<String, String> queryParams = const {},
  }) async {
    final transformer = Xml2Json();

    final response = await get(
      endpoint: endpoint,
      authMethod: authMethod,
      queryParams: queryParams,
    );
    try {
      transformer.parse(response.body);

      final String jsonString = transformer.toParkerWithAttrs();

      return json.decode(jsonString) as Map<String, dynamic>;
    } catch (e) {
      _logger.e('Failed to parse JSON response: $e');

      _logger.d('Response body: ${response.body}...');
      throw FormatException('Invalid JSON response: $e');
    }
  }

  /// Makes an authenticated GET request
  /// Returns the raw response object
  ///
  /// Parameters:
  ///
  /// - `endpoint`: The API endpoint to request
  /// - `authMethod`: The authentication method to use
  /// - `queryParams`: Optional query parameters
  /// - `followRedirects`: If false, will throw a [RedirectException] on 301/302 status codes.
  Future<bool> isReachable({
    String endpoint = '/',
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (_baseUrl == null || _baseUrl!.isEmpty) return false;

    final httpClient = HttpClient();
    httpClient.connectionTimeout = timeout;
    if (_allowSelfSigned) {
      httpClient.badCertificateCallback = (cert, host, port) => true;
    }
    try {
      final uri = _buildUri(endpoint: endpoint);
      final headers = getAuthHeaders(authMethod: AuthMethod.auto);
      if (_userAgent != null) headers['User-Agent'] = _userAgent!;
      headers.addAll(await resolveCustomHeaders());

      final request = await httpClient.getUrl(uri);
      request.followRedirects = false;
      headers.forEach((key, value) => request.headers.set(key, value));

      final response = await request.close().timeout(timeout);
      await response.drain<void>();
      return response.statusCode > 0;
    } catch (_) {
      return false;
    } finally {
      httpClient.close(force: true);
    }
  }

  Future<http.Response> get({
    String endpoint = '',
    AuthMethod authMethod = AuthMethod.basic,
    Map<String, String> queryParams = const {},
    bool followRedirects = true,
    Map<String, String> extraHeaders = const {},
    bool checkStatus = true,
  }) async {
    await _ensureInitialized();
    final uri = _buildUri(endpoint: endpoint, queryParams: queryParams);
    final headers = getAuthHeaders(authMethod: authMethod);

    if (_userAgent != null) {
      headers['User-Agent'] = _userAgent!;
    }

    final customHeaders = await resolveCustomHeaders();
    headers.addAll(customHeaders);
    headers.addAll(extraHeaders);

    if (followRedirects) {
      try {
        final preDigest = _preemptiveDigestHeader(authMethod, 'GET', uri);
        var requestHeaders = headers;
        if (preDigest != null) {
          requestHeaders = _headersWithoutAuth(headers);
          requestHeaders['Authorization'] = preDigest;
        }

        var response = await _client!.get(uri, headers: requestHeaders);

        if (_shouldTryDigest(authMethod, response.statusCode)) {
          final retryHeaders = await _digestRetryHeaders(
            method: 'GET',
            uri: uri,
            statusCode: response.statusCode,
            wwwAuthenticate: response.headers['www-authenticate'],
            baseHeaders: headers,
          );
          if (retryHeaders != null) {
            response = await _client!.get(uri, headers: retryHeaders);
          }
        }

        _logger.d('GET $uri -> ${response.statusCode}');

        if (response.headers.containsKey('set-cookie')) {
          final prefs = await SharedPreferences.getInstance();
          final newCookie = buildCookieHeaderFromSetCookie(
            response.headers['set-cookie'],
          );
          final merged = mergeCookieHeaders(_cookie ?? '', newCookie);
          if (merged.trim().isNotEmpty) {
            await prefs.setString('calibre_web_cookie', merged);
            _cookie = merged;
          }
        }

        if (checkStatus) {
          _checkResponseStatus(statusCode: response.statusCode);
        }
        return response;
      } catch (e) {
        _logger.e('Request failed: $e');
        rethrow;
      }
    } else {
      final httpClient = HttpClient();
      httpClient.autoUncompress = true;
      httpClient.connectionTimeout = const Duration(seconds: 10);

      if (_allowSelfSigned) {
        httpClient.badCertificateCallback = (cert, host, port) => true;
      }

      try {
        _logger.d('GET (no-redirect) request to: $uri');
        final request = await httpClient.getUrl(uri);
        request.followRedirects = false;

        if (_userAgent != null) {
          headers['User-Agent'] = _userAgent!;
        }

        headers.forEach((key, value) {
          request.headers.set(key, value);
        });

        final response = await request.close();

        if (response.isRedirect) {
          final location = response.headers.value('location');
          if (location != null) {
            _logger.i('Redirect detected to: $location');
            throw RedirectException(location);
          }
        }

        final responseBody = await response.transform(utf8.decoder).join();
        final Map<String, String> responseHeaders = {};
        response.headers.forEach((name, values) {
          responseHeaders[name] = values.join(', ');
        });

        return http.Response(
          responseBody,
          response.statusCode,
          headers: responseHeaders,
        );
      } finally {
        httpClient.close();
      }
    }
  }

  /// JSON `PUT` without CSRF handling, for CSRF-exempt APIs such as KOSync.
  Future<http.Response> put({
    String endpoint = '',
    AuthMethod authMethod = AuthMethod.basic,
    Map<String, String> queryParams = const {},
    dynamic body,
    String contentType = 'application/json',
    Map<String, String> extraHeaders = const {},
    bool checkStatus = true,
  }) async {
    await _ensureInitialized();
    final uri = _buildUri(endpoint: endpoint, queryParams: queryParams);

    final headers = getAuthHeaders(authMethod: authMethod);
    headers['Content-Type'] = contentType;
    if (_userAgent != null) {
      headers['User-Agent'] = _userAgent!;
    }
    headers.addAll(await resolveCustomHeaders());
    headers.addAll(extraHeaders);

    final encodedBody = _encodeBody(body: body, contentType: contentType);

    try {
      final response = await _client!.put(
        uri,
        headers: headers,
        body: encodedBody ?? '',
      );
      _logger.d('PUT $uri -> ${response.statusCode}');

      if (checkStatus) {
        _checkResponseStatus(statusCode: response.statusCode);
      }
      return response;
    } catch (e) {
      _logger.e('PUT request failed: $e');
      rethrow;
    }
  }

  /// Parameters:
  ///
  /// - `endpoint`: The API endpoint to request
  /// - `queryParams`: Optional query parameters
  /// - `body`: The request body
  /// - `authMethod`: The authentication method to use
  /// - `contentType`: The content type of the request
  /// - `useCsrf`: Whether to fetch and include CSRF token
  /// - `csrfOnlyInHeader`: If true, CSRF token is only sent in headers, not in body
  /// - `csrfSelector`: CSS selector for the CSRF token input field
  /// - `files`: Optional list of files to upload as multipart/form-data
  /// - `followRedirects`: If false, will throw a [RedirectException] on 301/302 status codes.
  Future<http.Response> post({
    String endpoint = '',
    AuthMethod authMethod = AuthMethod.basic,
    Map<String, String> queryParams = const {},
    dynamic body,
    String contentType = 'application/json',
    bool useCsrf = false,
    String csrfSelector = 'input[name="csrf_token"]',
    String? csrfTokenUrl,
    bool csrfOnlyInHeader = false,
    List<http.MultipartFile>? files,
    bool followRedirects = true,
    Map<String, String> extraHeaders = const {},
    bool checkStatus = true,
  }) async {
    await _ensureInitialized();
    final uri = _buildUri(endpoint: endpoint, queryParams: queryParams);

    if (!followRedirects) {
      final httpClient = HttpClient();
      if (_allowSelfSigned) {
        httpClient.badCertificateCallback = (cert, host, port) => true;
      }
      httpClient.connectionTimeout = const Duration(seconds: 10);

      try {
        _logger.d('POST (no-redirect) request to: $uri');
        final request = await httpClient.postUrl(uri);
        request.followRedirects = false;

        final headers = getAuthHeaders(authMethod: authMethod);
        headers['Content-Type'] = contentType;

        if (_userAgent != null) {
          headers['User-Agent'] = _userAgent!;
        }

        final customHeaders = await resolveCustomHeaders();
        headers.addAll(customHeaders);
        headers.addAll(extraHeaders);

        headers.forEach((key, value) {
          request.headers.set(key, value);
        });

        if (body != null) {
          final encodedBody = _encodeBody(body: body, contentType: contentType);
          request.write(encodedBody);
        }

        final response = await request.close();

        if (response.isRedirect) {
          final location = response.headers.value('location');
          if (location != null) {
            _logger.i('Redirect detected to: $location');
            throw RedirectException(location);
          }
        }

        final responseBody = await response.transform(utf8.decoder).join();
        final Map<String, String> responseHeaders = {};
        response.headers.forEach((name, values) {
          responseHeaders[name] = values.join(', ');
        });

        return http.Response(
          responseBody,
          response.statusCode,
          headers: responseHeaders,
        );
      } finally {
        httpClient.close();
      }
    }

    final customHeaders = await resolveCustomHeaders();

    if (useCsrf) {
      _logger.i('Making CSRF-protected POST request to: $uri');

      final getHeaders = getAuthHeaders(authMethod: authMethod);

      if (_userAgent != null) {
        getHeaders['User-Agent'] = _userAgent!;
      }

      getHeaders.addAll(customHeaders);
      getHeaders['Accept'] = 'text/html,application/xhtml+xml,application/xml';
      // Calibre-Web-NextGen redirects browser navigations of /login and / to
      // its SPA shell, which has no csrf_token field. Marking the fetch as
      // non-navigational keeps the classic HTML page.
      getHeaders['Sec-Fetch-Dest'] = 'empty';
      getHeaders['Sec-Fetch-Mode'] = 'cors';

      final Uri tokenFetchUri =
          csrfTokenUrl != null ? _buildUri(endpoint: csrfTokenUrl) : uri;

      if (csrfTokenUrl != null) {
        _logger.d('Fetching CSRF token from explicit URL: $tokenFetchUri');
      }

      http.Response getResponse = await _client!.get(
        tokenFetchUri,
        headers: getHeaders,
      );
      _logger.d(
        'GET response status for CSRF fetch: ${getResponse.statusCode}',
      );

      if (getResponse.statusCode != 200) {
        _logger.e(
          'Initial GET request for CSRF token failed: ${getResponse.statusCode}',
        );
        throw Exception(
          'Failed to fetch CSRF token: ${getResponse.statusCode}',
        );
      }

      String? csrfToken;
      String? csrfHeaderName;

      csrfToken = _extractCsrfFromHtml(getResponse.body, csrfSelector);

      // If not found, try a fallback URL variations that may contain the token
      if (csrfToken == null) {
        // Try /login?next=/
        final altUri = _buildUri(
          endpoint: endpoint.isNotEmpty ? '$endpoint?next=/' : '/login?next=/',
          queryParams: queryParams,
        );
        _logger.d('Retrying CSRF GET at: $altUri');
        getResponse = await _client!.get(altUri, headers: getHeaders);
        if (getResponse.statusCode == 200) {
          csrfToken = _extractCsrfFromHtml(getResponse.body, csrfSelector);
        }
      }

      // If still not found, try root page
      if (csrfToken == null) {
        final rootUri = _buildUri(endpoint: '/', queryParams: {});
        _logger.d('Retrying CSRF GET at root: $rootUri');
        getResponse = await _client!.get(rootUri, headers: getHeaders);
        if (getResponse.statusCode == 200) {
          csrfToken = _extractCsrfFromHtml(getResponse.body, csrfSelector);
        }
      }

      // Calibre-Web-NextGen hands out the same Flask-WTF token as JSON.
      if (csrfToken == null) {
        final apiUri = _buildUri(endpoint: '/api/v1/auth/csrf');
        _logger.d('Retrying CSRF GET at: $apiUri');
        final apiResponse = await _client!.get(
          apiUri,
          headers: {...getHeaders, 'Accept': 'application/json'},
        );
        if (apiResponse.statusCode == 200) {
          final token = _tryDecodeJsonMap(apiResponse.body)?['csrf_token'];
          if (token is String && token.isNotEmpty) {
            csrfToken = token;
            getResponse = apiResponse;
          }
        }
      }

      // If still not found, try from cookies commonly used for CSRF
      if (csrfToken == null) {
        final setCookieHeader = getResponse.headers['set-cookie'];
        final cookieHeader = buildCookieHeaderFromSetCookie(setCookieHeader);
        final cookieMap = _parseCookieHeader(cookieHeader);
        final candidates = [
          'csrftoken', // Django
          'csrf_token', // Flask variants
          'XSRF-TOKEN', // Angular convention
          'xsrf-token',
        ];
        for (final name in candidates) {
          if (cookieMap.containsKey(name)) {
            csrfToken = cookieMap[name];
            if (name.toLowerCase().contains('xsrf')) {
              csrfHeaderName = 'X-XSRF-TOKEN';
            } else {
              csrfHeaderName = 'X-CSRFToken';
            }
            break;
          }
        }
      }

      if (csrfToken == null) {
        _logger.e('Could not find CSRF token using selector: $csrfSelector');
        throw Exception('CSRF token not found');
      }

      // Merge any existing cookie with new cookies from CSRF GET response
      String sessionCookie = _cookie ?? '';
      if (getResponse.headers.containsKey('set-cookie')) {
        final setCookieHeader = getResponse.headers['set-cookie'];
        final newCookie = buildCookieHeaderFromSetCookie(setCookieHeader);
        sessionCookie = mergeCookieHeaders(sessionCookie, newCookie);
      }

      if (files != null && files.isNotEmpty) {
        final request = http.MultipartRequest('POST', uri);

        request.headers['Cookie'] = sessionCookie;
        request.headers[csrfHeaderName ?? 'X-CSRFToken'] = csrfToken;
        request.headers['X-Requested-With'] = 'XMLHttpRequest';
        request.headers['Referer'] = uri.toString();
        request.headers['Origin'] =
            '${uri.scheme}://${uri.host}${uri.port != 80 && uri.port != 443 ? ":${uri.port}" : ""}';
        request.headers['Connection'] = 'close';

        if (_userAgent != null) {
          request.headers['User-Agent'] = _userAgent!;
        }

        request.headers.addAll(customHeaders);
        request.headers.addAll(extraHeaders);

        if (body is Map) {
          final bodyMap = body;
          bodyMap.forEach((key, value) {
            request.fields[key.toString()] = value.toString();
          });
        }

        if (!csrfOnlyInHeader) {
          request.fields['csrf_token'] = csrfToken;
        }
        request.files.addAll(files);

        try {
          final streamedResponse = await _client!.send(request);
          final response = await http.Response.fromStream(streamedResponse);
          _logger.i('Multipart POST response status: ${response.statusCode}');

          if (response.headers.containsKey('set-cookie')) {
            final prefs = await SharedPreferences.getInstance();
            final newCookie = buildCookieHeaderFromSetCookie(
              response.headers['set-cookie'],
            );
            final merged = mergeCookieHeaders(_cookie ?? '', newCookie);
            if (merged.trim().isNotEmpty) {
              await prefs.setString('calibre_web_cookie', merged);
              _cookie = merged;
            }
          }

          if (checkStatus) {
            _checkResponseStatus(statusCode: response.statusCode);
          }
          return response;
        } catch (e) {
          _logger.e('Multipart POST request failed: $e');
          rethrow;
        }
      } else {
        final postHeaders = {
          'Cookie': sessionCookie,
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': uri.toString(),
          'Origin':
              '${uri.scheme}://${uri.host}${uri.port != 80 && uri.port != 443 ? ":${uri.port}" : ""}',
          'Content-Type': contentType,
          csrfHeaderName ?? 'X-CSRFToken': csrfToken,
        };

        if (_userAgent != null) {
          postHeaders['User-Agent'] = _userAgent!;
        }

        postHeaders.addAll(customHeaders);
        postHeaders.addAll(extraHeaders);

        Map<String, dynamic> finalBody = {};
        if (body is Map) {
          if (body is Map<String, dynamic>) {
            finalBody = Map<String, dynamic>.from(body);
          } else {
            finalBody = Map<String, dynamic>.from(
              body.map((key, value) => MapEntry(key.toString(), value)),
            );
          }
          if (!csrfOnlyInHeader) {
            finalBody['csrf_token'] = csrfToken;
          }
        } else {
          if (!csrfOnlyInHeader) {
            finalBody = {'csrf_token': csrfToken};
          }
        }

        final encodedBody = _encodeBody(
          body: finalBody,
          contentType: contentType,
        );

        try {
          final response = await _client!.post(
            uri,
            headers: postHeaders,
            body: encodedBody,
          );
          _logger.i(
            'CSRF-protected POST response status: ${response.statusCode}',
          );

          if (response.headers.containsKey('set-cookie')) {
            final prefs = await SharedPreferences.getInstance();
            final newCookie = buildCookieHeaderFromSetCookie(
              response.headers['set-cookie'],
            );
            final merged = mergeCookieHeaders(_cookie ?? '', newCookie);
            if (merged.trim().isNotEmpty) {
              await prefs.setString('calibre_web_cookie', merged);
              _cookie = merged;
            }
          }

          if (checkStatus) {
            _checkResponseStatus(statusCode: response.statusCode);
          }
          return response;
        } catch (e) {
          _logger.e('CSRF-protected POST request failed: $e');
          rethrow;
        }
      }
    } else {
      if (files != null && files.isNotEmpty) {
        final request = http.MultipartRequest('POST', uri);

        final headers = getAuthHeaders(authMethod: authMethod);

        if (_userAgent != null) {
          headers['User-Agent'] = _userAgent!;
          request.headers['User-Agent'] = _userAgent!;
        }

        headers.addAll(customHeaders);
        headers.addAll(extraHeaders);
        request.headers.addAll(headers);

        if (body is Map) {
          final bodyMap = body;
          bodyMap.forEach((key, value) {
            request.fields[key.toString()] = value.toString();
          });
        }

        request.files.addAll(files);

        try {
          final streamedResponse = await _client!.send(request);
          final response = await http.Response.fromStream(streamedResponse);
          _logger.d('Multipart POST $uri -> ${response.statusCode}');

          if (response.headers.containsKey('set-cookie')) {
            final prefs = await SharedPreferences.getInstance();
            final newCookie = buildCookieHeaderFromSetCookie(
              response.headers['set-cookie'],
            );
            final merged = mergeCookieHeaders(_cookie ?? '', newCookie);
            if (merged.trim().isNotEmpty) {
              await prefs.setString('calibre_web_cookie', merged);
              _cookie = merged;
            }
          }

          if (checkStatus) {
            _checkResponseStatus(statusCode: response.statusCode);
          }
          return response;
        } catch (e) {
          _logger.e('Multipart POST request failed: $e');
          rethrow;
        }
      } else {
        final headers = getAuthHeaders(authMethod: authMethod);
        headers['Content-Type'] = contentType;

        if (_userAgent != null) {
          headers['User-Agent'] = _userAgent!;
        }

        headers.addAll(customHeaders);
        headers.addAll(extraHeaders);

        final preDigest = _preemptiveDigestHeader(authMethod, 'POST', uri);
        if (preDigest != null) {
          headers.remove('Authorization');
          headers['Authorization'] = preDigest;
        }

        final encodedBody = _encodeBody(body: body, contentType: contentType);

        try {
          var response = await _client!.post(
            uri,
            headers: headers,
            body: encodedBody ?? '',
          );

          if (_shouldTryDigest(authMethod, response.statusCode)) {
            final retryHeaders = await _digestRetryHeaders(
              method: 'POST',
              uri: uri,
              statusCode: response.statusCode,
              wwwAuthenticate: response.headers['www-authenticate'],
              baseHeaders: headers,
            );
            if (retryHeaders != null) {
              retryHeaders['Content-Type'] = contentType;
              response = await _client!.post(
                uri,
                headers: retryHeaders,
                body: encodedBody ?? '',
              );
            }
          }

          _logger.d('POST $uri -> ${response.statusCode}');

          if (response.headers.containsKey('set-cookie')) {
            final prefs = await SharedPreferences.getInstance();
            final newCookie = buildCookieHeaderFromSetCookie(
              response.headers['set-cookie'],
            );
            final merged = mergeCookieHeaders(_cookie ?? '', newCookie);
            if (merged.trim().isNotEmpty) {
              await prefs.setString('calibre_web_cookie', merged);
              _cookie = merged;
            }
          }

          if (checkStatus) {
            _checkResponseStatus(statusCode: response.statusCode);
          }
          return response;
        } catch (e) {
          _logger.e('POST request failed: $e');
          rethrow;
        }
      }
    }
  }

  /// Makes an authenticated GET request and returns a StreamedResponse
  /// This is useful for downloading files or streaming large responses
  ///
  /// Parameters:
  ///
  /// - `endpoint`: The API endpoint to request
  /// - `authMethod`: The authentication method to use
  /// - `expectFile`: Treat an HTML response as a lost session instead of
  ///   returning it as the file.
  Future<http.StreamedResponse> getStream({
    String endpoint = '',
    AuthMethod authMethod = AuthMethod.basic,
    Map<String, String> queryParams = const {},
    bool expectFile = false,
    bool allowReauthRetry = true,
  }) async {
    await _ensureInitialized();
    final uri = _buildUri(endpoint: endpoint, queryParams: queryParams);

    final headers = getAuthHeaders(authMethod: authMethod);

    if (_userAgent != null) {
      headers['User-Agent'] = _userAgent!;
    }

    final customHeaders = await resolveCustomHeaders();
    headers.addAll(customHeaders);

    Future<http.StreamedResponse> send(Map<String, String> requestHeaders) {
      final request = http.Request('GET', uri);
      request.headers.addAll(requestHeaders);
      return _client!.send(request);
    }

    try {
      final preDigest = _preemptiveDigestHeader(authMethod, 'GET', uri);
      var requestHeaders = headers;
      if (preDigest != null) {
        requestHeaders = _headersWithoutAuth(headers);
        requestHeaders['Authorization'] = preDigest;
      }

      var response = await send(requestHeaders);

      if (_shouldTryDigest(authMethod, response.statusCode)) {
        final retryHeaders = await _digestRetryHeaders(
          method: 'GET',
          uri: uri,
          statusCode: response.statusCode,
          wwwAuthenticate: response.headers['www-authenticate'],
          baseHeaders: headers,
        );
        if (retryHeaders != null) {
          response = await send(retryHeaders);
        }
      }

      _logger.d('GET (stream) $uri -> ${response.statusCode}');
      _checkResponseStatus(statusCode: response.statusCode);

      if (expectFile && _isHtmlContentType(response.headers['content-type'])) {
        // A rejected session is redirected to the login page, which the client
        // follows transparently and would otherwise be saved as the book.
        await response.stream.drain<void>();
        _logger.w('Got HTML instead of a file from "$endpoint"');

        if (allowReauthRetry &&
            authMethod == AuthMethod.cookie &&
            await _reauthenticate()) {
          return await getStream(
            endpoint: endpoint,
            authMethod: authMethod,
            queryParams: queryParams,
            expectFile: true,
            allowReauthRetry: false,
          );
        }

        if (_isSsoSession) {
          unawaited(SessionReauthService().requestReauth());
        }
        throw Exception(
          'The server returned its login page instead of the book file. '
          'Log in again, or set session protection to "Basic" in the '
          'Calibre-Web settings.',
        );
      }

      return response;
    } catch (e) {
      _logger.e('Stream request failed: $e');
      rethrow;
    }
  }

  /// Fetches a CSRF token from the specified endpoint
  ///
  /// Parameters:
  ///
  /// - `endpoint`: The endpoint to fetch the token from
  /// - `authMethod`: The authentication method to use
  /// - `selector`: CSS selector for the CSRF token input
  Future<Map<String, String?>> fetchCsrfToken({
    String endpoint = '',
    AuthMethod authMethod = AuthMethod.basic,
    String selector = 'input[name="csrf_token"]',
  }) async {
    _logger.d('Fetching CSRF token from: $endpoint');
    final response = await get(endpoint: endpoint, authMethod: authMethod);

    final document = parser.parse(response.body);
    final csrfElement = document.querySelector(selector);
    final csrfToken = csrfElement?.attributes['value'];

    if (csrfToken == null) {
      _logger.w(
        'CSRF token not found in the response using selector: $selector',
      );
    } else {
      _logger.d('CSRF token found: $csrfToken');
    }

    return {'token': csrfToken, 'cookies': response.headers['set-cookie']};
  }

  /// Ensures credentials are loaded before making requests
  Future<void> _ensureInitialized() async {
    if (_baseUrl == null) {
      await initialize();

      if (_baseUrl == null) {
        throw Exception(
          'Server URL is missing. Please configure the app settings.',
        );
      }
    }
  }

  /// Builds a URI for API requests with proper base path handling
  ///
  /// Parameters:
  ///
  /// - `endpoint`: The API endpoint to request
  /// - `queryParams`: Optional query parameters
  Uri _buildUri({
    required String endpoint,
    Map<String, String> queryParams = const {},
  }) {
    if (endpoint.startsWith('http://') || endpoint.startsWith('https://')) {
      final parsed = Uri.parse(endpoint);
      return queryParams.isEmpty
          ? parsed
          : parsed.replace(queryParameters: queryParams);
    }

    String fullPath = endpoint;
    if (_basePath != null && _basePath!.isNotEmpty) {
      final normalizedBasePath = _basePath!.trim();
      final normalizedEndpoint = endpoint.trim();

      String basePath = normalizedBasePath;
      if (basePath.startsWith('/')) {
        basePath = basePath.substring(1);
      }
      if (basePath.endsWith('/')) {
        basePath = basePath.substring(0, basePath.length - 1);
      }

      String endpointPath = normalizedEndpoint;
      if (endpointPath.startsWith('/')) {
        endpointPath = endpointPath.substring(1);
      }

      if (basePath.isEmpty) {
        fullPath = '/$endpointPath';
      } else {
        fullPath = '/$basePath/$endpointPath';
      }
    } else if (endpoint.isNotEmpty && !endpoint.startsWith('/')) {
      // An empty endpoint means the base URL itself (an OPDS feed URL); a
      // trailing slash turns e.g. Calibre-Web's /opds/new into a 404.
      fullPath = '/$endpoint';
    }

    final full = Uri.parse('$_baseUrl$fullPath');
    return queryParams.isEmpty
        ? full
        : full.replace(queryParameters: queryParams);
  }

  String _digestRequestUri(Uri uri) =>
      uri.query.isNotEmpty ? '${uri.path}?${uri.query}' : uri.path;

  bool _shouldTryDigest(AuthMethod authMethod, int statusCode) {
    if (!_hasStoredCredentials) return false;
    if (authMethod != AuthMethod.auto && authMethod != AuthMethod.basic) {
      return false;
    }
    return statusCode == 401 || statusCode == 400;
  }

  String? _preemptiveDigestHeader(
    AuthMethod authMethod,
    String method,
    Uri uri,
  ) {
    if (!_digest.hasChallenge) return null;
    if (!_hasStoredCredentials) return null;
    if (authMethod != AuthMethod.auto && authMethod != AuthMethod.basic) {
      return null;
    }
    return _digest.buildAuthHeader(
      method: method,
      uri: _digestRequestUri(uri),
      username: _username!,
      password: _password!,
    );
  }

  Map<String, String> _headersWithoutAuth(Map<String, String> headers) {
    final copy = Map<String, String>.from(headers);
    copy.remove('Authorization');
    return copy;
  }

  Future<Map<String, String>?> _digestRetryHeaders({
    required String method,
    required Uri uri,
    required int statusCode,
    required String? wwwAuthenticate,
    required Map<String, String> baseHeaders,
  }) async {
    String? challenge = wwwAuthenticate;

    if (challenge == null || !challenge.toLowerCase().contains('digest')) {
      try {
        final probe = await _client!.get(
          uri,
          headers: _headersWithoutAuth(baseHeaders),
        );
        challenge = probe.headers['www-authenticate'];
      } catch (e) {
        _logger.w('Digest challenge probe failed: $e');
        return null;
      }
    }

    if (!_digest.parseChallenge(challenge)) return null;

    final digestHeader = _digest.buildAuthHeader(
      method: method,
      uri: _digestRequestUri(uri),
      username: _username!,
      password: _password!,
    );
    if (digestHeader == null) return null;

    final headers = _headersWithoutAuth(baseHeaders);
    headers['Authorization'] = digestHeader;
    return headers;
  }

  /// Reads the user-configured custom headers, replacing placeholders with
  /// actual values. Malformed entries are dropped rather than thrown at the
  /// HTTP client.
  Future<Map<String, String>> resolveCustomHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    final headersJson = prefs.getString(customHeadersPrefsKey) ?? '[]';
    return parseCustomHeaders(headersJson, username: _username);
  }

  /// Masked view of the custom headers for the diagnostics report.
  Future<List<CustomHeaderSummary>> describeCustomHeaders() async {
    await _ensureInitialized();
    final headers = await resolveCustomHeaders();
    return headers.entries
        .map(
          (entry) => CustomHeaderSummary(
            name: entry.key,
            maskedValue: maskHeaderValue(entry.value),
            suspicious: valueLooksLikeHeaderName(entry.value, entry.key),
          ),
        )
        .toList();
  }

  /// Gets authentication headers based on the auth method
  ///
  /// Parameters:
  ///
  /// - `authMethod`: The authentication method to use
  Map<String, String> getAuthHeaders({
    AuthMethod authMethod = AuthMethod.auto,
  }) {
    final Map<String, String> headers = {};

    final hasBasicCredentials =
        _username != null && _username!.isNotEmpty && _password != null;
    final hasCookie = _cookie != null && _cookie!.isNotEmpty;

    AuthMethod resolvedAuthMethod = authMethod;

    if (resolvedAuthMethod == AuthMethod.auto) {
      if (hasBasicCredentials) {
        resolvedAuthMethod = AuthMethod.basic;
      } else if (hasCookie) {
        resolvedAuthMethod = AuthMethod.cookie;
      } else {
        resolvedAuthMethod = AuthMethod.none;
      }
    }

    if (resolvedAuthMethod == AuthMethod.cookie && hasCookie) {
      headers['Cookie'] = _cookie!;
    } else if (resolvedAuthMethod == AuthMethod.basic) {
      if (hasBasicCredentials) {
        headers['Authorization'] =
            'Basic ${base64.encode(utf8.encode('$_username:$_password'))}';
      }
      // Calibre-Web's OPDS endpoints only accept Basic auth, while a
      // forward-auth proxy in front of it (Authelia, Authentik, …) only accepts
      // its session cookie. Such a request has to carry both to get through.
      if (hasCookie) {
        headers['Cookie'] = _cookie!;
      }
    }

    return headers;
  }

  /// Encodes request body based on content type
  ///
  /// Parameters:
  ///
  /// - `body`: The request body to encode
  /// - `contentType`: The content type of the request
  dynamic _encodeBody({dynamic body, String contentType = 'application/json'}) {
    if (body is Map) {
      if (contentType == 'application/json') {
        return json.encode(body);
      } else if (contentType == 'application/x-www-form-urlencoded') {
        return body.entries
            .map(
              (e) =>
                  '${Uri.encodeComponent(e.key.toString())}=${Uri.encodeComponent(e.value.toString())}',
            )
            .join('&');
      }
    }
    return body;
  }

  /// Checks response status code and throws appropriate exceptions
  ///
  /// Parameters:
  ///
  /// - `statusCode`: The status code to check
  void _checkResponseStatus({int statusCode = 200}) {
    if (statusCode == 401) {
      throw Exception('Authentication failed. Please log in again.');
    } else if (statusCode >= 500) {
      throw Exception('Server error: $statusCode');
    } else if (statusCode >= 400) {
      throw Exception('Request failed with status $statusCode');
    }
  }

  Future<List<DiagnosticResult>> runConnectionDiagnostics() async {
    await _ensureInitialized();

    final prefs = await SharedPreferences.getInstance();
    final serverType = prefs.getString('server_type');

    if (serverType == 'calibre') {
      final libraryId = prefs.getString('calibre_library_id');
      final librarySegment =
          (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';
      return [
        await _probe(
          DiagnosticProbeId.serverReachable,
          'Server reachable',
          '/',
          AuthMethod.auto,
          connectivityOnly: true,
          extraHeaders: browserAcceptHeaders,
        ),
        await _probe(
          DiagnosticProbeId.bookList,
          'Library info (AJAX)',
          '/ajax/library-info',
          AuthMethod.auto,
        ),
        await _probe(
          DiagnosticProbeId.coverImage,
          'Cover image',
          '/get/cover/1$librarySegment',
          AuthMethod.auto,
          expectBinary: true,
        ),
      ];
    }

    return [
      await _probe(
        DiagnosticProbeId.serverReachable,
        'Server reachable',
        '/',
        AuthMethod.auto,
        connectivityOnly: true,
        extraHeaders: browserAcceptHeaders,
      ),
      if (await usesApiV1())
        await _probe(
          DiagnosticProbeId.bookList,
          'Book list (API v1)',
          '/api/v1/books',
          AuthMethod.cookie,
          queryParams: const {'per_page': '1'},
        )
      else
        await _probe(
          DiagnosticProbeId.bookList,
          'Book list (AJAX)',
          '/ajax/listbooks',
          AuthMethod.cookie,
          queryParams: const {'limit': '1'},
        ),
      await _probe(
        DiagnosticProbeId.opdsFeed,
        'OPDS feed',
        '/opds',
        AuthMethod.basic,
      ),
      await _probe(
        DiagnosticProbeId.opdsStats,
        'OPDS stats',
        '/opds/stats',
        AuthMethod.basic,
      ),
      await _probe(
        DiagnosticProbeId.coverImage,
        'Cover image',
        '/opds/cover/1',
        AuthMethod.auto,
        expectBinary: true,
      ),
    ];
  }

  Future<DiagnosticResult> _probe(
    DiagnosticProbeId id,
    String label,
    String endpoint,
    AuthMethod authMethod, {
    Map<String, String> queryParams = const {},
    bool expectBinary = false,
    bool connectivityOnly = false,
    Map<String, String> extraHeaders = const {},
  }) async {
    final uri = _buildUri(endpoint: endpoint, queryParams: queryParams);
    final httpClient = HttpClient();
    httpClient.connectionTimeout = const Duration(seconds: 10);
    if (_allowSelfSigned) {
      httpClient.badCertificateCallback = (cert, host, port) => true;
    }

    try {
      Future<HttpClientResponse> send(Map<String, String> hdrs) async {
        final request = await httpClient.getUrl(uri);
        request.followRedirects = false;
        hdrs.forEach((key, value) => request.headers.set(key, value));
        return request.close().timeout(const Duration(seconds: 12));
      }

      final headers = getAuthHeaders(authMethod: authMethod);
      if (_userAgent != null) headers['User-Agent'] = _userAgent!;
      headers.addAll(await resolveCustomHeaders());
      headers.addAll(extraHeaders);

      final preDigest = _preemptiveDigestHeader(authMethod, 'GET', uri);
      if (preDigest != null) {
        headers.remove('Authorization');
        headers['Authorization'] = preDigest;
      }

      var response = await send(headers);

      if (_shouldTryDigest(authMethod, response.statusCode)) {
        final retryHeaders = await _digestRetryHeaders(
          method: 'GET',
          uri: uri,
          statusCode: response.statusCode,
          wwwAuthenticate: response.headers.value('www-authenticate'),
          baseHeaders: headers,
        );
        if (retryHeaders != null) {
          await response.drain<void>();
          response = await send(retryHeaders);
        }
      }

      final code = response.statusCode;
      final contentType = response.headers.contentType?.toString();

      if (response.isRedirect) {
        final location = response.headers.value('location');
        await response.drain<void>();
        return DiagnosticResult(
          id: id,
          label: label,
          path: uri.path,
          statusCode: code,
          redirectLocation: location,
          contentType: contentType,
          verdict: connectivityOnly ? ProbeVerdict.ok : ProbeVerdict.redirect,
          detail:
              connectivityOnly
                  ? 'Reachable ($code → ${location ?? 'redirect'})'
                  : 'Redirected to ${location ?? 'unknown'}',
        );
      }

      final bytes = await response
          .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk))
          .timeout(const Duration(seconds: 12));
      final snippet = utf8.decode(bytes, allowMalformed: true);

      return _classifyProbe(
        id: id,
        label: label,
        path: uri.path,
        code: code,
        contentType: contentType,
        snippet: snippet,
        expectBinary: expectBinary,
        connectivityOnly: connectivityOnly,
      );
    } catch (e) {
      return DiagnosticResult(
        id: id,
        label: label,
        path: uri.path,
        verdict: ProbeVerdict.networkError,
        detail: e.toString(),
      );
    } finally {
      httpClient.close();
    }
  }

  DiagnosticResult _classifyProbe({
    required DiagnosticProbeId id,
    required String label,
    required String path,
    required int code,
    required String? contentType,
    required String snippet,
    required bool expectBinary,
    bool connectivityOnly = false,
  }) {
    ProbeVerdict verdict;
    String detail;

    final isHtml = _looksLikeHtml(snippet);

    if (connectivityOnly && code < 400) {
      verdict = ProbeVerdict.ok;
      detail = 'Reachable ($code)';
    } else if (code == 401 || code == 403) {
      verdict = ProbeVerdict.authRequired;
      detail = 'Authentication required ($code)';
    } else if (code >= 500) {
      verdict = ProbeVerdict.serverError;
      detail = 'Server error ($code)';
    } else if (isHtml) {
      verdict = ProbeVerdict.loginPage;
      detail = 'Received an HTML/login page instead of data';
    } else if (code >= 400) {
      verdict = ProbeVerdict.networkError;
      detail = 'HTTP $code';
    } else if (expectBinary) {
      final isImage = contentType?.startsWith('image/') ?? false;
      verdict = isImage ? ProbeVerdict.ok : ProbeVerdict.empty;
      detail = isImage ? 'Image OK ($code)' : 'Not an image ($code)';
    } else if (snippet.trim().isEmpty) {
      verdict = ProbeVerdict.empty;
      detail = 'Empty response ($code)';
    } else {
      verdict = ProbeVerdict.ok;
      detail = 'OK ($code)';
    }

    return DiagnosticResult(
      id: id,
      label: label,
      path: path,
      statusCode: code,
      contentType: contentType,
      verdict: verdict,
      detail: detail,
    );
  }

  Future<Uint8List?> _readFileHead(File file, {int length = 4096}) async {
    try {
      final handle = await file.open();
      try {
        return await handle.read(length);
      } finally {
        await handle.close();
      }
    } catch (e) {
      _logger.w('Could not read file header: $e');
      return null;
    }
  }

  bool _isLoginRedirect(http.Response response) {
    if (response.statusCode < 300 || response.statusCode >= 400) {
      // Some setups answer with the login page directly instead of redirecting
      return response.statusCode == 200 &&
          response.body.contains('name="password"') &&
          response.body.contains('name="username"');
    }
    final location = response.headers['location']?.toLowerCase() ?? '';
    return location.contains('/login') ||
        location.contains('signin') ||
        location.contains('sign-in');
  }

  /// Detects an upload that the server accepted with HTTP 200 but rejected
  /// during validation.
  Future<String?> _detectUploadError(
    http.Response response,
    AuthMethod authMethod,
  ) async {
    // Calibre-Web answers /upload with JSON, so a redirect is unusual.
    final redirectTarget = response.headers['location'];
    if (response.statusCode >= 300 &&
        response.statusCode < 400 &&
        redirectTarget != null &&
        redirectTarget.isNotEmpty) {
      _logger.w('Upload was redirected to "$redirectTarget"');
      return _fetchFlashError(redirectTarget, authMethod);
    }

    final body = response.body.trim();
    if (body.isEmpty) return null;

    String? location;
    if (body.startsWith('{')) {
      try {
        final decoded = json.decode(body);
        if (decoded is Map && decoded['location'] is String) {
          location = decoded['location'] as String;
        }
      } catch (_) {
        // Not JSON after all - fall through to the HTML check
      }
    }

    if (location != null) {
      // /book/<id> and /admin/book/<id> both mean the book was created
      if (RegExp(r'/book/\d+').hasMatch(location)) return null;
      return _fetchFlashError(location, authMethod);
    }

    if (body.contains('<html') || body.contains('<!DOCTYPE')) {
      return _extractFlashError(body);
    }

    return null;
  }

  Future<String?> _fetchFlashError(
    String location,
    AuthMethod authMethod,
  ) async {
    try {
      final response = await get(
        endpoint: _stripBasePath(location),
        authMethod: authMethod,
      );
      return _extractFlashError(response.body);
    } catch (e) {
      _logger.w('Could not read the upload error message: $e');
      return null;
    }
  }

  /// `url_for` already contains the base path, which `_buildUri` would add
  /// a second time.
  String _stripBasePath(String location) {
    if (location.startsWith('http://') || location.startsWith('https://')) {
      return location;
    }
    // Flask emits protocol-relative redirects like "//host/login"
    if (location.startsWith('//')) {
      final scheme = Uri.tryParse(_baseUrl ?? '')?.scheme ?? 'https';
      return '$scheme:$location';
    }
    final basePath = (_basePath ?? '').trim().replaceAll(
      RegExp(r'^/+|/+$'),
      '',
    );
    if (basePath.isEmpty) return location;

    if (location == '/$basePath') return '/';
    if (location.startsWith('/$basePath/')) {
      return location.substring(basePath.length + 1);
    }
    return location;
  }

  /// Calibre-Web renders flashed messages as `<div id="flash_error"
  /// class="alert alert-error">`.
  String? _extractFlashError(String html) {
    try {
      final document = parser.parse(html);
      for (final element in document.querySelectorAll(
        '#flash_error, .alert-error, .alert-danger',
      )) {
        final message = element.text.trim().replaceAll(RegExp(r'\s+'), ' ');
        if (message.isNotEmpty) return message;
      }
    } catch (e) {
      _logger.w('Could not parse the upload response: $e');
    }
    return null;
  }

  /// Uploads a file to the specified endpoint with cancellation support
  ///
  /// Parameters:
  /// - `file`: The file to upload
  /// - `endpoint`: The endpoint to upload to (e.g., '/upload')
  /// - `cancelToken`: Optional token to cancel the operation
  /// - `formFieldName`: The name of the form field for the file
  /// - `additionalFields`: Additional form fields to include
  /// - `timeoutSeconds`: Timeout in seconds
  ///
  /// Returns a map with upload result information
  Future<Map<String, dynamic>> uploadFile({
    File? file,
    String endpoint = '',
    String? fileName,
    CancellationToken? cancelToken,
    String formFieldName = 'btn-upload',
    Map<String, String> additionalFields = const {'btn-upload2': ''},
    int timeoutSeconds = 60,
    AuthMethod authMethod = AuthMethod.cookie,
    bool allowReauthRetry = true,
  }) async {
    await _ensureInitialized();

    if (file == null) {
      throw ArgumentError('File parameter is required');
    }

    _logger.i('Starting upload of file: ${file.path.split('/').last}');

    if (cancelToken?.isCancelled == true) {
      _logger.i('Upload cancelled before starting');
      return {'success': false, 'cancelled': true};
    }

    final apiV1 = endpoint == '/upload' && await usesApiV1();
    final csrfResult =
        apiV1
            ? <String, String?>{'token': await _fetchApiV1CsrfToken()}
            : await fetchCsrfToken(
              endpoint: '/',
              authMethod: authMethod,
              selector: 'input[name="csrf_token"]',
            );

    if (cancelToken?.isCancelled == true) {
      _logger.i('Upload cancelled after CSRF token fetch');
      return {'success': false, 'cancelled': true};
    }

    final csrfToken = csrfResult['token'];
    if (csrfToken == null) {
      throw Exception('Failed to get CSRF token for upload');
    }

    // Start with the stored session cookie and merge any new cookies from the
    // CSRF GET response. Without this, the upload POST sends an empty Cookie
    // header whenever the server doesn't re-issue cookies on the CSRF fetch
    // (i.e. when the session is already valid), causing a 400.
    String sessionCookie = _cookie ?? '';
    final rawSetCookie = csrfResult['cookies'];
    if (rawSetCookie != null && rawSetCookie.isNotEmpty) {
      final newCookie = buildCookieHeaderFromSetCookie(rawSetCookie);
      sessionCookie = mergeCookieHeaders(sessionCookie, newCookie);
    }

    final uri = _buildUri(endpoint: apiV1 ? '/api/v1/upload' : endpoint);
    final request = http.MultipartRequest('POST', uri);

    // Without this the POST carries only a cookie: on Basic-auth setups the
    // server bounces it to the login page with a 302 and nothing is stored.
    request.headers.addAll(getAuthHeaders(authMethod: AuthMethod.auto));
    if (sessionCookie.isNotEmpty) {
      request.headers['Cookie'] = sessionCookie;
    }

    // Every other request sends this user agent. With Calibre-Web's strong
    // session protection the session id is bound to it, so an upload going out
    // as "Dart/... (dart:io)" invalidates the session and gets redirected to
    // the login page.
    if (_userAgent != null) {
      request.headers['User-Agent'] = _userAgent!;
    }

    if (apiV1) {
      request.headers['X-CSRFToken'] = csrfToken;
    } else {
      request.fields['csrf_token'] = csrfToken;

      additionalFields.forEach((key, value) {
        request.fields[key] = value;
      });
    }

    final customHeaders = await resolveCustomHeaders();
    request.headers.addAll(customHeaders);

    // Prefer the name the picker reported over the cache path: some Android
    // document providers hand out a path without the original extension.
    final rawFileName =
        (fileName != null && fileName.trim().isNotEmpty)
            ? fileName.trim()
            : file.path.split('/').last;

    Uint8List? head;
    if (!UploadFileName.hasExtension(rawFileName)) {
      head = await _readFileHead(file);
    }
    final uploadFileName = UploadFileName.resolve(rawFileName, head: head);
    if (uploadFileName != rawFileName) {
      _logger.i('Resolved upload filename: $rawFileName → $uploadFileName');
    }

    if (!UploadFileName.hasExtension(uploadFileName)) {
      _logger.e('Upload aborted: could not determine a file extension');
      return {
        'success': false,
        'error': 'The file has no extension and its format was not recognized',
      };
    }

    final fileExtension = uploadFileName.split('.').last.toLowerCase();

    String contentType = 'application/octet-stream';
    if (fileExtension == 'epub') {
      contentType = 'application/epub+zip';
    } else if (fileExtension == 'pdf') {
      contentType = 'application/pdf';
    } else if (fileExtension == 'mobi') {
      contentType = 'application/x-mobipocket-ebook';
    }

    if (cancelToken?.isCancelled == true) {
      _logger.i('Upload cancelled before file preparation');
      return {'success': false, 'cancelled': true};
    }

    request.files.add(
      await http.MultipartFile.fromPath(
        apiV1 ? 'file' : formFieldName,
        file.path,
        filename: uploadFileName,
        contentType: MediaType.parse(contentType),
      ),
    );

    final client = _createClient();
    try {
      if (cancelToken?.isCancelled == true) {
        _logger.i('Upload cancelled before sending request');
        client.close();
        return {'success': false, 'cancelled': true};
      }

      final completer = Completer<http.StreamedResponse>();

      final futureResponse = client.send(request);

      unawaited(
        futureResponse
            .then((value) {
              if (!completer.isCompleted) {
                completer.complete(value);
              }
            })
            .catchError((error) {
              if (!completer.isCompleted) {
                completer.completeError(error);
              }
            }),
      );

      if (cancelToken != null) {
        Timer.periodic(const Duration(milliseconds: 100), (timer) {
          if (cancelToken.isCancelled && !completer.isCompleted) {
            timer.cancel();
            completer.completeError(Exception('Operation cancelled'));
            client.close();
          }

          if (completer.isCompleted) {
            timer.cancel();
          }
        });
      }

      final streamedResponse = await completer.future.timeout(
        Duration(seconds: timeoutSeconds),
        onTimeout: () {
          _logger.e('Upload request timed out');
          throw TimeoutException('Upload request timed out');
        },
      );

      if (cancelToken?.isCancelled == true) {
        _logger.i('Upload cancelled after receiving response');
        return {'success': false, 'cancelled': true};
      }

      final response = await http.Response.fromStream(streamedResponse);

      _logger.i(
        'Upload response status: ${response.statusCode}'
        '${response.headers['location'] != null ? ', location: ${response.headers['location']}' : ''}'
        ', content-type: ${response.headers['content-type']}',
      );
      if (response.body.isNotEmpty) {
        final preview = response.body
            .substring(0, response.body.length.clamp(0, 300))
            .replaceAll(RegExp(r'\s+'), ' ');
        _logger.d('Upload response body: $preview');
      }

      if (_isLoginRedirect(response) || (apiV1 && response.statusCode == 401)) {
        if (allowReauthRetry && await _reauthenticate()) {
          _logger.w('Upload was redirected to the login page, retrying once');
          client.close();
          return await uploadFile(
            file: file,
            endpoint: endpoint,
            fileName: fileName,
            cancelToken: cancelToken,
            formFieldName: formFieldName,
            additionalFields: additionalFields,
            timeoutSeconds: timeoutSeconds,
            authMethod: authMethod,
            allowReauthRetry: false,
          );
        }
        _logger.e('Upload was redirected to the login page');
        return {
          'success': false,
          'statusCode': response.statusCode,
          'response': response,
          'error':
              'The server rejected the upload and returned the login page. '
              'The session is no longer valid or the account is not allowed '
              'to upload.',
        };
      }

      if (apiV1) {
        // 202: the book is queued for the server's ingest service.
        final accepted = response.statusCode == 202;
        return {
          'success': accepted,
          'statusCode': response.statusCode,
          'response': response,
          if (!accepted)
            'error':
                ApiV1Exception.fromResponse(
                  response.statusCode,
                  response.body,
                ).toString(),
        };
      }

      if (response.statusCode == 200 || response.statusCode == 302) {
        // Calibre-Web answers a rejected upload with HTTP 200 and a JSON
        // redirect back to the index, so the status code alone is not enough.
        final uploadError = await _detectUploadError(response, authMethod);
        if (uploadError != null) {
          _logger.e('Upload rejected by the server: $uploadError');
          return {
            'success': false,
            'statusCode': response.statusCode,
            'response': response,
            'error': uploadError,
          };
        }

        _logger.i('File uploaded successfully: $uploadFileName');
        return {
          'success': true,
          'statusCode': response.statusCode,
          'response': response,
        };
      } else {
        _logger.e('Failed to upload file: Status ${response.statusCode}');
        return {
          'success': false,
          'statusCode': response.statusCode,
          'response': response,
          'error': 'Upload failed with status ${response.statusCode}',
        };
      }
    } catch (e) {
      if (cancelToken?.isCancelled == true) {
        _logger.i('Upload was cancelled: $e');
        return {'success': false, 'cancelled': true};
      }

      _logger.e('Error uploading file: $e');
      return {'success': false, 'error': 'Upload error: $e'};
    } finally {
      client.close();
    }
  }
}
