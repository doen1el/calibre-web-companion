import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? strip(String? header) =>
      ApiService.cookieWithoutCalibreWebSession(header);

  test('drops the Flask session and keeps the remember cookie', () {
    expect(strip('session=abc; remember_token=1|xyz'), 'remember_token=1|xyz');
  });

  test('keeps cookies of a proxy in front of Calibre-Web', () {
    expect(
      strip('authelia_session=p; session=abc; remember_token=r'),
      'authelia_session=p; remember_token=r',
    );
  });

  test('honours COOKIE_PREFIX', () {
    expect(
      strip('cw_session=abc; cw_remember_token=r; session=other'),
      'cw_remember_token=r; session=other',
    );
  });

  test('null without a remember cookie or without a session to drop', () {
    expect(strip(null), isNull);
    expect(strip('session=abc'), isNull);
    expect(strip('remember_token=r'), isNull);
    expect(strip('session=abc; remember_token='), isNull);
  });
}
