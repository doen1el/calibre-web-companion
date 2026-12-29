import 'dart:convert';
import 'dart:io';

import 'package:calibre_web_companion/core/exceptions/api_v1_exception.dart';
import 'package:calibre_web_companion/core/exceptions/redirect_exception.dart';
import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/utils/http_header_utils.dart';
import 'package:calibre_web_companion/features/login/bloc/login_state.dart';
import 'package:calibre_web_companion/features/login/data/models/login_credentials.dart';
import 'package:calibre_web_companion/features/login/data/models/magic_link.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LoginRemoteDataSource {
  final ApiService apiService;
  final Logger logger;

  LoginRemoteDataSource({required this.apiService, required this.logger});

  Future<bool> login(
    LoginCredentials credentials,
    ServerType serverType,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedServerType =
          serverType == ServerType.booklore ? 'grimmory' : serverType.name;

      await prefs.setString('base_url', credentials.baseUrl);
      await prefs.setString('username', credentials.username);
      await prefs.setString('password', credentials.password);
      await prefs.setString('server_type', storedServerType);
      await prefs.setBool('is_guest_session', credentials.guest);
      await apiService.forgetApiVersion();

      bool isLoggedIn = false;

      if (serverType == ServerType.calibre) {
        await apiService.initialize();
        isLoggedIn = await _loginCalibre(credentials);
      } else if (serverType == ServerType.opds ||
          serverType == ServerType.booklore) {
        // Only a URL parse error may fall back to the raw URL. Falling back on a
        // failed login probed the server root instead, which on Calibre-Web is
        // the HTML login page and "succeeded" without credentials.
        String origin = credentials.baseUrl;
        String path = '';
        try {
          final uri = Uri.parse(credentials.baseUrl);
          origin = uri.origin;
          path = uri.path + (uri.hasQuery ? '?${uri.query}' : '');
        } catch (e) {
          logger.w('Error parsing OPDS URL, falling back: $e');
        }
        await prefs.setString('base_url', origin);
        await apiService.initialize();

        final feedPath = await _loginOpds(credentials, path);
        if (feedPath != path) {
          credentials = LoginCredentials(
            username: credentials.username,
            password: credentials.password,
            baseUrl: '$origin$feedPath',
            serverType: credentials.serverType,
          );
        }

        await prefs.setString('base_url', credentials.baseUrl);
        await apiService.initialize();
        isLoggedIn = true;
      } else if (credentials.guest) {
        isLoggedIn = await _loginCalibreWebGuest();
      } else {
        await apiService.initialize();
        isLoggedIn = await _loginCalibreWeb(credentials);
      }

      if (isLoggedIn) {
        await _saveAccountToHistory(credentials, serverType);
      }

      return isLoggedIn;
    } on RedirectException {
      rethrow;
    } catch (e) {
      logger.e('Error during login: $e');
      throw Exception('Connection error: ${e.toString().split(': ').last}');
    }
  }

  /// Returns the feed path that was logged in to, which differs from
  /// [endpoint] when a Calibre-Web base URL was given instead of its feed.
  Future<String> _loginOpds(
    LoginCredentials credentials,
    String endpoint,
  ) async {
    logger.i('Attempting OPDS login to endpoint: "$endpoint"...');

    final hasCredentials =
        credentials.username.isNotEmpty || credentials.password.isNotEmpty;

    Future<http.Response> fetch(String path) => apiService.get(
      endpoint: path,
      authMethod: hasCredentials ? AuthMethod.basic : AuthMethod.none,
      followRedirects: true,
      checkStatus: false,
    );

    var response = await fetch(endpoint);

    if (response.statusCode == 200 && _isHtml(response)) {
      final feedPath = _calibreWebFeedPath(endpoint);
      if (feedPath != null) {
        final feedResponse = await fetch(feedPath);
        if (!_isHtml(feedResponse) && feedResponse.statusCode != 404) {
          logger.i('Using Calibre-Web OPDS feed at "$feedPath"');
          endpoint = feedPath;
          response = feedResponse;
        }
      }
    }

    if (response.statusCode == 200) {
      if (_isHtml(response)) {
        logger.w('OPDS endpoint returned HTML instead of a feed');
        throw Exception('Not an OPDS feed (got an HTML page)');
      }
      logger.i('OPDS Login successful');
      return endpoint;
    } else if (response.statusCode == 401 || response.statusCode == 403) {
      logger.w('OPDS Login failed - invalid credentials or auth required');
      throw Exception('Invalid username or password');
    } else {
      throw Exception('Server returned ${response.statusCode}');
    }
  }

  // Calibre-Web serves its HTML UI at the base URL and the feed under /opds.
  String? _calibreWebFeedPath(String path) {
    if (path.contains('?') || path.contains('/opds')) return null;
    final trimmed =
        path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    return '$trimmed/opds';
  }

  bool _isHtml(http.Response response) {
    final contentType = response.headers['content-type'] ?? '';
    if (contentType.contains('html')) return true;
    final head = response.body.trimLeft().toLowerCase();
    return head.startsWith('<!doctype html') || head.startsWith('<html');
  }

  Future<bool> _loginCalibre(LoginCredentials credentials) async {
    logger.i('Attempting Calibre content server login...');

    final response = await apiService.get(
      endpoint: '/ajax/library-info',
      authMethod: AuthMethod.auto,
      followRedirects: true,
    );

    if (response.statusCode == 401 || response.statusCode == 403) {
      logger.w('Calibre login failed - invalid credentials or auth required');
      throw Exception('Invalid username or password');
    }

    if (response.statusCode != 200) {
      throw Exception('Server returned ${response.statusCode}');
    }

    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final libraryMap =
          (decoded['library_map'] as Map?)?.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          ) ??
          <String, String>{};
      final defaultLibrary = decoded['default_library']?.toString();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('calibre_library_map', jsonEncode(libraryMap));

      final selectedLibrary =
          (defaultLibrary != null && libraryMap.containsKey(defaultLibrary))
              ? defaultLibrary
              : (libraryMap.keys.isNotEmpty ? libraryMap.keys.first : null);

      if (selectedLibrary != null) {
        await prefs.setString('calibre_library_id', selectedLibrary);
      } else {
        await prefs.remove('calibre_library_id');
      }

      logger.i(
        'Calibre login successful. Libraries: ${libraryMap.length}, '
        'selected: $selectedLibrary',
      );
      return true;
    } catch (e) {
      logger.e('Failed to parse Calibre library-info: $e');
      throw Exception('Unexpected response from Calibre server');
    }
  }

  /// Calibre-Web serves the Guest user to requests without a session when
  /// "anonymous browsing" is on; otherwise they land on the login page.
  Future<bool> _loginCalibreWebGuest() async {
    final prefs = await SharedPreferences.getInstance();
    // A previous account's session would otherwise be sent along later.
    await prefs.remove('calibre_web_cookie');
    await prefs.remove('calibre_web_session');
    await prefs.setBool('is_sso_session', false);
    await apiService.initialize();

    if (await _guestCanBrowse()) {
      logger.i('Guest access granted');
      return true;
    }
    throw Exception(
      'Guest access is not enabled on this server (anonymous browsing is off)',
    );
  }

  Future<bool> _guestCanBrowse() async {
    final response = await apiService.probeBookList(
      authMethod: AuthMethod.none,
    );
    return response.statusCode == 200 &&
        !response.body.trimLeft().startsWith('<');
  }

  Future<bool> _loginCalibreWeb(LoginCredentials credentials) async {
    final prefs = await SharedPreferences.getInstance();
    if (credentials.username.isEmpty && credentials.password.isEmpty) {
      logger.i('Attempting SSO login...');
      await _startSsoLogin(credentials.baseUrl);
      logger.i('Existing session is still valid, no SSO web view needed.');
      return true;
    }

    if (await apiService.usesApiV1()) {
      await _loginApiV1(credentials);
      await prefs.setBool('is_sso_session', false);
      await apiService.initialize();
      logger.i('Login successful');
      return true;
    }

    final http.Response response;
    try {
      // The CSRF token is read from GET /login first, which already fails on
      // a server without that page.
      response = await apiService.post(
        endpoint: '/login',
        body: credentials.toFormData(),
        authMethod: AuthMethod.none,
        contentType: 'application/x-www-form-urlencoded',
        useCsrf: true,
      );
    } catch (e) {
      if (e is! RedirectException && await _isCalibreContentServer()) {
        throw _wrongServerTypeCalibre();
      }
      rethrow;
    }

    if (response.statusCode == 200 || response.statusCode == 302) {
      final isSuccess = !response.body.contains('flash_danger');

      if (isSuccess) {
        await prefs.setBool('is_sso_session', false);
        if (response.headers.containsKey('set-cookie')) {
          final cookie = response.headers['set-cookie']!;
          await prefs.setString('calibre_web_session', cookie);
          await apiService.initialize();
          logger.i('Session cookie saved');
        } else {
          logger.w('No cookie received in login response');
        }
        logger.i('Login successful');
        return true;
      } else {
        logger.w('Login failed - invalid credentials');
        throw Exception('Invalid username or password');
      }
    }

    logger.e(
      'Login failed: ${response.reasonPhrase ?? response.body} ${response.statusCode}',
    );
    if (response.statusCode == 404 && await _isCalibreContentServer()) {
      throw _wrongServerTypeCalibre();
    }
    throw Exception(response.reasonPhrase ?? response.body);
  }

  Future<void> _loginApiV1(LoginCredentials credentials) async {
    try {
      await apiService.loginApiV1(credentials.username, credentials.password);
    } on ApiV1Exception catch (e) {
      logger.w('Login failed: $e');
      throw Exception(
        e.statusCode == 401 ? 'Invalid username or password' : e.message,
      );
    }
  }

  Exception _wrongServerTypeCalibre() => Exception(
    'This is a calibre content server, not Calibre-Web. '
    'Choose "Calibre" as the server type',
  );

  // The stock calibre server has no /login, so picking "Calibre-Web" for it
  // only ever showed a bare 404 (#154).
  Future<bool> _isCalibreContentServer() async {
    try {
      final response = await apiService.get(
        endpoint: '/ajax/library-info',
        authMethod: AuthMethod.none,
        checkStatus: false,
      );
      final challenge = response.headers['www-authenticate'] ?? '';
      return (response.statusCode == 200 &&
              response.body.contains('library_map')) ||
          (response.statusCode == 401 &&
              challenge.toLowerCase().contains('calibre'));
    } catch (_) {
      return false;
    }
  }

  Future<void> _startSsoLogin(String baseUrl) async {
    if (await _hasValidCalibreWebSession()) return;

    try {
      await apiService.get(
        endpoint: '/',
        authMethod: AuthMethod.cookie,
        followRedirects: false,
        extraHeaders: ApiService.browserAcceptHeaders,
      );
    } on RedirectException {
      rethrow;
    } catch (e) {
      logger.w('SSO probe did not redirect: $e');
    }

    logger.i('No redirect received, opening the web view at the base URL.');
    throw RedirectException(baseUrl);
  }

  Future<bool> _hasValidCalibreWebSession() async {
    try {
      final response = await apiService.probeBookList();

      return response.statusCode == 200 &&
          !response.body.trimLeft().startsWith('<');
    } catch (e) {
      logger.i('No usable session yet: $e');
      return false;
    }
  }

  Future<bool> canAccessWebsite() async {
    logger.i('Checking if user can access website...');
    final prefs = await SharedPreferences.getInstance();
    final baseUrl = prefs.getString('base_url');
    final serverType = await getStoredServerType();

    if (serverType == ServerType.booklore) {
      final response = await apiService.get(
        endpoint: '/catalog',
        authMethod: AuthMethod.basic,
      );

      if (response.statusCode == 200) {
        logger.i('Grimmory access check successful.');
        return true;
      } else {
        logger.w(
          'Grimmory access check failed with status: ${response.statusCode}',
        );
        return false;
      }
    }

    if (serverType == ServerType.calibre) {
      await apiService.initialize();
      final response = await apiService.get(
        endpoint: '/ajax/library-info',
        authMethod: AuthMethod.auto,
      );

      if (response.statusCode == 200) {
        logger.i('Calibre access check successful.');
        return true;
      } else {
        logger.w(
          'Calibre access check failed with status: ${response.statusCode}',
        );
        return false;
      }
    }

    if (prefs.getBool('is_guest_session') ?? false) {
      await apiService.initialize();
      return _guestCanBrowse();
    }

    final cookie =
        prefs.getString('calibre_web_cookie') ??
        prefs.getString('calibre_web_session');

    if (baseUrl == null || cookie == null || cookie.isEmpty) {
      return false;
    }

    await apiService.initialize();

    await Future.delayed(const Duration(milliseconds: 100));

    int attempts = 0;
    while (attempts < 2) {
      try {
        final response = await apiService.probeBookList(followRedirects: false);

        if (response.statusCode == 200) {
          if (response.body.trim().startsWith('<!DOCTYPE') ||
              response.body.contains('<html')) {
            logger.w(
              'Session check failed: Received HTML (Login Page) instead of JSON.',
            );
            return false;
          }

          logger.i('Session is valid.');
          return true;
        } else if (response.statusCode == 302 || response.statusCode == 301) {
          logger.w(
            'Session check failed: Redirect detected (Status ${response.statusCode}).',
          );
          return false;
        }

        logger.w('Session check failed with status: ${response.statusCode}');

        if (response.statusCode == 401 || response.statusCode == 403) {
          return false;
        }

        attempts++;
        if (attempts < 2) {
          await Future.delayed(const Duration(milliseconds: 500));
        }
      } catch (e) {
        attempts++;
        logger.w('Session validation attempt $attempts failed: $e');

        if (attempts >= 2) rethrow;
        await Future.delayed(const Duration(milliseconds: 1000));
      }
    }
    return false;
  }

  Future<bool> hasStoredAccount() async {
    final prefs = await SharedPreferences.getInstance();
    final baseUrl = prefs.getString('base_url');
    return baseUrl != null && baseUrl.isNotEmpty;
  }

  Future<void> clearSessionForAccountSwitch() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('calibre_web_session');
    await prefs.remove('calibre_web_cookie');
    await prefs.remove('user_agent');
    await prefs.remove('calibre_library_id');
    await prefs.remove('calibre_library_map');
    await prefs.remove('is_sso_session');
    await apiService.reset();
  }

  Future<void> _saveAccountToHistory(
    LoginCredentials credentials,
    ServerType type,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> history = prefs.getStringList('saved_accounts') ?? [];

    String? name;
    history.removeWhere((item) {
      try {
        final Map<String, dynamic> json = jsonDecode(item);
        final match =
            json['baseUrl'] == credentials.baseUrl &&
            json['username'] == credentials.username;
        // A new login must not drop the name given to this account.
        if (match) name ??= json['name'] as String?;
        return match;
      } catch (_) {
        return false;
      }
    });

    final entry = credentials.toJson();
    entry['serverType'] = type == ServerType.booklore ? 'grimmory' : type.name;
    if (name != null && !entry.containsKey('name')) entry['name'] = name;

    history.insert(0, jsonEncode(entry));

    await prefs.setStringList('saved_accounts', history);
  }

  Future<List<LoginCredentials>> getSavedAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> history = prefs.getStringList('saved_accounts') ?? [];

    final currentBaseUrl = prefs.getString('base_url');
    final currentUsername = prefs.getString('username');
    final currentPassword = prefs.getString('password');
    final currentServerTypeStr = prefs.getString('server_type');

    if (currentBaseUrl != null && currentBaseUrl.isNotEmpty) {
      bool isAlreadySaved = false;

      for (final String item in history) {
        try {
          final Map<String, dynamic> json = jsonDecode(item);
          if (json['baseUrl'] == currentBaseUrl &&
              json['username'] == (currentUsername ?? '')) {
            isAlreadySaved = true;
            break;
          }
        } catch (_) {}
      }

      if (!isAlreadySaved) {
        final newEntry = {
          'baseUrl': currentBaseUrl,
          'username': currentUsername ?? '',
          'password': currentPassword ?? '',
          'serverType': currentServerTypeStr ?? ServerType.calibreWeb.name,
        };

        history.insert(0, jsonEncode(newEntry));

        await prefs.setStringList('saved_accounts', history);
        logger.i('Automatically migrated current account to saved history.');
      }
    }

    return history
        .map((item) {
          try {
            return LoginCredentials.fromJson(jsonDecode(item));
          } catch (e) {
            return null;
          }
        })
        .whereType<LoginCredentials>()
        .toList();
  }

  Future<void> renameAccount(LoginCredentials credentials, String name) async {
    final prefs = await SharedPreferences.getInstance();
    final history = prefs.getStringList('saved_accounts') ?? [];
    final trimmed = name.trim();

    for (var i = 0; i < history.length; i++) {
      try {
        final Map<String, dynamic> json = jsonDecode(history[i]);
        if (json['baseUrl'] != credentials.baseUrl ||
            json['username'] != credentials.username) {
          continue;
        }
        if (trimmed.isEmpty) {
          json.remove('name');
        } else {
          json['name'] = trimmed;
        }
        history[i] = jsonEncode(json);
      } catch (_) {}
    }

    await prefs.setStringList('saved_accounts', history);
  }

  Future<void> removeAccount(LoginCredentials credentials) async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> history = prefs.getStringList('saved_accounts') ?? [];

    history.removeWhere((item) {
      try {
        final Map<String, dynamic> json = jsonDecode(item);
        return json['baseUrl'] == credentials.baseUrl &&
            json['username'] == credentials.username;
      } catch (_) {
        return false;
      }
    });

    await prefs.setStringList('saved_accounts', history);
  }

  Future<LoginCredentials?> getStoredCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    final baseUrl = prefs.getString('base_url');
    final username = prefs.getString('username');
    final password = prefs.getString('password');

    if (baseUrl != null && username != null && password != null) {
      return LoginCredentials(
        baseUrl: baseUrl,
        username: username,
        password: password,
      );
    }

    return null;
  }

  /// The returned URL is set when the feed was found under a different URL
  /// than the one entered (a Calibre-Web base URL without `/opds`).
  Future<(EndpointStatus, String?)> probeEndpoint(
    String url,
    ServerType serverType,
  ) async {
    final trimmed = url.trim();
    final afterScheme = trimmed.replaceFirst(RegExp(r'^https?://'), '');

    if (!afterScheme.contains(RegExp(r'[a-zA-Z0-9]')) ||
        !afterScheme.contains('.')) {
      return (EndpointStatus.idle, null);
    }

    var base = trimmed;
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);

    final String probeUrl;
    switch (serverType) {
      case ServerType.calibre:
        probeUrl = '$base/ajax/library-info';
      case ServerType.calibreWeb:
        probeUrl = '$base/';
      case ServerType.booklore:
        probeUrl = base.endsWith('/api/v1/opds') ? base : '$base/api/v1/opds';
      case ServerType.opds:
        probeUrl = base;
    }

    final uri = Uri.tryParse(probeUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return (EndpointStatus.idle, null);
    }

    HttpClient? client;
    try {
      final prefs = await SharedPreferences.getInstance();
      final allowSelfSigned = prefs.getBool('allow_self_signed') ?? false;

      client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 8);
      if (allowSelfSigned) {
        client.badCertificateCallback = (cert, host, port) => true;
      }

      final customHeaders = parseCustomHeaders(
        prefs.getString(customHeadersPrefsKey) ?? '[]',
        username: prefs.getString('username'),
      );

      Future<(int, bool)> probe(Uri target) async {
        final request = await client!.getUrl(target);
        request.followRedirects = true;
        customHeaders.forEach(request.headers.set);
        final response = await request.close().timeout(
          const Duration(seconds: 10),
        );
        final isHtml = response.headers.contentType?.subType == 'html';
        await response.drain<void>();
        return (response.statusCode, isHtml);
      }

      var (code, isHtml) = await probe(uri);
      String? resolvedUrl;

      if (serverType == ServerType.opds && code == 200 && isHtml) {
        final feedPath = _calibreWebFeedPath(uri.path);
        if (feedPath != null) {
          final (feedCode, feedIsHtml) = await probe(
            uri.replace(path: feedPath),
          );
          if (!feedIsHtml && feedCode != 404) {
            code = feedCode;
            resolvedUrl = '$base/opds';
          }
        }
      }

      if (code == 401 || code == 403) {
        return (EndpointStatus.authRequired, resolvedUrl);
      }
      if (code >= 200 && code < 400) {
        return (EndpointStatus.reachable, resolvedUrl);
      }
      return (EndpointStatus.unreachable, null);
    } catch (e) {
      logger.w('Endpoint probe failed for $probeUrl: $e');
      return (EndpointStatus.unreachable, null);
    } finally {
      client?.close();
    }
  }

  Future<ServerType> getStoredServerType() async {
    final prefs = await SharedPreferences.getInstance();
    final typeStr = prefs.getString('server_type');
    if (typeStr == ServerType.opds.name) {
      return ServerType.opds;
    } else if (typeStr == ServerType.booklore.name || typeStr == 'grimmory') {
      return ServerType.booklore;
    } else if (typeStr == ServerType.calibre.name) {
      return ServerType.calibre;
    }
    return ServerType.calibreWeb;
  }

  /// Calibre-Web's "magic link" remote login: this device gets a token, the
  /// user approves it in any browser they are signed in to, and the next poll
  /// logs this session in. Browsers can use passkeys, the in-app web view
  /// cannot (#243).
  Future<MagicLinkTicket> startMagicLinkLogin(String baseUrl) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('base_url', baseUrl);
    await prefs.setString('server_type', ServerType.calibreWeb.name);
    await prefs.setBool('is_guest_session', false);
    await prefs.setBool('is_sso_session', false);
    await prefs.remove('calibre_web_cookie');
    await prefs.remove('calibre_web_session');
    await apiService.forgetApiVersion();
    await apiService.initialize();

    // The server builds its own link from the Host it sees, which behind a
    // reverse proxy can be an internal address.
    final base =
        baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl;

    if (await apiService.usesApiV1()) {
      final token = await _startMagicLinkApiV1();
      return MagicLinkTicket(
        token: token,
        csrfToken: '',
        verifyUrl: '$base/verify/$token',
      );
    }

    final response = await apiService.get(
      endpoint: '/remote/login',
      authMethod: AuthMethod.none,
      checkStatus: false,
    );
    if (response.statusCode == 403) throw const MagicLinkDisabledException();

    final document = html_parser.parse(response.body);
    final token =
        document.querySelector('#verify_url')?.attributes['data-token'];
    final csrf =
        document.querySelector('input[name="csrf_token"]')?.attributes['value'];
    if (token == null || token.isEmpty || csrf == null || csrf.isEmpty) {
      logger.w('No magic link token in /remote/login (${response.statusCode})');
      throw const MagicLinkDisabledException();
    }

    return MagicLinkTicket(
      token: token,
      csrfToken: csrf,
      verifyUrl: '$base/verify/$token',
    );
  }

  Future<String> _startMagicLinkApiV1() async {
    try {
      final ticket = await apiService.requestApiV1(
        'POST',
        '/auth/remote/start',
        allowReauth: false,
      );
      return (ticket as Map)['token'].toString();
    } on ApiV1Exception catch (e) {
      if (e.statusCode == 403) throw const MagicLinkDisabledException();
      rethrow;
    }
  }

  Future<MagicLinkStatus> _pollMagicLinkApiV1(String token) async {
    try {
      final result = await apiService.requestApiV1(
        'GET',
        '/auth/remote/status',
        queryParams: {'token': token},
        allowReauth: false,
      );
      return switch ((result as Map)['status']) {
        'verified' => MagicLinkStatus.approved,
        'pending' => MagicLinkStatus.pending,
        _ => MagicLinkStatus.expired,
      };
    } on ApiV1Exception catch (e) {
      if (e.statusCode == 403) throw const MagicLinkDisabledException();
      if (e.statusCode == 404) return MagicLinkStatus.expired;
      rethrow;
    }
  }

  Future<MagicLinkStatus> pollMagicLinkLogin(MagicLinkTicket ticket) async {
    if (await apiService.usesApiV1()) return _pollMagicLinkApiV1(ticket.token);

    final response = await apiService.post(
      endpoint: '/ajax/verify_token',
      body: {'token': ticket.token, 'csrf_token': ticket.csrfToken},
      authMethod: AuthMethod.cookie,
      contentType: 'application/x-www-form-urlencoded',
      extraHeaders: const {'X-Requested-With': 'XMLHttpRequest'},
      checkStatus: false,
    );
    if (response.statusCode == 403) throw const MagicLinkDisabledException();

    final Object? data;
    try {
      data = jsonDecode(response.body);
    } catch (_) {
      throw Exception(
        'Unexpected magic link response (${response.statusCode})',
      );
    }
    final status = data is Map ? data['status'] : null;
    switch (status) {
      case 'success':
        return MagicLinkStatus.approved;
      case 'not_verified':
        return MagicLinkStatus.pending;
      default:
        // Unknown and expired tokens alike: the user has to start over.
        return MagicLinkStatus.expired;
    }
  }

  Future<void> completeMagicLinkLogin(LoginCredentials credentials) async {
    final prefs = await SharedPreferences.getInstance();
    // Optional, only for the OPDS endpoints, which need HTTP Basic.
    await prefs.setString('username', credentials.username);
    await prefs.setString('password', credentials.password);
    await apiService.initialize();

    final response = await apiService.probeBookList();
    if (response.statusCode != 200 ||
        response.body.trimLeft().startsWith('<')) {
      await prefs.remove('calibre_web_cookie');
      throw Exception('Magic link session was not accepted');
    }
    await _saveAccountToHistory(credentials, ServerType.calibreWeb);
  }

  Future<void> finalizeSsoSession({
    required String cookieHeader,
    required String userAgent,
    required String baseUrl,
    String? username,
    String? password,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString('base_url', baseUrl);
    await prefs.setString('user_agent', userAgent);
    await prefs.setString('calibre_web_cookie', cookieHeader);
    await prefs.remove('calibre_web_session');
    await prefs.setBool('is_sso_session', true);

    if (username != null && username.isNotEmpty) {
      await prefs.setString('username', username);
    }
    if (password != null && password.isNotEmpty) {
      await prefs.setString('password', password);
    }

    await apiService.initialize();

    try {
      final response = await apiService.probeBookList();

      if (response.statusCode >= 400) {
        throw Exception('Server returned ${response.statusCode}');
      }
      if (response.body.trim().startsWith('<!DOCTYPE') ||
          response.body.contains('<html')) {
        throw Exception('Session probe failed');
      }

      logger.i('SSO Session successfully validated.');
    } catch (e) {
      await prefs.remove('calibre_web_cookie');
      logger.e('SSO Validation failed: $e');
      throw Exception('SSO Validation failed: $e');
    }
  }
}
