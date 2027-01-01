import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/features/offline/data/models/offline_book_model.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:calibre_web_companion/shared/widgets/downloaded_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late DownloadManager downloads;
  late OfflineLibraryRepository offline;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'base_url': 'http://s'});
    final prefs = await SharedPreferences.getInstance();
    final logger = Logger(level: Level.off);
    downloads = DownloadManager(prefs: prefs, logger: logger);
    await downloads.initialize();
    offline = OfflineLibraryRepository(prefs: prefs, logger: logger);
    GetIt.instance
      ..registerSingleton<DownloadManager>(downloads)
      ..registerSingleton<OfflineLibraryRepository>(offline);
  });
  tearDown(GetIt.instance.reset);

  Future<void> show(WidgetTester tester, String uuid) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DownloadedBadge(uuid: uuid, bookId: 7),
    ),
  );

  testWidgets('follows downloads and removals', (tester) async {
    await show(tester, 'u1');
    expect(find.byType(Icon), findsNothing);

    await downloads.registerDownload('u1', '/Book.epub');
    await tester.pump();
    expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);

    await downloads.unregisterDownload('u1');
    await tester.pump();
    expect(find.byType(Icon), findsNothing);
  });

  testWidgets('finds books listed without a uuid by their id', (tester) async {
    await offline.saveBook(
      const OfflineBookModel(
        uuid: 'u1',
        id: 7,
        title: 'T',
        authors: 'A',
        series: '',
        seriesIndex: 0,
        filePath: '/Book.epub',
        format: 'epub',
        savedAt: 0,
      ),
    );
    await downloads.registerDownload('u1', '/Book.epub');
    await show(tester, '');
    expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);
  });
}
