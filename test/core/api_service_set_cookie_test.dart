import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const remember =
      'remember_token=r.1; Expires=Mon, 27 Dec 2027 22:36:19 GMT; '
      'HttpOnly; Path=/; SameSite=Strict';
  const session = 'session=.s-1; HttpOnly; Path=/; SameSite=Lax';

  String parse(String? header) =>
      ApiService().buildCookieHeaderFromSetCookie(header);

  // package:http joins repeated Set-Cookie headers with ',', the app's own
  // no-redirect requests with ', '.
  for (final separator in [',', ', ']) {
    test('keeps every cookie when joined with "$separator"', () {
      expect(
        parse('$remember$separator$session'),
        'remember_token=r.1; session=.s-1',
      );
      expect(
        parse('$session$separator$remember'),
        'session=.s-1; remember_token=r.1',
      );
    });
  }

  test('does not mistake the comma in Expires for a cookie separator', () {
    expect(parse(remember), 'remember_token=r.1');
  });

  test('empty for a missing header', () {
    expect(parse(null), '');
    expect(parse(''), '');
  });
}
