import 'package:calibre_web_companion/features/login/bloc/login_state.dart';
import 'package:calibre_web_companion/features/login/data/models/login_credentials.dart';
import 'package:equatable/equatable.dart';

abstract class LoginEvent extends Equatable {
  const LoginEvent();

  @override
  List<Object?> get props => [];
}

class EnterUrl extends LoginEvent {
  final String url;

  const EnterUrl(this.url);

  @override
  List<Object?> get props => [url];
}

class EnterUsername extends LoginEvent {
  final String username;

  const EnterUsername(this.username);

  @override
  List<Object?> get props => [username];
}

class EnterPassword extends LoginEvent {
  final String password;

  const EnterPassword(this.password);

  @override
  List<Object?> get props => [password];
}

class SubmitLogin extends LoginEvent {
  final bool guest;

  const SubmitLogin({this.guest = false});

  @override
  List<Object?> get props => [guest];
}

class SubmitSsoLogin extends LoginEvent {
  const SubmitSsoLogin();
}

class CompleteMagicLinkLogin extends LoginEvent {
  const CompleteMagicLinkLogin();
}

class ResetLoginStatus extends LoginEvent {
  const ResetLoginStatus();
}

class LoginLogOut extends LoginEvent {
  const LoginLogOut();
}

class LoadStoredCredentials extends LoginEvent {
  const LoadStoredCredentials();
}

class ChangeServerType extends LoginEvent {
  final ServerType serverType;
  const ChangeServerType(this.serverType);

  @override
  List<Object?> get props => [serverType];
}

class CheckEndpoint extends LoginEvent {
  final String url;
  const CheckEndpoint(this.url);

  @override
  List<Object?> get props => [url];
}

class FinalizeSsoLogin extends LoginEvent {
  final String cookieHeader;
  final String userAgent;
  final String baseUrl;
  final String? username;
  final String? password;

  const FinalizeSsoLogin({
    required this.cookieHeader,
    required this.userAgent,
    required this.baseUrl,
    this.username,
    this.password,
  });

  @override
  List<Object?> get props => [
    cookieHeader,
    userAgent,
    baseUrl,
    username,
    password,
  ];
}

class LoadSavedAccounts extends LoginEvent {
  const LoadSavedAccounts();
}

class SwitchAccount extends LoginEvent {
  final LoginCredentials credentials;
  const SwitchAccount(this.credentials);
  @override
  List<Object?> get props => [credentials];
}

class RenameAccount extends LoginEvent {
  final LoginCredentials credentials;
  final String name;
  const RenameAccount(this.credentials, this.name);
  @override
  List<Object?> get props => [credentials, name];
}

class DeleteAccount extends LoginEvent {
  final LoginCredentials credentials;
  const DeleteAccount(this.credentials);
  @override
  List<Object?> get props => [credentials];
}
