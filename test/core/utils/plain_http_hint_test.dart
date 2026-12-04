import 'dart:io';

import 'package:calibre_web_companion/core/utils/plain_http_hint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  var status = 302;

  setUp(() async {
    status = 302;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = status;
      await req.response.close();
    });
  });

  tearDown(() => server.close(force: true));

  Uri httpsUri() => Uri.parse('https://127.0.0.1:${server.port}/');

  test('the error of https:// on a plain HTTP port is recognised', () async {
    final client = HttpClient();
    Object? error;
    try {
      await (await client.getUrl(httpsUri())).close();
    } catch (e) {
      error = e;
    } finally {
      client.close(force: true);
    }
    expect(error, isNotNull);
    expect(looksLikeTlsToPlainHttp(error!), isTrue);
  });

  test('certificate errors are not mistaken for plain HTTP', () {
    expect(
      looksLikeTlsToPlainHttp(
        const HandshakeException(
          'Handshake error in client (CERTIFICATE_VERIFY_FAILED)',
        ),
      ),
      isFalse,
    );
    expect(
      looksLikeTlsToPlainHttp(
        const SocketException('Bad file descriptor (OS Error, errno = 9)'),
      ),
      isTrue,
    );
  });

  test('detects a server that answers over plain http', () async {
    expect(await answersOverPlainHttp(httpsUri()), isTrue);
  });

  test(
    'a 400 from a TLS port probed over http is no plain-HTTP server',
    () async {
      status = 400;
      expect(await answersOverPlainHttp(httpsUri()), isFalse);
    },
  );

  test('nothing listening means no hint', () async {
    final port = server.port;
    await server.close(force: true);
    expect(
      await answersOverPlainHttp(Uri.parse('https://127.0.0.1:$port/')),
      isFalse,
    );
  });
}
