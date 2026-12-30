import 'dart:io';

import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/core/utils/saf_folder_index.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/repositories/book_details_repository.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/book_view/data/repositories/book_view_repository.dart';
import 'package:calibre_web_companion/features/offline/data/models/offline_book_model.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:calibre_web_companion/features/settings/data/models/settings_model.dart';
import 'package:calibre_web_companion/features/settings/data/repositories/settings_repository.dart';
import 'package:calibre_web_companion/features/shelf_details/data/repositories/shelf_details_repository.dart';
import 'package:calibre_web_companion/features/sync/bloc/sync_event.dart';
import 'package:calibre_web_companion/features/sync/bloc/sync_state.dart';
import 'package:calibre_web_companion/features/sync/data/models/sync_filter.dart';
import 'package:docman/docman.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:logger/logger.dart';

class SyncBloc extends Bloc<SyncEvent, SyncState> {
  final Logger logger;
  final BookViewRepository bookViewRepository;
  final BookDetailsRepository bookDetailsRepository;
  final DownloadManager downloadManager;
  final SettingsRepository settingsRepository;
  final ShelfDetailsRepository shelfDetailsRepository;
  final OfflineLibraryRepository offlineRepository;

  static const _parallelDownloads = 3;
  static const _detailsBatchSize = 50;

  int _activeDownloads = 0;

  // Downloads of a cancelled sync still finish; they must not touch the queue
  // of the next one.
  int _run = 0;
  Future<_SyncTarget>? _target;
  final _detailBatches = <int, Future<Map<int, BookDetailsModel>>>{};

  SyncBloc({
    required this.logger,
    required this.bookViewRepository,
    required this.bookDetailsRepository,
    required this.downloadManager,
    required this.settingsRepository,
    required this.shelfDetailsRepository,
    required this.offlineRepository,
  }) : super(const SyncState()) {
    on<CheckForUnsyncedBooks>(_onCheckForUnsyncedBooks);
    on<StartSync>(_onStartSync);
    on<ConfirmSyncFromPreview>(_onConfirmSyncFromPreview);
    on<PauseSync>(_onPauseSync);
    on<ResumeSync>(_onResumeSync);
    on<CancelSync>(_onCancelSync);
    on<ProcessNextSyncItem>(_onProcessNextSyncItem);
  }

  Future<void> _onCheckForUnsyncedBooks(
    CheckForUnsyncedBooks event,
    Emitter<SyncState> emit,
  ) async {}

  Future<void> _onStartSync(StartSync event, Emitter<SyncState> emit) async {
    final settings = await settingsRepository.getSettings();

    if (Platform.isAndroid && settings.defaultDownloadPath.isEmpty) {
      emit(
        state.copyWith(
          status: SyncStatus.error,
          errorMessage: 'Please configure a download folder in Settings first.',
        ),
      );
      return;
    }

    emit(
      state.copyWith(
        status: SyncStatus.scanning,
        filter: event.filter,
        previewBooks: [],
        queue: [],
        syncedCount: 0,
        totalBooksToCheck: 0,
        errorMessage: null,
      ),
    );

    logger.i(
      'Starting Sync (DryRun: ${event.dryRun}) with filter: ${event.filter}',
    );

    try {
      final books = await _fetchAndFilterBooks(event.filter);

      if (books.isEmpty) {
        emit(
          state.copyWith(
            status: SyncStatus.idle,
            errorMessage: 'No books found matching your filters.',
          ),
        );
        return;
      }

      if (event.dryRun) {
        emit(state.copyWith(status: SyncStatus.preview, previewBooks: books));
      } else {
        final queue = books.map((b) => SyncQueueItem(book: b)).toList();
        _beginRun();

        emit(
          state.copyWith(
            status: SyncStatus.syncing,
            queue: queue,
            totalBooksToCheck: books.length,
            syncedCount: 0,
            currentProgress: 0.0,
          ),
        );

        add(ProcessNextSyncItem());
      }
    } catch (e) {
      logger.e('Error during sync start: $e');
      emit(
        state.copyWith(status: SyncStatus.error, errorMessage: e.toString()),
      );
    }
  }

  Future<void> _onConfirmSyncFromPreview(
    ConfirmSyncFromPreview event,
    Emitter<SyncState> emit,
  ) async {
    if (state.status != SyncStatus.preview || state.previewBooks.isEmpty) {
      return;
    }
    final queue =
        state.previewBooks.map((b) => SyncQueueItem(book: b)).toList();
    _beginRun();
    emit(
      state.copyWith(
        status: SyncStatus.syncing,
        queue: queue,
        syncedCount: 0,
        totalBooksToCheck: queue.length,
      ),
    );
    add(ProcessNextSyncItem());
  }

  Future<List<BookViewModel>> _fetchAndFilterBooks(SyncFilter filter) async {
    List<BookViewModel> sourceList = [];

    if (filter.shelfId != null && filter.shelfId!.isNotEmpty) {
      logger.d('Fetching books from Shelf ID: ${filter.shelfId}');
      try {
        final shelfDetails = await shelfDetailsRepository.getShelfDetails(
          filter.shelfId!,
        );

        final uuidToIdMap = await _fetchOpdsDownloadIds(filter.shelfId!);

        sourceList =
            shelfDetails.books.map((sb) {
              final idStr = sb.id.toString();
              int parsedId = 0;

              if (uuidToIdMap.containsKey(sb.uuid)) {
                parsedId = uuidToIdMap[sb.uuid]!;
              } else {
                final cleanId = idStr.replaceAll('urn:uuid:', '');
                if (uuidToIdMap.containsKey(cleanId)) {
                  parsedId = uuidToIdMap[cleanId]!;
                }
              }

              if (parsedId == 0) {
                parsedId = _tryParseFallbackId(idStr);
              }

              if (parsedId == 0) {
                logger.d(
                  'Could not resolve download ID for book "${sb.title}" (UUID: ${sb.uuid}). Download might fail.',
                );
              }

              return BookViewModel(
                id: parsedId,
                uuid: sb.uuid,
                title: sb.title,
                authors: sb.authors,
                coverUrl: sb.coverUrl,
                formats: sb.formats,
                tags: sb.tags,
              );
            }).toList();

        logger.d('Loaded ${sourceList.length} books from shelf.');
      } catch (e) {
        logger.e('Failed to load shelf: $e');
        throw Exception('Could not load shelf ${filter.shelfId}');
      }
    } else {
      logger.d('Fetching ALL books from Library (paginated)...');
      sourceList = await _fetchAllBooks();
      logger.d('Loaded total of ${sourceList.length} books from library.');
    }

    logger.i('Applying filters to ${sourceList.length} items.');

    return _applyLocalFilters(sourceList, filter);
  }

  Future<Map<String, int>> _fetchOpdsDownloadIds(String shelfId) async {
    final Map<String, int> map = {};
    try {
      final apiService = GetIt.I<ApiService>();
      final response = await apiService.get(endpoint: '/opds/shelf/$shelfId');

      final entries = response.body.split('<entry>');
      for (final entry in entries) {
        if (!entry.contains('</entry>')) continue;

        final uuidMatch = RegExp(
          r'<id>urn:uuid:([a-fA-F0-9-]+)</id>',
        ).firstMatch(entry);
        final idMatch = RegExp(
          r'href="\/opds\/download\/(\d+)\/',
        ).firstMatch(entry);

        if (uuidMatch != null && idMatch != null) {
          map[uuidMatch.group(1)!] = int.parse(idMatch.group(1)!);
        }
      }
      logger.d('Resolved ${map.length} IDs from OPDS feed.');
    } catch (e) {
      logger.w('Failed to resolve IDs from OPDS feed: $e');
    }
    return map;
  }

  int _tryParseFallbackId(String idStr) {
    if (idStr.contains('-')) return 0;

    if (int.tryParse(idStr) != null) return int.parse(idStr);

    final bookMatch = RegExp(r'book:(\d+)').firstMatch(idStr);
    if (bookMatch != null) return int.parse(bookMatch.group(1)!);

    final opdsMatch = RegExp(r'\/download\/(\d+)\/').firstMatch(idStr);
    if (opdsMatch != null) return int.parse(opdsMatch.group(1)!);

    return 0;
  }

  List<BookViewModel> _applyLocalFilters(
    List<BookViewModel> books,
    SyncFilter filter,
  ) {
    int skippedByStatus = 0;
    int skippedByDownload = 0;
    int skippedByCriteria = 0;

    final filtered =
        books.where((book) {
          if (filter.unreadOnly && book.readStatus) {
            skippedByStatus++;
            return false;
          }

          if (filter.authors.isNotEmpty) {
            bool match = false;
            for (final auth in filter.authors) {
              if (book.authors.toLowerCase().contains(auth.toLowerCase())) {
                match = true;
                break;
              }
            }
            if (!match) {
              skippedByCriteria++;
              return false;
            }
          }

          if (filter.series.isNotEmpty) {
            if (!filter.series.contains(book.series)) {
              skippedByCriteria++;
              return false;
            }
          }

          if (filter.tags.isNotEmpty) {
            final hasTag = book.tags.any((t) => filter.tags.contains(t));
            if (!hasTag) {
              skippedByCriteria++;
              return false;
            }
          }

          // formats stay unknown on servers that do not report them, those
          // books are format-checked again before the download
          if (filter.selectedFormats.isNotEmpty && book.formats.isNotEmpty) {
            if (_pickFormat(book.formats, filter.selectedFormats) == null) {
              skippedByCriteria++;
              return false;
            }
          }

          if (filter.publishers.isNotEmpty) {
            final hasPub = filter.publishers.any(
              (fp) => book.publishers.toLowerCase().contains(fp.toLowerCase()),
            );
            if (!hasPub) {
              skippedByCriteria++;
              return false;
            }
          }

          if (filter.languages.isNotEmpty) {
            final hasLang = filter.languages.any(
              (l) => book.languages.toLowerCase().contains(l.toLowerCase()),
            );
            if (!hasLang) {
              skippedByCriteria++;
              return false;
            }
          }

          final isDownloaded = downloadManager.isBookDownloaded(book.uuid);
          if (isDownloaded) {
            skippedByDownload++;
            return false;
          }

          return true;
        }).toList();

    logger.i(
      'Filter Result: ${books.length} -> ${filtered.length} (Skipped: Read=$skippedByStatus, Criteria=$skippedByCriteria, Downloaded=$skippedByDownload)',
    );

    return filtered;
  }

  /// First selected format the book actually offers, `null` when it offers none.
  static String? _pickFormat(
    List<String> bookFormats,
    List<String> wantedFormats,
  ) {
    final available = bookFormats.map((f) => f.toLowerCase().trim()).toList();

    for (final wanted in wantedFormats) {
      final format = wanted.toLowerCase().trim();
      if (available.contains(format)) return wanted;
    }

    // servers that report formats as e.g. "EPUB (1.2 MB)"
    for (final wanted in wantedFormats) {
      final format = wanted.toLowerCase().trim();
      if (available.any((f) => f.contains(format))) return wanted;
    }

    return null;
  }

  Future<List<BookViewModel>> _fetchAllBooks() async {
    final List<BookViewModel> allBooks = [];
    int offset = 0;
    const limit = 50;
    bool hasMore = true;
    int safetyCounter = 0;

    while (hasMore) {
      if (safetyCounter > 500) {
        logger.w('Emergency Break: Fetch loop exceeded 500 iterations.');
        break;
      }
      safetyCounter++;

      logger.d('Fetching books offset $offset, limit $limit...');

      try {
        final chunk = await bookViewRepository.fetchBooks(
          offset: offset,
          limit: limit,
          sortBy: 'timestamp',
          sortOrder: 'desc',
          complete: true,
        );

        if (chunk.isEmpty) {
          logger.d('Chunk is empty, stop fetching.');
          hasMore = false;
        } else {
          allBooks.addAll(chunk);
          offset += chunk.length;

          logger.d(
            'Fetched ${chunk.length} books. Total so far: ${allBooks.length}',
          );

          if (chunk.length < limit) {
            hasMore = false;
            logger.d('Received less than limit, end of library reached.');
          }
        }
      } catch (e) {
        logger.e('Error fetching book chunk at offset $offset: $e');

        throw Exception('Sync failed during library scan: $e');
      }
    }
    return allBooks;
  }

  Future<void> _onPauseSync(PauseSync event, Emitter<SyncState> emit) async {
    emit(state.copyWith(status: SyncStatus.paused));
  }

  Future<void> _onResumeSync(ResumeSync event, Emitter<SyncState> emit) async {
    if (state.status == SyncStatus.paused) {
      emit(state.copyWith(status: SyncStatus.syncing));
      add(ProcessNextSyncItem());
    }
  }

  Future<void> _onCancelSync(CancelSync event, Emitter<SyncState> emit) async {
    _run++;
    emit(state.copyWith(status: SyncStatus.canceled, queue: []));
    await _endBatch();
  }

  void _beginRun() {
    _run++;
    _target = null;
    _detailBatches.clear();
    downloadManager.beginBatch();
    offlineRepository.beginBatch();
  }

  Future<void> _endBatch() async {
    await downloadManager.endBatch();
    await offlineRepository.endBatch();
  }

  @override
  Future<void> close() async {
    await _endBatch();
    return super.close();
  }

  Future<void> _onProcessNextSyncItem(
    ProcessNextSyncItem event,
    Emitter<SyncState> emit,
  ) async {
    if (state.status != SyncStatus.syncing ||
        _activeDownloads >= _parallelDownloads) {
      return;
    }

    final index = state.queue.indexWhere((item) => item.status == 'pending');
    if (index == -1) {
      if (_activeDownloads > 0) return;
      emit(
        state.copyWith(status: SyncStatus.completed, currentBookTitle: null),
      );
      await _endBatch();
      return;
    }

    final run = _run;
    final book = state.queue[index].book;

    void setStatus(String status) {
      if (run != _run || emit.isDone) return;
      final queue = List.of(state.queue);
      queue[index] = queue[index].copyWith(status: status);
      emit(
        state.copyWith(
          queue: queue,
          currentBookTitle: status == 'downloading' ? book.title : null,
          syncedCount: state.syncedCount + (status == 'done' ? 1 : 0),
          currentProgress: status == 'done' ? 1.0 : 0.0,
        ),
      );
    }

    _activeDownloads++;
    setStatus('downloading');
    add(ProcessNextSyncItem());

    try {
      await _syncBook(book, index);
      setStatus('done');
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('Skipped:')) {
        logger.d(msg);
      } else {
        logger.e('Sync error for ${book.title}: $e');
      }
      setStatus('error');
    } finally {
      _activeDownloads--;
      if (!isClosed) add(ProcessNextSyncItem());
    }
  }

  Future<_SyncTarget> _openTarget() async {
    final settings = await settingsRepository.getSettings();
    // iOS has no SAF folder; books go to the app sandbox instead.
    DocumentFile? directory;
    if (Platform.isAndroid) {
      try {
        if (settings.defaultDownloadPath.isNotEmpty) {
          directory = await DocumentFile.fromUri(settings.defaultDownloadPath);
        }
      } catch (e) {
        logger.e('Error accessing download directory: $e');
      }
      if (directory == null) throw Exception('Invalid download directory');
    }
    return (
      settings: settings,
      directory: directory,
      folderIndex: SafFolderIndex(),
    );
  }

  Future<BookDetailsModel> _loadDetails(BookViewModel book, int index) async {
    final batch = index ~/ _detailsBatchSize;
    _detailBatches.removeWhere((key, _) => key < batch - 1);
    final details =
        await (_detailBatches[batch] ??= _loadDetailsBatch(
          state.queue
              .skip(batch * _detailsBatchSize)
              .take(_detailsBatchSize)
              .map((item) => item.book)
              .toList(),
        ));
    return details[book.id] ??
        await bookDetailsRepository.getBookDetails(
          book,
          book.uuid,
          withCustomColumns: false,
        );
  }

  Future<Map<int, BookDetailsModel>> _loadDetailsBatch(
    List<BookViewModel> books,
  ) async {
    try {
      return await bookDetailsRepository.getBookDetailsBatch(books);
    } catch (e) {
      logger.w('Could not load the details of ${books.length} books: $e');
      return const {};
    }
  }

  Future<void> _syncBook(BookViewModel book, int index) async {
    final wantedFormats = state.filter.selectedFormats;
    final target = await (_target ??= _openTarget());
    var bookDetails = await _loadDetails(book, index);
    if (bookDetails.id == 0 && book.id != 0) {
      logger.i(
        'API returned ID 0, restoring ID ${book.id} parsed from OPDS link.',
      );
      bookDetails = bookDetails.copyWith(id: book.id);
    }

    if (bookDetails.id == 0) {
      throw Exception(
        "Fatal: Server returned ID 0 for book '${book.title}' (UUID: ${book.uuid}). Cannot construct download URL.",
      );
    }

    String? formatToDownload;

    if (wantedFormats.isNotEmpty) {
      formatToDownload = _pickFormat(bookDetails.formats, wantedFormats);

      if (formatToDownload == null) {
        logger.i(
          'Skipping "${bookDetails.title}" - Formats ${bookDetails.formats} do not match $wantedFormats',
        );

        throw Exception('Skipped: No matching format found.');
      }
    } else {
      if (bookDetails.formats.contains('EPUB')) {
        formatToDownload = 'epub';
      } else if (bookDetails.formats.isNotEmpty) {
        formatToDownload = bookDetails.formats.first;
      } else {
        throw Exception('Skipped: No formats available.');
      }
    }

    // Never throws, it only logs.
    final coverRequest = bookDetailsRepository.fetchCoverBytes(
      bookDetails.id,
      bookDetails.coverUrl,
    );

    final directory = target.directory;
    final path =
        directory == null
            ? await bookDetailsRepository.downloadBookToDevice(
              bookDetails,
              format: formatToDownload.toLowerCase(),
            )
            : await bookDetailsRepository.downloadBook(
              bookDetails,
              directory,
              target.settings.downloadSchema,
              pathTemplate: target.settings.downloadPathTemplate,
              format: formatToDownload,
              folderIndex: target.folderIndex,
            );

    await downloadManager.registerDownload(book.uuid, path);

    try {
      await offlineRepository.saveBook(
        OfflineBookModel(
          uuid: book.uuid,
          id: bookDetails.id,
          title: bookDetails.title,
          authors: bookDetails.authors,
          series: bookDetails.series,
          seriesIndex: bookDetails.seriesIndex.toInt(),
          filePath: path,
          format: formatToDownload,
          savedAt: DateTime.now().millisecondsSinceEpoch,
        ),
        coverBytes: await coverRequest,
      );
    } catch (e) {
      logger.w('Could not cache offline metadata (sync): $e');
    }
  }
}

typedef _SyncTarget =
    ({
      SettingsModel settings,
      DocumentFile? directory,
      SafFolderIndex folderIndex,
    });
