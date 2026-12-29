import 'dart:async';
import 'dart:convert';

import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/snackbar.dart';
import 'package:calibre_web_companion/core/utils/http_header_utils.dart';
import 'package:calibre_web_companion/features/homepage/presentation/pages/home_page.dart';
import 'package:calibre_web_companion/features/login/bloc/login_bloc.dart';
import 'package:calibre_web_companion/features/login/bloc/login_event.dart';
import 'package:calibre_web_companion/features/login/bloc/login_state.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:get_it/get_it.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class WebViewLoginPage extends StatefulWidget {
  final String redirectUrl;
  final String baseUrl;
  final String? username;
  final String? password;
  final bool isReauth;

  const WebViewLoginPage({
    super.key,
    required this.redirectUrl,
    required this.baseUrl,
    this.username,
    this.password,
    this.isReauth = false,
  });

  @override
  State<WebViewLoginPage> createState() => _WebViewLoginPageState();
}

class _WebViewLoginPageState extends State<WebViewLoginPage> {
  InAppWebViewController? _webViewController;
  final CookieManager _cookieManager = CookieManager.instance();
  final Logger _logger = Logger();

  bool _isLoading = true;
  String _currentUrl = '';
  bool _isExtracting = false;
  Map<String, String>? _customHeaders;
  bool _allowSelfSigned = false;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.redirectUrl;
    _clearSession();
    _loadCustomHeaders();
  }

  Future<void> _loadCustomHeaders() async {
    Map<String, String> headers = const {};
    try {
      final prefs = await SharedPreferences.getInstance();
      headers = parseCustomHeaders(
        prefs.getString(customHeadersPrefsKey) ?? '[]',
        username: widget.username ?? prefs.getString('username'),
      );
      _allowSelfSigned = prefs.getBool('allow_self_signed') ?? false;
    } catch (e) {
      _logger.w('Could not load custom headers for the web view: $e');
    }
    if (mounted) setState(() => _customHeaders = headers);
  }

  Future<void> _clearSession() async {
    _logger.i('Clearing previous session...');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('calibre_web_session');
      await prefs.remove('calibre_web_cookie');
      await GetIt.I<ApiService>().initialize();
    } catch (e) {
      _logger.w('Error clearing session: $e');
    }
  }

  bool _isLoginSuccessPage(String url) {
    try {
      final currentUri = Uri.parse(url);
      final baseUri = Uri.parse(widget.baseUrl);
      if (currentUri.host != baseUri.host) return false;
      if (currentUri.path == '/' || currentUri.path.isEmpty) return true;
      if (currentUri.path.contains('/login')) return false;
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Whether Calibre-Web Automated 5.0+ says the web view is signed in, null
  /// for any other server. Its single-page app opens the base URL signed out,
  /// so the address alone does not tell (#251).
  Future<bool?> _signedInApiV1(InAppWebViewController controller) async {
    try {
      final base = Uri.parse(
        widget.baseUrl,
      ).path.replaceFirst(RegExp(r'/+$'), '');
      final answer = await controller.evaluateJavascript(
        source: '''
(function () {
  try {
    var request = new XMLHttpRequest();
    request.open('GET', ${jsonEncode('$base/api/v1/auth/me')}, false);
    request.setRequestHeader('Accept', 'application/json');
    request.send();
    return request.status + ' ' + request.responseText;
  } catch (e) {
    return '';
  }
})()''',
      );
      return ApiService.signedInFromAuthMe(answer?.toString() ?? '');
    } catch (e) {
      _logger.w('Could not ask the web view for its session: $e');
      return null;
    }
  }

  String _cookieHeaderFromCookies(List<Cookie> cookies) {
    final map = <String, String>{};
    for (final c in cookies) {
      final name = c.name.trim();
      final value = c.value;
      if (name.isEmpty || value.isEmpty) continue;
      map[name] = value;
    }
    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  Future<List<Cookie>> _safeGetCookies(String url) async {
    try {
      return await _cookieManager.getCookies(url: WebUri(url));
    } catch (e) {
      return const <Cookie>[];
    }
  }

  Set<String> _cookieUrlCandidates() {
    final urls = <String>{};

    void addForUrl(String raw) {
      if (raw.isEmpty) return;
      try {
        final uri = Uri.parse(raw);
        if (uri.host.isEmpty) return;
        final scheme = uri.scheme.isEmpty ? 'https' : uri.scheme;
        urls.add('$scheme://${uri.host}/');
        final parts = uri.host.split('.');
        for (int i = 1; i <= parts.length - 2; i++) {
          urls.add('$scheme://${parts.sublist(i).join('.')}/');
        }
      } catch (_) {}
    }

    addForUrl(widget.baseUrl);
    addForUrl(_currentUrl);
    addForUrl(widget.redirectUrl);
    return urls;
  }

  Future<void> _extractCookiesAndFinish() async {
    if (_isExtracting || !mounted) return;
    setState(() => _isExtracting = true);

    try {
      final allCookies = <Cookie>[];
      for (final url in _cookieUrlCandidates()) {
        allCookies.addAll(await _safeGetCookies(url));
      }

      final userAgent = await _webViewController?.evaluateJavascript(
        source: 'navigator.userAgent',
      );

      final cookieHeader = _cookieHeaderFromCookies(allCookies);

      if (cookieHeader.isNotEmpty) {
        _logger.i(
          'Cookies extracted (${allCookies.length}). Delegating to Bloc...',
        );

        if (!mounted) return;

        context.read<LoginBloc>().add(
          FinalizeSsoLogin(
            cookieHeader: cookieHeader,
            userAgent: userAgent?.toString() ?? '',
            baseUrl: widget.baseUrl,
            username: widget.username,
            password: widget.password,
          ),
        );
      } else {
        _logger.w('No cookies found yet.');
        if (mounted) setState(() => _isExtracting = false);
      }
    } catch (e) {
      _logger.e('Error extracting cookies: $e');
      if (mounted) setState(() => _isExtracting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;

    return BlocListener<LoginBloc, LoginState>(
      listener: (context, state) {
        if (state.status == LoginStatus.success) {
          context.showSnackBar(localizations.loginSuccessfull, isError: false);
          if (widget.isReauth) {
            _logger.i('SSO session renewed via Bloc. Returning to caller.');
            Navigator.of(context).pop(true);
          } else {
            _logger.i('SSO Login finalized via Bloc. Navigating home.');
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(builder: (context) => const HomePage()),
              (route) => false,
            );
          }
        } else if (state.status == LoginStatus.failure) {
          _logger.e('SSO Finalization failed: ${state.errorMessage}');
          setState(() => _isExtracting = false);
          context.showErrorSnackBar(
            state.errorMessage,
            fallback: AppLocalizations.of(context)!.failedToLognIn,
            showNetworkErrors: true,
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(localizations.ssoLogin),
          leading: IconButton(
            tooltip: AppLocalizations.of(context)!.close,
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            IconButton(
              tooltip: AppLocalizations.of(context)!.reload,
              icon: const Icon(Icons.refresh),
              onPressed: () => _webViewController?.reload(),
            ),
          ],
        ),
        body: Column(
          children: [
            if (_isLoading || _isExtracting) const LinearProgressIndicator(),

            if (_currentUrl.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(8.0),
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                width: double.infinity,
                child: Text(
                  _currentUrl,
                  style: Theme.of(context).textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),

            if (_customHeaders == null)
              const Expanded(child: SizedBox.shrink())
            else
              Expanded(
                child: InAppWebView(
                  initialUrlRequest: URLRequest(
                    url: WebUri(widget.redirectUrl),
                    headers: _customHeaders!.isEmpty ? null : _customHeaders,
                  ),
                  onWebViewCreated: (controller) {
                    _webViewController = controller;
                  },
                  // iOS asks for every HTTPS load; null keeps the system check.
                  onReceivedServerTrustAuthRequest: (
                    controller,
                    challenge,
                  ) async {
                    if (!_allowSelfSigned) return null;
                    return ServerTrustAuthResponse(
                      action: ServerTrustAuthResponseAction.PROCEED,
                    );
                  },
                  onLoadStart: (controller, url) {
                    if (mounted) {
                      setState(() {
                        _isLoading = true;
                        _currentUrl = url.toString();
                      });
                    }
                  },
                  onLoadStop: (controller, url) async {
                    if (mounted) {
                      setState(() {
                        _isLoading = false;
                        _currentUrl = url.toString();
                      });
                    }

                    final urlString = url.toString();
                    if (_isLoginSuccessPage(urlString) &&
                        await _signedInApiV1(controller) != false) {
                      await _extractCookiesAndFinish();
                    }
                  },
                  // A single-page app signs in without loading a new page.
                  onUpdateVisitedHistory: (controller, url, _) async {
                    if (_isLoginSuccessPage(url.toString()) &&
                        await _signedInApiV1(controller) == true) {
                      await _extractCookiesAndFinish();
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
