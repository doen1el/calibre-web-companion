import 'package:calibre_web_companion/features/settings/presentation/widgets/deleted_books_button.dart';
import 'package:calibre_web_companion/features/sync/data/services/deleted_books_service.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('only books of this server are preselected', (tester) async {
    Set<String>? selected;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed: () async {
                  selected = await showDialog<Set<String>>(
                    context: context,
                    builder:
                        (_) => const DeletedBooksDialog(
                          result: DeletedBooksResult(
                            uncheckedCount: 0,
                            books: [
                              DeletedBook(
                                uuid: 'a',
                                title: 'Known',
                                authors: 'A',
                                originConfirmed: true,
                              ),
                              DeletedBook(
                                uuid: 'b',
                                title: 'Unknown',
                                authors: '',
                                originConfirmed: false,
                              ),
                            ],
                          ),
                        ),
                  );
                },
                child: const Text('open'),
              ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from device'));
    await tester.pumpAndSettle();

    expect(selected, {'a'});
  });
}
