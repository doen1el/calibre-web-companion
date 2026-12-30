import 'dart:io';

import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/core/services/reader_cache_service.dart';
import 'package:calibre_web_companion/core/services/widget_service.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_bloc.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_event.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/repositories/book_details_repository.dart';
import 'package:calibre_web_companion/features/book_details/data/repositories/reading_progress_repository.dart';
import 'package:calibre_web_companion/features/book_details/presentation/widgets/download_to_device_widget.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:calibre_web_companion/features/offline/data/services/local_copy_service.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _book = BookDetailsModel(
  id: 1,
  uuid: 'u1',
  title: 'Es',
  authors: 'Stephen King',
  formats: ['epub'],
);

class _Details extends Fake implements BookDetailsRepository {
  @override
  Future<BookDetailsModel> getBookDetails(
    BookViewModel bookListModel,
    String bookUuid, {
    bool withCustomColumns = true,
  }) async => _book;
}

class _Progress extends Fake implements ReadingProgressRepository {
  @override
  Future<String?> getBestLocation(String bookUuid) async => null;
}

class _Widgets extends Fake implements WidgetService {}

void main() {
  testWidgets('a downloaded book can be removed from its details', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('remove_download');
    addTearDown(() => dir.deleteSync(recursive: true));
    addTearDown(GetIt.instance.reset);
    final file = File('${dir.path}/Es.epub')..writeAsStringSync('x');

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final logger = Logger(level: Level.off);
    final downloads = DownloadManager(prefs: prefs, logger: logger);
    await downloads.registerDownload('u1', file.path);
    GetIt.instance.registerSingleton(
      LocalCopyService(
        downloadManager: downloads,
        offlineRepository: OfflineLibraryRepository(
          prefs: prefs,
          logger: logger,
        ),
        readerCache: ReaderCacheService(
          prefs: prefs,
          logger: logger,
          baseDirectory: () async => dir,
        ),
      ),
    );
    final bloc = BookDetailsBloc(
      repository: _Details(),
      progressRepository: _Progress(),
      downloadManager: downloads,
      widgetService: _Widgets(),
      logger: logger,
    );
    addTearDown(bloc.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: const DownloadToDeviceWidget(book: _book, isLoading: false),
          ),
        ),
      ),
    );
    bloc.add(
      const LoadBookDetails(
        BookViewModel(id: 1, uuid: 'u1', title: 'Es', authors: 'Stephen King'),
        'u1',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from device'));
    await tester.pumpAndSettle();
    expect(file.existsSync(), isTrue, reason: 'asks first');

    await tester.tap(find.text('Remove'));
    for (var i = 0; i < 20 && downloads.isBookDownloaded('u1'); i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();

    expect(file.existsSync(), isFalse);
    expect(downloads.isBookDownloaded('u1'), isFalse);
    expect(find.byIcon(Icons.download_rounded), findsOneWidget);
  });
}
