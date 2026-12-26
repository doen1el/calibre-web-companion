import 'package:calibre_web_companion/features/book_details/presentation/widgets/reader_format_picker.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('uses the preferred format regardless of the server order', () {
    expect(resolveReaderFormat(['KFX', 'EPUB'], 'epub'), 'epub');
  });

  test('asks when there is no preference or the book lacks it', () {
    expect(resolveReaderFormat(['kfx', 'epub'], ''), isNull);
    expect(resolveReaderFormat(['kfx', 'pdf'], 'epub'), isNull);
  });

  test('a single format needs no question', () {
    expect(resolveReaderFormat(['KFX'], 'epub'), 'kfx');
    expect(resolveReaderFormat(['epub', 'EPUB'], ''), 'epub');
  });

  testWidgets('the sheet marks downloaded formats and returns the choice', (
    tester,
  ) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed: () async {
                  picked = await pickReaderFormat(
                    context,
                    formats: const ['KFX', 'EPUB'],
                    preferredFormat: '',
                    downloadedFormats: const {'kfx'},
                  );
                },
                child: const Text('open'),
              ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Already downloaded'), findsOneWidget);
    await tester.tap(find.text('EPUB'));
    await tester.pumpAndSettle();
    expect(picked, 'epub');
  });
}
