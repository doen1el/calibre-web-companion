import 'package:calibre_web_companion/core/exceptions/redirect_exception.dart';
import 'package:calibre_web_companion/core/utils/network_error.dart';
import 'package:calibre_web_companion/core/utils/plain_http_hint.dart';
import 'package:calibre_web_companion/features/login/bloc/login_state.dart';
import 'package:calibre_web_companion/features/login/data/datasources/login_remote_datasource.dart';
import 'package:calibre_web_companion/features/login/data/models/login_credentials.dart';
import 'package:calibre_web_companion/features/login/data/models/magic_link.dart';
import 'package:logger/logger.dart';

abstract class LoginFailure {}

class NetworkFailure extends LoginFailure {}

class InvalidCredentialsFailure extends LoginFailure {}

class RedirectFailure extends LoginFailure {
  final String location;
  RedirectFailure(this.location);
}

class LoginRepository {
  final LoginRemoteDataSource dataSource;
  final Logger logger;

  LoginRepository({required this.dataSource, required this.logger});

  Future<LoginResult> login(
    String username,
    String password,
    String baseUrl,
    ServerType serverType, {
    bool guest = false,
  }) async {
    try {
      final credentials = LoginCredentials(
        username: username,
        password: password,
        baseUrl: baseUrl,
        guest: guest,
      );

      await dataSource.login(credentials, serverType);
      return LoginResult.success();
    } on RedirectException catch (e) {
      String redirectUrl = e.location;

      if (redirectUrl.startsWith('//')) {
        final scheme = Uri.parse(baseUrl).scheme;
        redirectUrl = '$scheme:$redirectUrl';
      } else if (redirectUrl.startsWith('/')) {
        final cleanBase =
            baseUrl.endsWith('/')
                ? baseUrl.substring(0, baseUrl.length - 1)
                : baseUrl;
        redirectUrl = '$cleanBase$redirectUrl';
      }

      return LoginResult.redirect(redirectUrl);
    } catch (e) {
      if (await _isPlainHttpOnly(baseUrl, e)) {
        logger.w('$baseUrl fails over TLS but answers over plain http');
        return LoginResult.plainHttpOnly(e.toString());
      }
      return LoginResult.failure(e.toString());
    }
  }

  Future<bool> _isPlainHttpOnly(String baseUrl, Object error) async {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || uri.scheme != 'https') return false;
    if (!looksLikeTlsToPlainHttp(error)) return false;
    return answersOverPlainHttp(uri);
  }

  Future<bool> isLoggedIn() async {
    try {
      final isSessionValid = await dataSource.canAccessWebsite();
      if (isSessionValid) {
        return true;
      }
    } catch (e) {
      if (isNetworkError(e) && await dataSource.hasStoredAccount()) {
        logger.i('Server unreachable; keeping session for offline mode.');
        return true;
      }
      logger.w('Session check failed: $e');
    }

    logger.i('Session invalid or expired. Attempting auto-relogin...');

    try {
      final credentials = await dataSource.getStoredCredentials();
      final serverType = await getStoredServerType();

      if (credentials != null && credentials.username.isNotEmpty) {
        await dataSource.login(credentials, serverType);
        logger.i('Auto-relogin successful');
        return true;
      } else {
        logger.i(
          'No stored credentials found (SSO user?). Manual login required.',
        );
      }
    } catch (e) {
      if (isNetworkError(e) && await dataSource.hasStoredAccount()) {
        logger.i('Auto-relogin failed due to connectivity; offline mode.');
        return true;
      }
      logger.w('Auto-relogin failed: $e');
    }

    return false;
  }

  Future<LoginCredentials?> getStoredCredentials() async {
    return dataSource.getStoredCredentials();
  }

  Future<ServerType> getStoredServerType() async {
    return dataSource.getStoredServerType();
  }

  Future<(EndpointStatus, String?)> probeEndpoint(
    String url,
    ServerType serverType,
  ) {
    return dataSource.probeEndpoint(url, serverType);
  }

  Future<LoginResult> finalizeSso(
    String cookieHeader,
    String userAgent,
    String baseUrl,
    String? username,
    String? password,
  ) async {
    try {
      await dataSource.finalizeSsoSession(
        cookieHeader: cookieHeader,
        userAgent: userAgent,
        baseUrl: baseUrl,
        username: username,
        password: password,
      );
      return LoginResult.success();
    } catch (e) {
      return LoginResult.failure(e.toString());
    }
  }

  Future<MagicLinkTicket> startMagicLinkLogin(String baseUrl) =>
      dataSource.startMagicLinkLogin(baseUrl);

  Future<MagicLinkStatus> pollMagicLinkLogin(MagicLinkTicket ticket) =>
      dataSource.pollMagicLinkLogin(ticket);

  Future<LoginResult> completeMagicLinkLogin(
    String baseUrl,
    String username,
    String password,
  ) async {
    try {
      await dataSource.completeMagicLinkLogin(
        LoginCredentials(
          username: username,
          password: password,
          baseUrl: baseUrl,
        ),
      );
      return LoginResult.success();
    } catch (e) {
      return LoginResult.failure(e.toString());
    }
  }

  Future<List<LoginCredentials>> getSavedAccounts() async {
    return dataSource.getSavedAccounts();
  }

  Future<void> renameAccount(LoginCredentials credentials, String name) {
    return dataSource.renameAccount(credentials, name);
  }

  Future<void> removeAccount(LoginCredentials credentials) async {
    return dataSource.removeAccount(credentials);
  }

  Future<void> clearSession() async {
    return dataSource.clearSessionForAccountSwitch();
  }
}

class LoginResult {
  final bool isSuccess;
  final bool isRedirect;
  final String? redirectUrl;
  final String? errorMessage;
  final bool plainHttpOnly;

  LoginResult._({
    required this.isSuccess,
    required this.isRedirect,
    this.redirectUrl,
    this.errorMessage,
    this.plainHttpOnly = false,
  });

  factory LoginResult.success() =>
      LoginResult._(isSuccess: true, isRedirect: false);

  factory LoginResult.redirect(String url) =>
      LoginResult._(isSuccess: false, isRedirect: true, redirectUrl: url);

  factory LoginResult.failure(String message) =>
      LoginResult._(isSuccess: false, isRedirect: false, errorMessage: message);

  // https:// was used for a server that only answers over plain http.
  factory LoginResult.plainHttpOnly(String message) => LoginResult._(
    isSuccess: false,
    isRedirect: false,
    errorMessage: message,
    plainHttpOnly: true,
  );
}
