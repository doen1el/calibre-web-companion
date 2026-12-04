import 'dart:io';

// An https:// URL on a port that only speaks plain HTTP fails in the TLS
// handshake: calibre answers in plain text (WRONG_VERSION_NUMBER), while
// Calibre-Web never answers the ClientHello, so the handshake stalls and
// ends in a timeout or "Bad file descriptor".
bool looksLikeTlsToPlainHttp(Object error) {
  final s = error.toString().toLowerCase();
  // A certificate problem means the server did speak TLS.
  if (s.contains('certificate')) return false;
  return s.contains('wrong_version_number') ||
      s.contains('wrong version number') ||
      s.contains('handshake') ||
      s.contains('bad file descriptor') ||
      s.contains('timed out') ||
      s.contains('timeoutexception') ||
      s.contains('connection closed') ||
      s.contains('connection reset');
}

// Whether the server behind an https:// [uri] answers over plain http on
// the same host and port.
Future<bool> answersOverPlainHttp(
  Uri uri, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (uri.scheme != 'https') return false;
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client
        .getUrl(uri.replace(scheme: 'http', port: uri.port))
        .timeout(timeout);
    request.followRedirects = false;
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    // nginx and others answer plain HTTP on their TLS port with a 400.
    return response.statusCode < 400 || response.statusCode == 401;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}
