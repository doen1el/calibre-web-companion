import 'package:calibre_web_companion/features/login/bloc/login_event.dart';
import 'package:calibre_web_companion/features/login/bloc/login_state.dart';
import 'package:calibre_web_companion/features/login/data/repositories/login_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logger/logger.dart';

class LoginBloc extends Bloc<LoginEvent, LoginState> {
  final LoginRepository loginRepository;
  final Logger logger;

  String? _pendingProbeUrl;

  LoginBloc({required this.loginRepository, required this.logger})
    : super(const LoginState()) {
    on<EnterUrl>(_onEnterUrl);
    on<EnterUsername>(_onEnterUsername);
    on<EnterPassword>(_onEnterPassword);
    on<SubmitLogin>(_onSubmitLogin);
    on<SubmitSsoLogin>(_onSubmitSsoLogin);
    on<CompleteMagicLinkLogin>(_onCompleteMagicLinkLogin);
    on<ResetLoginStatus>(_onResetLoginStatus);
    on<LoginLogOut>(_onLogOut);
    on<ChangeServerType>(_onChangeServerType);
    on<CheckEndpoint>(_onCheckEndpoint);
    on<FinalizeSsoLogin>(_onFinalizeSsoLogin);
    on<LoadStoredCredentials>(_onLoadStoredCredentials);
    on<LoadSavedAccounts>(_onLoadSavedAccounts);
    on<SwitchAccount>(_onSwitchAccount);
    on<RenameAccount>(_onRenameAccount);
    on<DeleteAccount>(_onDeleteAccount);
  }

  void _onEnterUrl(EnterUrl event, Emitter<LoginState> emit) {
    emit(state.copyWith(url: event.url));
  }

  void _onEnterUsername(EnterUsername event, Emitter<LoginState> emit) {
    emit(state.copyWith(username: event.username));
  }

  void _onEnterPassword(EnterPassword event, Emitter<LoginState> emit) {
    emit(state.copyWith(password: event.password));
  }

  void _onLogOut(LoginLogOut event, Emitter<LoginState> emit) {
    emit(const LoginState());
  }

  void _onChangeServerType(ChangeServerType event, Emitter<LoginState> emit) {
    emit(
      state.copyWith(
        serverType: event.serverType,
        endpointStatus: EndpointStatus.idle,
      ),
    );
  }

  Future<void> _onCheckEndpoint(
    CheckEndpoint event,
    Emitter<LoginState> emit,
  ) async {
    _pendingProbeUrl = event.url;

    if (event.url.trim().isEmpty) {
      emit(state.copyWith(endpointStatus: EndpointStatus.idle));
      return;
    }

    emit(state.copyWith(endpointStatus: EndpointStatus.checking));

    final (status, resolvedUrl) = await loginRepository.probeEndpoint(
      event.url,
      state.serverType,
    );

    if (_pendingProbeUrl != event.url) return;

    // The form mirrors state.url, so this also completes the URL field.
    emit(state.copyWith(endpointStatus: status, url: resolvedUrl));
  }

  static LoginErrorType _classifyLoginError(String? message) {
    final m = (message ?? '').toLowerCase();
    if (m.contains('guest access')) return LoginErrorType.guestDisabled;
    if (m.contains('invalid username') ||
        m.contains('invalid credentials') ||
        m.contains('401') ||
        m.contains('403')) {
      return LoginErrorType.invalidCredentials;
    }
    // Wrapped as "Connection error: …", which the check below would misread.
    if (m.contains('not an opds feed')) return LoginErrorType.generic;
    if (m.contains('socketexception') ||
        m.contains('failed host lookup') ||
        m.contains('connection') ||
        m.contains('timed out') ||
        m.contains('timeout') ||
        m.contains('handshake') ||
        m.contains('refused') ||
        m.contains('network is unreachable') ||
        m.contains('no address')) {
      return LoginErrorType.unreachable;
    }
    return LoginErrorType.generic;
  }

  Future<void> _onSubmitLogin(
    SubmitLogin event,
    Emitter<LoginState> emit,
  ) async {
    emit(
      state.copyWith(
        status: LoginStatus.loading,
        loadingType: LoginLoadingType.standard,
        errorMessage: null,
        errorType: LoginErrorType.none,
      ),
    );

    try {
      final result = await loginRepository.login(
        event.guest ? '' : state.username,
        event.guest ? '' : state.password,
        state.url,
        state.serverType,
        guest: event.guest,
      );

      if (result.isSuccess) {
        logger.i('Login successful');
        emit(
          state.copyWith(
            status: LoginStatus.success,
            loadingType: LoginLoadingType.initial,
          ),
        );
      } else if (result.isRedirect) {
        logger.i('Redirect detected to: ${result.redirectUrl}');
        emit(
          state.copyWith(
            status: LoginStatus.redirect,
            redirectUrl: result.redirectUrl,
            loadingType: LoginLoadingType.initial,
          ),
        );
      } else {
        logger.w('Login failed');
        final errorType =
            result.plainHttpOnly
                ? LoginErrorType.plainHttpOnly
                : _classifyLoginError(result.errorMessage);
        emit(
          state.copyWith(
            status: LoginStatus.failure,
            errorMessage: result.errorMessage ?? 'Login failed',
            errorType: errorType,
            loadingType: LoginLoadingType.initial,
            endpointStatus: _endpointStatusAfterFailure(errorType),
          ),
        );
      }
    } catch (e) {
      final errorType = _classifyLoginError(e.toString());
      emit(
        state.copyWith(
          status: LoginStatus.failure,
          errorMessage: e.toString(),
          errorType: errorType,
          loadingType: LoginLoadingType.initial,
          endpointStatus: _endpointStatusAfterFailure(errorType),
        ),
      );
    }
  }

  // Rejected without credentials means the server wants some, so the form
  // reveals the (otherwise optional) credential fields.
  EndpointStatus _endpointStatusAfterFailure(LoginErrorType errorType) {
    final credentialsOptional =
        state.serverType == ServerType.opds ||
        state.serverType == ServerType.calibre;
    if (credentialsOptional &&
        errorType == LoginErrorType.invalidCredentials &&
        state.username.isEmpty &&
        state.password.isEmpty) {
      return EndpointStatus.authRequired;
    }
    return state.endpointStatus;
  }

  Future<void> _onSubmitSsoLogin(
    SubmitSsoLogin event,
    Emitter<LoginState> emit,
  ) async {
    emit(
      state.copyWith(
        status: LoginStatus.loading,
        loadingType: LoginLoadingType.sso,
        errorMessage: null,
      ),
    );
    try {
      final result = await loginRepository.login(
        '',
        '',
        state.url,
        state.serverType,
      );

      if (result.isRedirect) {
        logger.i('SSO Redirect detected to: ${result.redirectUrl}');
        emit(
          state.copyWith(
            status: LoginStatus.redirect,
            redirectUrl: result.redirectUrl,
            loadingType: LoginLoadingType.initial,
          ),
        );
      } else if (result.isSuccess) {
        logger.i('SSO login successful (already logged in)');
        emit(
          state.copyWith(
            status: LoginStatus.success,
            loadingType: LoginLoadingType.initial,
          ),
        );
      } else {
        logger.w('SSO Login failed: ${result.errorMessage}');
        emit(
          state.copyWith(
            status: LoginStatus.failure,
            errorMessage: result.errorMessage ?? 'SSO Login failed',
            errorType: _classifyLoginError(result.errorMessage),
            loadingType: LoginLoadingType.initial,
          ),
        );
      }
    } catch (e) {
      logger.e('Error during SSO login submission: $e');
      emit(
        state.copyWith(
          status: LoginStatus.failure,
          errorMessage: e.toString(),
          errorType: _classifyLoginError(e.toString()),
          loadingType: LoginLoadingType.initial,
        ),
      );
    }
  }

  Future<void> _onCompleteMagicLinkLogin(
    CompleteMagicLinkLogin event,
    Emitter<LoginState> emit,
  ) async {
    emit(
      state.copyWith(
        status: LoginStatus.loading,
        loadingType: LoginLoadingType.sso,
      ),
    );
    final result = await loginRepository.completeMagicLinkLogin(
      state.url,
      state.username,
      state.password,
    );
    if (result.isSuccess) {
      emit(
        state.copyWith(
          status: LoginStatus.success,
          loadingType: LoginLoadingType.initial,
        ),
      );
    } else {
      emit(
        state.copyWith(
          status: LoginStatus.failure,
          errorMessage: result.errorMessage,
          errorType: _classifyLoginError(result.errorMessage),
          loadingType: LoginLoadingType.initial,
        ),
      );
    }
  }

  void _onResetLoginStatus(ResetLoginStatus event, Emitter<LoginState> emit) {
    emit(
      state.copyWith(
        status: LoginStatus.initial,
        redirectUrl: null,
        errorMessage: null,
      ),
    );
  }

  Future<void> _onLoadStoredCredentials(
    LoadStoredCredentials event,
    Emitter<LoginState> emit,
  ) async {
    try {
      final credentials = await loginRepository.getStoredCredentials();
      final serverType = await loginRepository.getStoredServerType();

      if (credentials != null) {
        emit(
          state.copyWith(
            url: credentials.baseUrl,
            username: credentials.username,
            password: credentials.password,
            serverType: serverType,
          ),
        );
        logger.i('Stored credentials and server type loaded successfully');
      }
    } catch (e) {
      logger.e('Error loading stored credentials: $e');
    }
  }

  Future<void> _onFinalizeSsoLogin(
    FinalizeSsoLogin event,
    Emitter<LoginState> emit,
  ) async {
    emit(
      state.copyWith(
        status: LoginStatus.loading,
        loadingType: LoginLoadingType.sso,
      ),
    );

    try {
      final result = await loginRepository.finalizeSso(
        event.cookieHeader,
        event.userAgent,
        event.baseUrl,
        event.username,
        event.password,
      );

      if (result.isSuccess) {
        logger.i('SSO Finalization successful');
        emit(
          state.copyWith(
            status: LoginStatus.success,
            loadingType: LoginLoadingType.initial,
          ),
        );
      } else {
        emit(
          state.copyWith(
            status: LoginStatus.failure,
            errorMessage: result.errorMessage,
            errorType: _classifyLoginError(result.errorMessage),
            loadingType: LoginLoadingType.initial,
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          status: LoginStatus.failure,
          errorMessage: e.toString(),
          errorType: _classifyLoginError(e.toString()),
          loadingType: LoginLoadingType.initial,
        ),
      );
    }
  }

  Future<void> _onLoadSavedAccounts(
    LoadSavedAccounts event,
    Emitter<LoginState> emit,
  ) async {
    final accounts = await loginRepository.getSavedAccounts();
    emit(state.copyWith(savedAccounts: accounts));
  }

  Future<void> _onSwitchAccount(
    SwitchAccount event,
    Emitter<LoginState> emit,
  ) async {
    emit(state.copyWith(status: LoginStatus.loading));

    await loginRepository.clearSession();

    final accountServerType = event.credentials.serverType;
    final ServerType targetServerType = ServerType.values.firstWhere(
      (e) =>
          e.name == accountServerType ||
          (accountServerType == 'grimmory' && e == ServerType.booklore),
      orElse: () => ServerType.calibreWeb,
    );

    emit(
      state.copyWith(
        url: event.credentials.baseUrl,
        username: event.credentials.username,
        password: event.credentials.password,
        serverType: targetServerType,
      ),
    );

    add(SubmitLogin(guest: event.credentials.guest));
  }

  Future<void> _onRenameAccount(
    RenameAccount event,
    Emitter<LoginState> emit,
  ) async {
    await loginRepository.renameAccount(event.credentials, event.name);
    final accounts = await loginRepository.getSavedAccounts();
    emit(state.copyWith(savedAccounts: accounts));
  }

  Future<void> _onDeleteAccount(
    DeleteAccount event,
    Emitter<LoginState> emit,
  ) async {
    await loginRepository.removeAccount(event.credentials);
    add(const LoadSavedAccounts());
  }
}
