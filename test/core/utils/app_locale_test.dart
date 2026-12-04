import 'dart:ui';

import 'package:calibre_web_companion/core/utils/app_locale.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const supported = AppLocalizations.supportedLocales;

  test('follows the device language until one is picked', () {
    expect(chosenAppLocale(null), isNull);
    expect(chosenAppLocale(systemLanguageCode), isNull);
    expect(chosenAppLocale('fr'), const Locale('fr'));
  });

  test('uses the first preferred language the app is translated into', () {
    expect(
      resolveAppLocale(const [Locale('de', 'DE')], supported),
      const Locale('de'),
    );
    // iOS lists every preferred language: skip the untranslated ones.
    expect(
      resolveAppLocale(const [Locale('ja'), Locale('fr', 'CA')], supported),
      const Locale('fr'),
    );
  });

  test('falls back to English, not to the first supported locale', () {
    expect(
      resolveAppLocale(const [Locale('ja')], supported),
      const Locale('en'),
    );
    expect(resolveAppLocale(null, supported), const Locale('en'));
  });
}
