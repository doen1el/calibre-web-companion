class MagicLinkTicket {
  final String token;
  final String csrfToken;
  final String verifyUrl;

  const MagicLinkTicket({
    required this.token,
    required this.csrfToken,
    required this.verifyUrl,
  });
}

enum MagicLinkStatus { pending, approved, expired }

class MagicLinkDisabledException implements Exception {
  const MagicLinkDisabledException();

  @override
  String toString() => 'Magic link login is disabled on this server';
}
