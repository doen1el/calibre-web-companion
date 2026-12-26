import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final files =
      Directory('lib/l10n')
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.arb'))
          .toList();

  // Weblate exports untranslated strings as "", which hides the English
  // fallback and leaves blank labels in the app.
  for (final file in files) {
    test('${file.uri.pathSegments.last} has no empty strings', () {
      final strings = jsonDecode(file.readAsStringSync()) as Map;
      final empty = [
        for (final entry in strings.entries)
          if (entry.value == '') entry.key,
      ];
      expect(empty, isEmpty);
    });
  }
}
