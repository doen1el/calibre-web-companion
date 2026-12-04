import 'dart:ui';

// Stored as language_code when the app follows the device language, which
// is also the default until a language is picked in the settings.
const systemLanguageCode = 'system';

// The first of the device's preferred languages the app is translated into.
Locale resolveAppLocale(List<Locale>? preferred, Iterable<Locale> supported) {
  for (final locale in preferred ?? const <Locale>[]) {
    for (final candidate in supported) {
      if (candidate.languageCode == locale.languageCode) return candidate;
    }
  }
  return const Locale('en');
}

// The locale MaterialApp is pinned to, or null to follow the device.
Locale? chosenAppLocale(String? languageCode) =>
    languageCode == null ||
            languageCode.isEmpty ||
            languageCode == systemLanguageCode
        ? null
        : Locale(languageCode);
