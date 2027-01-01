import 'dart:math';

import 'package:calibre_web_companion/core/exceptions/api_v1_exception.dart';
import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/cwa_api_v1.dart';
import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/features/book_view/data/repositories/book_view_repository.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:logger/logger.dart';

class DeletedBook {
  final String uuid;
  final String title;
  final String authors;

  /// Whether the download is known to come from the current server.
  final bool originConfirmed;

  const DeletedBook({
    required this.uuid,
    required this.title,
    required this.authors,
    required this.originConfirmed,
  });
}

class DeletedBooksResult {
  final List<DeletedBook> books;
  final int uncheckedCount;

  const DeletedBooksResult({required this.books, required this.uncheckedCount});
}

/// Finds downloads whose book no longer exists on the server.
///
/// Asks for each book on its own. An error counts as "unknown", never as
/// "deleted", so a lost session or a bad connection cannot offer books for
/// deletion.
class DeletedBooksService {
  final ApiService apiService;
  final BookViewRepository bookViewRepository;
  final DownloadManager downloadManager;
  final OfflineLibraryRepository offlineRepository;
  final Logger logger;

  DeletedBooksService({
    required this.apiService,
    required this.bookViewRepository,
    required this.downloadManager,
    required this.offlineRepository,
    required this.logger,
  });

  static const _parallelRequests = 4;
  static final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  bool get isSupported => !bookViewRepository.getIsOpds();

  Future<DeletedBooksResult> find() async {
    final server = downloadManager.currentServer;
    final downloads = downloadManager.allDownloads;
    final candidates = [
      for (final uuid in downloads.keys)
        if ((downloadManager.originOf(uuid) ?? server) == server) uuid,
    ];
    if (candidates.isEmpty) {
      return const DeletedBooksResult(books: [], uncheckedCount: 0);
    }

    final usesApiV1 = await apiService.usesApiV1();
    await _ensureServerAnswers(usesApiV1);

    final deleted = <DeletedBook>[];
    var unchecked = 0;

    for (var i = 0; i < candidates.length; i += _parallelRequests) {
      final batch = candidates.sublist(
        i,
        min(i + _parallelRequests, candidates.length),
      );
      final answers = await Future.wait([
        for (final uuid in batch)
          _exists(uuid, offlineRepository.getBook(uuid)?.id ?? 0, usesApiV1),
      ]);

      for (final (index, uuid) in batch.indexed) {
        switch (answers[index]) {
          case true:
            await downloadManager.confirmOrigin(uuid);
          case false:
            final meta = offlineRepository.getBook(uuid);
            deleted.add(
              DeletedBook(
                uuid: uuid,
                title:
                    meta != null && meta.title.isNotEmpty
                        ? meta.title
                        : _nameFromPath(downloads[uuid]!),
                authors: meta?.authors ?? '',
                // CWA 5 looks books up by a number that is only unique within
                // one library, and it can switch libraries.
                originConfirmed:
                    !usesApiV1 && downloadManager.originOf(uuid) == server,
              ),
            );
          case null:
            unchecked++;
        }
      }
    }

    logger.i(
      'Checked ${candidates.length} downloads: ${deleted.length} deleted on '
      'the server, $unchecked unknown',
    );
    return DeletedBooksResult(books: deleted, uncheckedCount: unchecked);
  }

  // A book that is in the library right now has to be found the same way,
  // otherwise "not found" says nothing about the downloads.
  Future<void> _ensureServerAnswers(bool usesApiV1) async {
    final books = await bookViewRepository.fetchBooks(offset: 0, limit: 1);
    if (books.isEmpty ||
        await _exists(books.first.uuid, books.first.id, usesApiV1) != true) {
      throw Exception('The server did not confirm a book it lists');
    }
  }

  /// `null` when the server gave no clear answer.
  Future<bool?> _exists(String uuid, int id, bool usesApiV1) async {
    try {
      if (usesApiV1) {
        final bookId = CwaApiV1.idFromFallbackUuid(uuid) ?? id;
        return bookId > 0 ? await _existsApiV1(bookId) : null;
      }
      if (!_uuidPattern.hasMatch(uuid)) return null;
      return bookViewRepository.getCapabilities().multiLibrary
          ? await _existsCalibre(uuid)
          : await _existsClassic(uuid);
    } catch (e) {
      logger.w('Could not check whether $uuid still exists: $e');
      return null;
    }
  }

  Future<bool?> _existsApiV1(int id) async {
    try {
      final book = await CwaApiV1(
        api: apiService,
        logger: logger,
      ).fetchBook(id);
      return book['id'] == id ? true : null;
    } on ApiV1Exception catch (e) {
      // Without a code the 404 is not from the API, e.g. from a proxy.
      if (e.statusCode == 404 && e.code.isNotEmpty) return false;
      rethrow;
    }
  }

  // Calibre-Web answers an unknown uuid with 200 and an empty body.
  Future<bool?> _existsClassic(String uuid) async {
    final endpoint = '/ajax/book/$uuid';
    final response = await apiService.get(
      endpoint: endpoint,
      authMethod: AuthMethod.auto,
    );
    if (response.statusCode == 200 && response.body.trim().isEmpty) {
      return false;
    }
    final book = await apiService.getJson(
      endpoint: endpoint,
      authMethod: AuthMethod.auto,
    );
    return book['title'] != null ? true : null;
  }

  // calibre leaves unknown uuids out and answers null for books the user may
  // not see.
  Future<bool?> _existsCalibre(String uuid) async {
    final libraryId = bookViewRepository.getCurrentLibraryId() ?? '';
    final books = await apiService.getJson(
      endpoint: '/ajax/books${libraryId.isEmpty ? '' : '/$libraryId'}',
      authMethod: AuthMethod.auto,
      queryParams: {
        'ids': uuid,
        'id_is_uuid': 'true',
        'category_urls': 'false',
      },
    );
    if (books.isEmpty) return false;
    return books.values.any((book) => book is Map) ? true : null;
  }

  static String _nameFromPath(String path) {
    try {
      return Uri.decodeFull(path).split('/').last;
    } catch (_) {
      return path.split('/').last;
    }
  }
}
