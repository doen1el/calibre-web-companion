import 'package:equatable/equatable.dart';

class LoginCredentials extends Equatable {
  final String username;
  final String password;
  final String baseUrl;
  final String? serverType;
  // Optional label for the account switcher, shown instead of the address.
  final String? name;
  // Calibre-Web's "anonymous browsing": no account, the server's Guest user.
  final bool guest;

  const LoginCredentials({
    required this.username,
    required this.password,
    required this.baseUrl,
    this.serverType,
    this.name,
    this.guest = false,
  });

  bool get hasName => name != null && name!.trim().isNotEmpty;

  Map<String, String> toFormData() {
    // Without it Calibre-Web sets no remember cookie, and a session voided by
    // "Strong" session protection could only be restored with the password.
    return {'username': username, 'password': password, 'remember_me': 'on'};
  }

  Map<String, dynamic> toJson() {
    return {
      'username': username,
      'password': password,
      'baseUrl': baseUrl,
      'serverType': serverType,
      if (hasName) 'name': name!.trim(),
      if (guest) 'guest': true,
    };
  }

  factory LoginCredentials.fromJson(Map<String, dynamic> json) {
    return LoginCredentials(
      username: json['username'] ?? '',
      password: json['password'] ?? '',
      baseUrl: json['baseUrl'] ?? '',
      serverType: json['serverType'],
      name: json['name'] as String?,
      guest: json['guest'] == true,
    );
  }

  @override
  List<Object?> get props => [
    username,
    password,
    baseUrl,
    serverType,
    name,
    guest,
  ];
}
