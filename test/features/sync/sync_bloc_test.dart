import 'dart:async';

import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/core/utils/saf_folder_index.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/repositories/book_details_repository.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/book_view/data/repositories/book_view_repository.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:calibre_web_companion/features/settings/data/models/settings_model.dart';
import 'package:calibre_web_companion/features/settings/data/repositories/settings_repository.dart';
import 'package:calibre_web_companion/features/shelf_details/data/repositories/shelf_details_repository.dart';
import 'package:calibre_web_companion/features/sync/bloc/sync_bloc.dart';
import 'package:calibre_web_companion/features/sync/bloc/sync_event.dart';
import 'package:calibre_web_companion/features/sync/bloc/sync_state.dart';
import 'package:calibre_web_companion/features/sync/data/models/sync_filter.dart';
import 'package:docman/docman.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Settings extends Fake implements SettingsModel {
  @override
  String get defaultDownloadPath => '';
}

class _SettingsRepository extends Fake implements SettingsRepository {
  @override
  Future<SettingsModel> getSettings() async => _Settings();
}

class _ShelfRepository extends Fake implements ShelfDetailsRepository {}

class _BookList extends Fake implements BookViewRepository {
  _BookList(this.count);
  final int count;

  @override
  Future<List<BookViewModel>> fetchBooks({
    required int offset,
    required int limit,
    String? searchQuery,
    String sortBy = '',
    String sortOrder = '',
    bool complete = false,
  }) async => [
    for (var i = offset + 1; i <= count && i <= offset + limit; i++)
      BookViewModel(id: i, uuid: 'u$i', title: 'Book $i', authors: 'A'),
  ];
}

class _Details extends Fake implements BookDetailsRepository {
  int running = 0;
  int maxRunning = 0;
  int singleRequests = 0;
  final batches = <int>[];
  final downloaded = <int>[];
  final failing = <int>{};
  bool batchFails = false;
  Completer<void>? gate;

  BookDetailsModel _model(BookViewModel book) => BookDetailsModel(
    id: book.id,
    uuid: book.uuid,
    title: book.title,
    authors: book.authors,
    formats: const ['epub'],
  );

  @override
  Future<Map<int, BookDetailsModel>> getBookDetailsBatch(
    List<BookViewModel> books,
  ) async {
    batches.add(books.length);
    if (batchFails) throw Exception('offline');
    return {for (final book in books) book.id: _model(book)};
  }

  @override
  Future<BookDetailsModel> getBookDetails(
    BookViewModel bookListModel,
    String bookUuid, {
    bool withCustomColumns = true,
  }) async {
    singleRequests++;
    return _model(bookListModel);
  }

  @override
  Future<Uint8List?> fetchCoverBytes(int bookId, String? coverUrl) async =>
      null;

  @override
  Future<String> downloadBookToDevice(
    BookDetailsModel book, {
    String format = 'epub',
    Function(int)? progressCallback,
  }) async {
    running++;
    if (running > maxRunning) maxRunning = running;
    await (gate?.future ??
        Future<void>.delayed(const Duration(milliseconds: 1)));
    running--;
    if (failing.contains(book.id)) throw Exception('broken');
    downloaded.add(book.id);
    return '/books/${book.id}.epub';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final logger = Logger(level: Level.off);
  late DownloadManager downloads;
  late OfflineLibraryRepository offline;
  late SharedPreferences prefs;

  Future<SyncBloc> create(_Details details, {required int books}) async {
    SharedPreferences.setMockInitialValues({'base_url': 'http://s'});
    prefs = await SharedPreferences.getInstance();
    downloads = DownloadManager(prefs: prefs, logger: logger);
    await downloads.initialize();
    offline = OfflineLibraryRepository(prefs: prefs, logger: logger);
    final bloc = SyncBloc(
      logger: logger,
      bookViewRepository: _BookList(books),
      bookDetailsRepository: details,
      downloadManager: downloads,
      settingsRepository: _SettingsRepository(),
      shelfDetailsRepository: _ShelfRepository(),
      offlineRepository: offline,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<SyncState> finished(SyncBloc bloc) =>
      bloc.stream.firstWhere((state) => state.status == SyncStatus.completed);

  test('downloads three books at a time and saves all of them', () async {
    final details = _Details()..failing.add(7);
    final bloc = await create(details, books: 120);
    final done = finished(bloc);
    bloc.add(const StartSync(SyncFilter()));
    final state = await done;
    await pumpEventQueue();

    expect(details.maxRunning, 3);
    expect(details.downloaded.toSet(), hasLength(119));
    expect(details.downloaded, hasLength(119));
    expect(state.syncedCount, 119);
    expect(
      state.queue.where((i) => i.status == 'error').map((i) => i.book.id),
      [7],
    );
    expect(details.batches, [50, 50, 20]);
    expect(details.singleRequests, 0);

    // Read back from storage: nothing may be left in an unsaved batch.
    expect(prefs.getString('downloaded_books_map'), contains('"u120"'));
    final stored = OfflineLibraryRepository(prefs: prefs, logger: logger);
    expect(stored.getAll(), hasLength(119));
  });

  test('loads details one by one when the batch fails', () async {
    final details = _Details()..batchFails = true;
    final bloc = await create(details, books: 4);
    final done = finished(bloc);
    bloc.add(const StartSync(SyncFilter()));
    expect((await done).syncedCount, 4);
    expect(details.singleRequests, 4);
  });

  test('downloads of a cancelled sync do not touch the next one', () async {
    final details = _Details()..gate = Completer<void>();
    final bloc = await create(details, books: 5);
    bloc.add(const StartSync(SyncFilter()));
    await bloc.stream.firstWhere(
      (s) => s.queue.where((i) => i.status == 'downloading').length == 3,
    );

    bloc.add(CancelSync());
    await bloc.stream.firstWhere((s) => s.status == SyncStatus.canceled);
    final done = finished(bloc);
    bloc.add(const StartSync(SyncFilter()));
    await bloc.stream.firstWhere((s) => s.status == SyncStatus.syncing);
    details.gate!.complete();
    details.gate = null;

    final state = await done;
    expect(state.queue.map((i) => i.status).toSet(), {'done'});
    expect(state.syncedCount, 5);
    expect(details.maxRunning, 3);
  });

  test('creates a missing folder once for books saved together', () async {
    final created = <String>[];
    const channel = MethodChannel('devdf.plugins/docman/action');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      if (args['action'] != 'createDirectory') return null;
      created.add(args['name'] as String);
      return {
        'name': args['name'],
        'type': 'directory',
        'uri': 'content://root/${args['name']}',
        'size': 0,
        'lastModified': 0,
        for (final flag in [
          'exists',
          'canRead',
          'canWrite',
          'canDelete',
          'canCreate',
          'canThumbnail',
        ])
          flag: true,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final index = SafFolderIndex();
    const root = DocumentFile(
      uri: 'content://root',
      type: 'directory',
      exists: true,
      canCreate: true,
    );
    final folders = await Future.wait([
      index.directory(root, 'King'),
      index.directory(root, 'King'),
      index.directory(root, 'Straub'),
    ]);

    expect(created, ['King', 'Straub']);
    expect(folders[0]!.uri, folders[1]!.uri);
  });
}
