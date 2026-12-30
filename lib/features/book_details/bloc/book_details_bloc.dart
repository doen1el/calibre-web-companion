import 'dart:io';
import 'dart:typed_data';

import 'package:calibre_web_companion/core/exceptions/cancellation_exception.dart';
import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/core/services/reader_cache_service.dart';
import 'package:calibre_web_companion/core/services/widget_service.dart';
import 'package:calibre_web_companion/core/utils/document_bytes.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_event.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_state.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/repositories/book_details_repository.dart';
import 'package:calibre_web_companion/features/book_details/data/repositories/reading_progress_repository.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/offline/data/models/offline_book_model.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:docman/docman.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:logger/logger.dart';

class BookDetailsBloc extends Bloc<BookDetailsEvent, BookDetailsState> {
  final BookDetailsRepository repository;
  final ReadingProgressRepository progressRepository;
  final DownloadManager downloadManager;
  final WidgetService widgetService;
  final Logger logger;

  BookDetailsBloc({
    required this.repository,
    required this.progressRepository,
    required this.downloadManager,
    required this.widgetService,
    required this.logger,
  }) : super(const BookDetailsState()) {
    on<LoadBookDetails>(_onLoadBookDetails);
    on<ReloadBookDetails>(_onReloadBookDetails);
    on<ToggleReadStatus>(_onToggleReadStatus);
    on<ToggleArchiveStatus>(_onToggleArchiveStatus);
    on<DeleteBook>(_onDeleteBook);
    on<DownloadBook>(_onDownloadBook);
    on<CancelDownload>(_onCancelDownload);
    on<DownloadRemoved>((event, emit) {
      emit(
        state.copyWith(
          isDownloaded: false,
          downloadState: DownloadState.initial,
          downloadProgress: 0,
        ),
      );
    });
    on<OpenBookInReader>(_onOpenBookInReader);
    on<OpenBookInBrowser>(_onOpenBookInBrowser);
    on<UpdateDownloadProgress>(_onUpdateDownloadProgress);
    on<UpdateBookMetadata>(_onUpdateBookMetadata);
    on<SendToEReaderViaBrowser>(_onSendToEReaderViaBrowser);
    on<SendToEReaderByEmail>(_onSendToEReaderByEmail);
    on<CancelSendToEReader>(_onCancelSendToEReader);
    on<ClearSnackBarStates>(_onClearSnackBarStates);
    on<OpenBookInInternalReader>(_openBookInInternalReader);
    on<UpdateSendToEReaderProgress>((event, emit) {
      emit(state.copyWith(sendToEReaderProgress: event.progress));
    });
    on<OpenSeries>(_onOpenSeries);
    on<OpenAuthor>(_onOpenAuthor);
    on<LoadReadingProgress>(_onLoadReadingProgress);
    on<SyncReadingProgress>(_onSyncReadingProgress);
  }

  bool _sendToEReaderCancelled = false;

  /// Books opened from a shelf carry id 0, books from a `/api/v1` list no
  /// uuid. Once the details resolved it, reflect it on the view model too.
  BookViewModel _withResolvedId(
    BookViewModel bookViewModel,
    BookDetailsModel bookDetails,
  ) {
    return bookViewModel.copyWith(
      id: bookViewModel.id > 0 ? null : bookDetails.id,
      uuid: bookViewModel.uuid.isNotEmpty ? null : bookDetails.uuid,
    );
  }

  Future<void> _onLoadBookDetails(
    LoadBookDetails event,
    Emitter<BookDetailsState> emit,
  ) async {
    try {
      logger.i('Loading book details: ${event.bookUuid}');
      emit(
        state.copyWith(
          status: BookDetailsStatus.loading,
          errorMessage: null,
          isBookRead: event.bookViewModel.readStatus,
          isBookArchived: event.bookViewModel.isArchived,
        ),
      );

      final bookDetails = await repository.getBookDetails(
        event.bookViewModel,
        event.bookUuid,
      );

      final uuid =
          event.bookUuid.isNotEmpty ? event.bookUuid : bookDetails.uuid;
      final isDownloaded = await downloadManager.checkFileExistence(uuid);

      // The page owns this bloc; leaving it before the server answered
      // closes it, and add() would throw.
      if (isClosed) return;
      add(LoadReadingProgress(uuid));

      logger.i(bookDetails.tags);

      emit(
        state.copyWith(
          status: BookDetailsStatus.loaded,
          bookViewModel: _withResolvedId(event.bookViewModel, bookDetails),
          bookDetails: bookDetails,
          isDownloaded: isDownloaded,
          isBookRead: bookDetails.readStatus,
          isBookArchived: bookDetails.isArchived,
        ),
      );
    } catch (e) {
      logger.e('Error loading book details: $e');
      emit(
        state.copyWith(
          status: BookDetailsStatus.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  void _onClearSnackBarStates(
    ClearSnackBarStates event,
    Emitter<BookDetailsState> emit,
  ) {
    emit(
      state.copyWith(
        readStatusState: ReadStatusState.initial,
        archiveStatusState: ArchiveStatusState.initial,
        deleteBookState: DeleteBookState.initial,
        openInReaderState: OpenInReaderState.initial,
        openInInternalReaderState: OpenInInternalReaderState.initial,
        metadataUpdateState: MetadataUpdateState.initial,
        sendToEReaderState: SendToEReaderState.initial,
        seriesNavigationStatus: SeriesNavigationStatus.initial,
        errorMessage: null,
        downloadErrorMessage: null,
      ),
    );
  }

  Future<void> _onReloadBookDetails(
    ReloadBookDetails event,
    Emitter<BookDetailsState> emit,
  ) async {
    try {
      logger.i('Reloading book details: ${event.bookUuid}');
      emit(
        state.copyWith(status: BookDetailsStatus.loading, errorMessage: null),
      );

      final bookDetails = await repository.getBookDetails(
        event.bookViewModel,
        event.bookUuid,
      );

      emit(
        state.copyWith(
          status: BookDetailsStatus.loaded,
          bookDetails: bookDetails,
          isBookRead: event.bookViewModel.readStatus,
          isBookArchived: event.bookViewModel.isArchived,
          bookViewModel: _withResolvedId(event.bookViewModel, bookDetails),
        ),
      );
    } catch (e) {
      logger.e('Error reloading book details: $e');
      emit(
        state.copyWith(
          status: BookDetailsStatus.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> _onToggleReadStatus(
    ToggleReadStatus event,
    Emitter<BookDetailsState> emit,
  ) async {
    try {
      logger.i('Toggling read status: ${event.bookId}');
      emit(state.copyWith(readStatusState: ReadStatusState.loading));

      final success = await repository.toggleReadStatus(event.bookId);

      if (success) {
        emit(
          state.copyWith(
            readStatusState: ReadStatusState.success,
            isBookRead: !state.isBookRead,
          ),
        );
      } else {
        emit(
          state.copyWith(
            readStatusState: ReadStatusState.error,
            errorMessage: 'Failed to toggle read status',
          ),
        );
      }
    } catch (e) {
      logger.e('Error toggling read status: $e');
      emit(
        state.copyWith(
          readStatusState: ReadStatusState.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> _onToggleArchiveStatus(
    ToggleArchiveStatus event,
    Emitter<BookDetailsState> emit,
  ) async {
    try {
      logger.i('Toggling archive status: ${event.bookId}');
      emit(state.copyWith(archiveStatusState: ArchiveStatusState.loading));

      final success = await repository.toggleArchiveStatus(event.bookId);

      if (success) {
        emit(
          state.copyWith(
            archiveStatusState: ArchiveStatusState.success,
            isBookArchived: !state.isBookArchived,
          ),
        );
      } else {
        emit(
          state.copyWith(
            archiveStatusState: ArchiveStatusState.error,
            errorMessage: 'Failed to toggle archive status',
          ),
        );
      }
    } catch (e) {
      logger.e('Error toggling archive status: $e');
      emit(
        state.copyWith(
          archiveStatusState: ArchiveStatusState.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> _onDeleteBook(
    DeleteBook event,
    Emitter<BookDetailsState> emit,
  ) async {
    try {
      logger.i('Deleting book: ${event.bookId}');
      emit(state.copyWith(deleteBookState: DeleteBookState.loading));

      final success = await repository.deleteBook(event.bookId);

      if (success) {
        emit(state.copyWith(deleteBookState: DeleteBookState.success));
      } else {
        emit(
          state.copyWith(
            deleteBookState: DeleteBookState.error,
            errorMessage: 'Failed to delete book',
          ),
        );
      }
    } catch (e) {
      logger.e('Error deleting book: $e');
      emit(
        state.copyWith(
          deleteBookState: DeleteBookState.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> _onDownloadBook(
    DownloadBook event,
    Emitter<BookDetailsState> emit,
  ) async {
    logger.i(
      'Starting download for book ${event.bookId}, format: ${event.format}',
    );

    emit(
      state.copyWith(
        downloadState: DownloadState.downloading,
        downloadProgress: 0,
        downloadErrorMessage: null,
      ),
    );

    try {
      if (state.bookDetails == null) {
        throw Exception('Book details not available');
      }

      final schema = event.schema;

      final String filePath;
      if (event.directory == null) {
        filePath = await repository.downloadBookToDevice(
          state.bookDetails!,
          format: event.format,
          progressCallback: (progress) {
            emit(state.copyWith(downloadProgress: progress));
          },
        );
      } else {
        filePath = await repository.downloadBook(
          state.bookDetails!,
          event.directory!,
          schema,
          pathTemplate: event.pathTemplate,
          format: event.format,
          progressCallback: (progress) {
            emit(state.copyWith(downloadProgress: progress));
          },
        );
      }

      final uuid = state.bookViewModel?.uuid ?? state.bookDetails!.uuid;
      await downloadManager.registerDownload(uuid, filePath);
      await _cacheOfflineSnapshot(
        uuid,
        state.bookDetails!,
        filePath,
        event.format,
      );

      logger.i('Download completed successfully: $filePath');
      emit(
        state.copyWith(
          downloadFilePath: filePath,
          downloadState: DownloadState.success,
          isDownloaded: true,
        ),
      );
    } catch (e) {
      logger.e('Error in download process: $e');
      if (e is CancellationException) {
        emit(
          state.copyWith(
            downloadState: DownloadState.canceled,
            downloadErrorMessage: e.message,
          ),
        );
      } else {
        emit(
          state.copyWith(
            downloadState: DownloadState.failed,
            downloadErrorMessage: e.toString(),
          ),
        );
      }
    }
  }

  void _onCancelDownload(CancelDownload event, Emitter<BookDetailsState> emit) {
    emit(state.copyWith(downloadState: DownloadState.canceled));
  }

  void _onUpdateDownloadProgress(
    UpdateDownloadProgress event,
    Emitter<BookDetailsState> emit,
  ) {
    emit(state.copyWith(downloadProgress: event.progress));
  }

  Future<void> _cacheOfflineSnapshot(
    String uuid,
    BookDetailsModel details,
    String filePath,
    String format,
  ) async {
    try {
      final offlineRepository = GetIt.instance<OfflineLibraryRepository>();
      final existing = offlineRepository.getBook(uuid);

      final cachedCover = existing?.coverPath;
      final hasCover =
          cachedCover != null &&
          cachedCover.isNotEmpty &&
          File(cachedCover).existsSync();

      final isUpToDate =
          existing != null &&
          existing.filePath == filePath &&
          existing.format == format &&
          existing.title == details.title;

      if (isUpToDate && hasCover) return;

      Uint8List? coverBytes;
      if (!hasCover) {
        coverBytes = await repository
            .fetchCoverBytes(details.id, details.coverUrl)
            .timeout(const Duration(seconds: 10), onTimeout: () => null);
      }

      await offlineRepository.saveBook(
        OfflineBookModel(
          uuid: uuid,
          id: details.id,
          title: details.title,
          authors: details.authors,
          series: details.series,
          seriesIndex: details.seriesIndex.toInt(),
          filePath: filePath,
          format: format,
          coverPath: hasCover ? cachedCover : null,
          savedAt: DateTime.now().millisecondsSinceEpoch,
        ),
        coverBytes: coverBytes,
      );
    } catch (e) {
      logger.w('Could not cache offline metadata: $e');
    }
  }

  Future<void> _onOpenBookInReader(
    OpenBookInReader event,
    Emitter<BookDetailsState> emit,
  ) async {
    if (state.bookDetails == null) {
      emit(
        state.copyWith(
          openInReaderState: OpenInReaderState.error,
          errorMessage: 'Book details not available',
        ),
      );
      return;
    }

    try {
      logger.i('Opening book in reader: ${state.bookDetails!.title}');
      emit(
        state.copyWith(
          openInReaderState: OpenInReaderState.loading,
          downloadProgress: 0,
        ),
      );

      final details = state.bookDetails!;
      final uuid = state.bookViewModel?.uuid ?? details.uuid;
      final format = event.format.toLowerCase();

      final downloadedPath =
          await downloadManager.checkFileExistence(uuid)
              ? downloadManager.getBookPath(uuid, format: format)
              : null;
      if (downloadedPath != null &&
          await repository.openLocalFileExternally(
            downloadedPath,
            format: format,
          )) {
        logger.i('Opened the already downloaded $format file');
        emit(
          state.copyWith(
            openInReaderState: OpenInReaderState.success,
            downloadProgress: 100,
          ),
        );
        await _recordCurrentBookForWidget(format: format);
        return;
      }

      String? localFilePath;

      final success = await repository.openInReader(
        details,
        event.selectedDirectory,
        event.schema,
        pathTemplate: event.pathTemplate,
        format: format,
        progressCallback: (progress) {
          logger.d('Reader download progress: $progress%');
          emit(state.copyWith(downloadProgress: progress));
        },
        onFileDownloaded: (path) async {
          localFilePath = path;
          await downloadManager.registerDownload(uuid, path);
          emit(state.copyWith(downloadFilePath: path, isDownloaded: true));
        },
      );

      if (success) {
        emit(
          state.copyWith(
            openInReaderState: OpenInReaderState.success,
            downloadProgress: 100,
          ),
        );
        await _recordCurrentBookForWidget(format: format);

        final cachePath = localFilePath;
        if (cachePath != null) {
          await _cacheOfflineSnapshot(uuid, details, cachePath, format);
        }
      } else {
        emit(
          state.copyWith(
            openInReaderState: OpenInReaderState.error,
            errorMessage: 'Failed to open book in reader',
          ),
        );
      }
    } catch (e) {
      logger.e('Error opening book in reader: $e');
      emit(
        state.copyWith(
          openInReaderState: OpenInReaderState.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> _openBookInInternalReader(
    OpenBookInInternalReader event,
    Emitter<BookDetailsState> emit,
  ) async {
    if (state.bookDetails == null) {
      emit(
        state.copyWith(
          openInInternalReaderState: OpenInInternalReaderState.error,
          errorMessage: 'Book details not available',
        ),
      );
      return;
    }

    try {
      logger.i('Opening book in internal reader: ${state.bookDetails!.title}');
      emit(
        state.copyWith(
          openInInternalReaderState: OpenInInternalReaderState.loading,
        ),
      );

      final uuid = state.bookViewModel?.uuid ?? state.bookDetails!.uuid;

      Uint8List? bytes;
      String? cachedPath;
      final readerCache = GetIt.instance<ReaderCacheService>();

      final path =
          await downloadManager.checkFileExistence(uuid)
              ? downloadManager.getBookPath(uuid, format: event.format)
              : null;
      if (path != null) {
        logger.i('Trying downloaded copy for reader from: $path');
        bytes = await repository.readLocalBookBytes(path, format: event.format);
      }

      if (bytes == null) {
        final cached = await readerCache.find(uuid, event.format);
        if (cached != null) {
          logger.i('Opening reader-cached copy from: ${cached.path}');
          bytes = await repository.readLocalBookBytes(
            cached.path,
            format: event.format,
          );
        }
      }

      if (bytes == null) {
        logger.i('Streaming book bytes into reader (no local copy).');
        bytes = await repository.streamBookBytes(
          event.book,
          format: event.format,
          progressCallback: (progress) {
            logger.d('Reader stream progress: $progress%');
            emit(state.copyWith(downloadProgress: progress));
          },
        );
        cachedPath = await readerCache.store(uuid, event.format, bytes);
      }

      emit(
        state.copyWith(
          openInInternalReaderState: OpenInInternalReaderState.success,
          readerBytes: bytes,
        ),
      );
      await _recordCurrentBookForWidget(format: event.format);

      // Lets the offline library show the cached copy with title and cover.
      if (cachedPath != null) {
        await _cacheOfflineSnapshot(
          uuid,
          state.bookDetails!,
          cachedPath,
          event.format,
        );
      }
    } catch (e) {
      logger.e('Error opening book in internal reader: $e');
      emit(
        state.copyWith(
          openInInternalReaderState: OpenInInternalReaderState.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> _onOpenBookInBrowser(
    OpenBookInBrowser event,
    Emitter<BookDetailsState> emit,
  ) async {
    if (state.bookDetails == null) {
      return;
    }

    try {
      logger.i('Opening book in browser: ${state.bookDetails!.title}');
      await repository.openInBrowser(state.bookDetails!);
      await _recordCurrentBookForWidget();
    } catch (e) {
      logger.e('Error opening book in browser: $e');
    }
  }

  Future<void> _onUpdateBookMetadata(
    UpdateBookMetadata event,
    Emitter<BookDetailsState> emit,
  ) async {
    emit(state.copyWith(metadataUpdateState: MetadataUpdateState.loading));

    try {
      final result = await repository.updateBookMetadata(
        event.bookId,
        title: event.title,
        authors: event.authors,
        comments: event.comments,
        tags: event.tags,
        series: event.series,
        seriesIndex: event.seriesIndex,
        pubdate: event.pubdate,
        publisher: event.publisher,
        languages: event.languages,
        rating: event.rating,
        coverImageBytes: event.coverImageBytes,
        coverFileName: event.coverFileName,
        coverUrl: event.coverUrl,
      );

      if (!result) {
        emit(
          state.copyWith(
            metadataUpdateState: MetadataUpdateState.error,
            errorMessage: 'Update failed',
          ),
        );
        return;
      }

      final currentVm = state.bookViewModel;
      final currentDetails = state.bookDetails;

      BookViewModel? patchedVm;
      if (currentVm != null) {
        final parsedSeriesIndex =
            double.tryParse(event.seriesIndex) ?? currentVm.seriesIndex;

        patchedVm = currentVm.copyWith(
          title: event.title,
          authors: event.authors,
          series: event.series,
          seriesIndex: parsedSeriesIndex,
          pubdate: event.pubdate,
          publishers: event.publisher,
          languages: event.languages,
        );

        logger.i(
          'Patched ViewModel created. New Publisher: ${patchedVm.publishers}',
        );

        emit(state.copyWith(bookViewModel: patchedVm));
      }

      emit(state.copyWith(metadataUpdateState: MetadataUpdateState.success));

      if (currentDetails != null) {
        final vmForReload = patchedVm ?? currentVm;

        if (vmForReload != null) {
          add(ReloadBookDetails(vmForReload, currentDetails.uuid));
        } else {
          logger.w('Cannot reload book details: bookViewModel is null');
        }
      }
    } catch (e) {
      emit(
        state.copyWith(
          metadataUpdateState: MetadataUpdateState.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> _onSendToEReaderViaBrowser(
    SendToEReaderViaBrowser event,
    Emitter<BookDetailsState> emit,
  ) async {
    emit(
      state.copyWith(
        sendToEReaderState: SendToEReaderState.loading,
        sendToEReaderProgress: 0,
      ),
    );

    _sendToEReaderCancelled = false;

    try {
      emit(state.copyWith(sendToEReaderState: SendToEReaderState.downloading));

      final bookBytes = BytesBuilder(copy: false);

      // SAF-only path; a restored Android setting must not break iOS.
      if (event.downloadToDeviceFirst && Platform.isAndroid) {
        if (state.bookDetails == null) {
          throw Exception('Book details not available for device download');
        }
        if (event.selectedDirectory == null || event.schema == null) {
          throw Exception('Download directory is missing');
        }

        final localFileUri = await repository.downloadBook(
          state.bookDetails!,
          event.selectedDirectory!,
          event.schema!,
          pathTemplate: event.pathTemplate,
          format: 'epub',
          progressCallback: (progress) {
            if (!_sendToEReaderCancelled) {
              emit(state.copyWith(sendToEReaderProgress: progress));
            }
          },
        );

        if (_sendToEReaderCancelled) {
          emit(
            state.copyWith(sendToEReaderState: SendToEReaderState.cancelled),
          );
          return;
        }

        final downloadedFile = await DocumentFile.fromUri(localFileUri);
        if (downloadedFile == null || !downloadedFile.isFile) {
          throw Exception('Downloaded file could not be read from device');
        }

        final bytes = await readDocumentBytes(downloadedFile);
        if (bytes.isEmpty) {
          throw Exception('Downloaded file is empty');
        }
        bookBytes.add(bytes);
      } else {
        final response = await repository.getDownloadStream(
          event.bookId,
          'epub',
          downloadUrl: state.bookDetails?.downloadLinks['epub'],
        );

        final contentLength = response.contentLength ?? -1;
        int receivedBytes = 0;

        await for (final chunk in response.stream) {
          if (_sendToEReaderCancelled) {
            emit(
              state.copyWith(sendToEReaderState: SendToEReaderState.cancelled),
            );
            return;
          }

          receivedBytes += chunk.length;
          bookBytes.add(chunk);

          if (contentLength > 0) {
            final progress = (receivedBytes / contentLength * 100).round();
            logger.d('Download progress: $progress%');
            emit(state.copyWith(sendToEReaderProgress: progress));
          }
        }
      }

      if (_sendToEReaderCancelled) {
        emit(state.copyWith(sendToEReaderState: SendToEReaderState.cancelled));
        return;
      }

      if (bookBytes.isEmpty) {
        throw Exception('Failed to download book');
      }

      emit(
        state.copyWith(
          sendToEReaderState: SendToEReaderState.uploading,
          sendToEReaderProgress: 0,
        ),
      );

      logger.i(
        'Uploading book to Send2Ereader: ${event.title}, URL: ${event.send2ereaderUrl}',
      );

      final success = await repository.uploadToSend2Ereader(
        event.send2ereaderUrl,
        event.code,
        '${event.title}.epub',
        bookBytes.takeBytes(),
        isKindle: event.isKindle,
        onProgressUpdate: (progress) {
          if (!_sendToEReaderCancelled) {
            logger.d('Upload progress: $progress%');
            add(UpdateSendToEReaderProgress(progress));
          }
        },
      );

      if (_sendToEReaderCancelled) {
        emit(state.copyWith(sendToEReaderState: SendToEReaderState.cancelled));
        return;
      }

      emit(
        state.copyWith(
          sendToEReaderState:
              success ? SendToEReaderState.success : SendToEReaderState.error,
        ),
      );
    } catch (e) {
      if (_sendToEReaderCancelled) {
        emit(state.copyWith(sendToEReaderState: SendToEReaderState.cancelled));
      } else {
        emit(
          state.copyWith(
            sendToEReaderState: SendToEReaderState.error,
            errorMessage: e.toString(),
          ),
        );
      }
    }
  }

  Future<void> _onSendToEReaderByEmail(
    SendToEReaderByEmail event,
    Emitter<BookDetailsState> emit,
  ) async {
    emit(
      state.copyWith(
        sendToEReaderState: SendToEReaderState.loading,
        sendToEReaderProgress: 0,
      ),
    );

    try {
      emit(state.copyWith(sendToEReaderState: SendToEReaderState.uploading));

      final success = await repository.sendBookViaEmail(
        event.bookId,
        event.format,
        event.conversion,
        recipients: event.recipients,
      );

      emit(
        state.copyWith(
          sendToEReaderState:
              success ? SendToEReaderState.success : SendToEReaderState.error,
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          sendToEReaderState: SendToEReaderState.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  void _onCancelSendToEReader(
    CancelSendToEReader event,
    Emitter<BookDetailsState> emit,
  ) {
    _sendToEReaderCancelled = true;
  }

  Future<void> _onOpenSeries(
    OpenSeries event,
    Emitter<BookDetailsState> emit,
  ) async {
    emit(
      state.copyWith(seriesNavigationStatus: SeriesNavigationStatus.loading),
    );

    final path = await repository.getSeriesPath(event.seriesName);

    if (path != null) {
      emit(
        state.copyWith(
          seriesNavigationStatus: SeriesNavigationStatus.success,
          seriesNavigationPath: path,
        ),
      );
      emit(
        state.copyWith(
          seriesNavigationStatus: SeriesNavigationStatus.initial,
          seriesNavigationPath: null,
        ),
      );
    } else {
      emit(
        state.copyWith(
          seriesNavigationStatus: SeriesNavigationStatus.error,
          errorMessage: 'Series not found',
        ),
      );
      emit(
        state.copyWith(seriesNavigationStatus: SeriesNavigationStatus.initial),
      );
    }
  }

  Future<void> _onOpenAuthor(
    OpenAuthor event,
    Emitter<BookDetailsState> emit,
  ) async {
    emit(
      state.copyWith(authorNavigationStatus: AuthorNavigationStatus.loading),
    );

    final path = await repository.getAuthorPath(event.authorName);

    if (path != null) {
      emit(
        state.copyWith(
          authorNavigationStatus: AuthorNavigationStatus.success,
          authorNavigationPath: path,
          authorNavigationName: event.authorName,
        ),
      );
      emit(
        state.copyWith(
          authorNavigationStatus: AuthorNavigationStatus.initial,
          authorNavigationPath: null,
          authorNavigationName: null,
        ),
      );
    } else {
      emit(
        state.copyWith(
          authorNavigationStatus: AuthorNavigationStatus.error,
          errorMessage: 'Author not found',
        ),
      );
      emit(
        state.copyWith(authorNavigationStatus: AuthorNavigationStatus.initial),
      );
    }
  }

  Future<void> _onLoadReadingProgress(
    LoadReadingProgress event,
    Emitter<BookDetailsState> emit,
  ) async {
    final cfi = await progressRepository.getBestLocation(event.bookUuid);

    emit(state.copyWith(startCfi: cfi));
  }

  Future<void> _onSyncReadingProgress(
    SyncReadingProgress event,
    Emitter<BookDetailsState> emit,
  ) async {
    await progressRepository.saveProgress(event.bookUuid, event.locatorJson);
  }

  Future<void> _recordCurrentBookForWidget({String? format}) async {
    final details = state.bookDetails;
    final vm = state.bookViewModel;
    final uuid = vm?.uuid ?? details?.uuid ?? '';
    if (uuid.isEmpty) return;

    final formats = details?.formats ?? vm?.formats ?? const <String>[];
    final resolvedFormat =
        format ?? (formats.isNotEmpty ? formats.first.toLowerCase() : 'epub');

    final detailsCover = details?.coverUrl ?? '';
    final coverUrl =
        detailsCover.isNotEmpty ? detailsCover : (vm?.coverUrl ?? '');

    try {
      await widgetService.recordCurrentBook(
        uuid: uuid,
        id: vm?.id ?? details?.id ?? 0,
        title: details?.title ?? vm?.title ?? '',
        authors: details?.authors ?? vm?.authors ?? '',
        coverUrl: coverUrl,
        format: resolvedFormat,
      );
    } catch (e) {
      logger.w('Failed to record current book for widget: $e');
    }
  }
}
