import 'dart:convert';
import 'dart:io';

import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/features/book_view/data/datasources/book_view_remote_datasource.dart';
import 'package:calibre_web_companion/features/book_view/data/repositories/book_view_repository.dart';
import 'package:calibre_web_companion/features/offline/data/models/offline_book_model.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:calibre_web_companion/features/sync/data/services/deleted_books_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _listed = '00000000-0000-4000-8000-000000000001';
const _kept = '00000000-0000-4000-8000-000000000002';
const _gone = '00000000-0000-4000-8000-000000000003';
const _broken = '00000000-0000-4000-8000-000000000004';
const _hidden = '00000000-0000-4000-8000-000000000005';

const _ids = {_listed: 1, _kept: 2, _gone: 3, _broken: 4};

enum _Kind { classic, calibre, v5 }

void main() {
  final logger = Logger(level: Level.off);
  late Directory dir;
  late HttpServer server;
  late DownloadManager downloads;
  late OfflineLibraryRepository offline;
  late DeletedBooksService service;
  // A proxy or lost session that answers everything the same empty way.
  late bool answersNothing;

  Future<void> handle(HttpRequest request, _Kind kind) async {
    final path = request.uri.path;
    final response = request.response;
    void json(Object data, [int status = 200]) {
      response.statusCode = status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(data));
    }

    const present = [_listed, _kept];
    final uuid =
        kind == _Kind.calibre
            ? request.uri.queryParameters['ids']
            : path.split('/').last;

    if (path == '/ajax/listbooks' && kind == _Kind.classic) {
      json({
        'total': 2,
        'rows': [
          {'id': 1, 'uuid': _listed, 'title': 'Listed', 'authors': 'A'},
        ],
      });
    } else if (path.startsWith('/ajax/book/') && kind == _Kind.classic) {
      if (uuid == _broken) {
        response.statusCode = 500;
      } else if (present.contains(uuid) && !answersNothing) {
        json({'title': 'T'});
      }
    } else if (path == '/ajax/search' && kind == _Kind.calibre) {
      json({
        'book_ids': [1],
      });
    } else if (path == '/ajax/books' && kind == _Kind.calibre) {
      if (uuid == '1' || present.contains(uuid)) {
        json({
          '1': {'title': 'T', 'uuid': _listed},
        });
      } else if (uuid == _hidden) {
        json({'5': null});
      } else if (uuid == _broken) {
        response.statusCode = 500;
      } else {
        json({});
      }
    } else if (path == '/api/v1/health' && kind == _Kind.v5) {
      json({'status': 'ok', 'api': 'v1'});
    } else if (path == '/api/v1/books' && kind == _Kind.v5) {
      json({
        'total': 2,
        'items': [
          {'id': 1, 'title': 'Listed'},
        ],
      });
    } else if (path == '/api/v1/books/4' && kind == _Kind.v5) {
      response.statusCode = 404;
      response.write('proxy error');
    } else if (path.startsWith('/api/v1/books/') && kind == _Kind.v5) {
      final id = int.parse(uuid!);
      if (id < 3) {
        json({'id': id, 'title': 'T'});
      } else {
        json({
          'error': {'code': 'not_found', 'message': 'Not found'},
        }, 404);
      }
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }

  Future<void> start(
    _Kind kind, {
    Map<String, String> otherOrigins = const {},
    List<String> books = const [_kept, _gone, _broken],
  }) async {
    HttpOverrides.global = null;
    answersNothing = false;
    dir = Directory.systemTemp.createTempSync('deleted_books');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => handle(request, kind));
    addTearDown(() async {
      await server.close(force: true);
      dir.deleteSync(recursive: true);
    });

    String file(String uuid) =>
        (File('${dir.path}/$uuid.epub')..writeAsStringSync('x')).path;
    SharedPreferences.setMockInitialValues({
      'base_url': 'http://127.0.0.1:${server.port}',
      'server_type': kind == _Kind.calibre ? 'calibre' : 'calibreWeb',
      'downloaded_books_map': jsonEncode({
        for (final uuid in books) uuid: {'epub': file(uuid)},
      }),
      'downloaded_books_origins': jsonEncode(otherOrigins),
    });
    final prefs = await SharedPreferences.getInstance();
    final api = ApiService();
    await api.initialize();
    await api.probeBookList();

    downloads = DownloadManager(prefs: prefs, logger: logger);
    await downloads.initialize();
    offline = OfflineLibraryRepository(prefs: prefs, logger: logger);
    for (final uuid in books) {
      await offline.saveBook(
        OfflineBookModel(
          uuid: uuid,
          id: _ids[uuid] ?? 0,
          title: 'Title $uuid',
          authors: 'A',
          series: '',
          seriesIndex: 0,
          filePath: file(uuid),
          format: 'epub',
          savedAt: 0,
        ),
      );
    }
    service = DeletedBooksService(
      apiService: api,
      bookViewRepository: BookViewRepository(
        datasource: BookViewRemoteDatasource(
          preferences: prefs,
          apiService: api,
          logger: logger,
        ),
        logger: logger,
      ),
      downloadManager: downloads,
      offlineRepository: offline,
      logger: logger,
    );
  }

  for (final kind in _Kind.values) {
    test('${kind.name}: only a clear "not found" counts as deleted', () async {
      await start(kind);
      final result = await service.find();

      expect(result.books.map((b) => b.uuid), [_gone]);
      expect(result.uncheckedCount, 1);
      expect(result.books.single.originConfirmed, isFalse);
      expect(downloads.originOf(_kept), downloads.currentServer);
      expect(downloads.originOf(_gone), isNull);
    });
  }

  test('calibre: a book the user may not see is not deleted', () async {
    await start(_Kind.calibre, books: [_hidden]);
    final result = await service.find();
    expect(result.books, isEmpty);
    expect(result.uncheckedCount, 1);
  });

  test('a book downloaded from this server is confirmed', () async {
    await start(_Kind.classic);
    await downloads.confirmOrigin(_gone);
    final result = await service.find();
    expect(result.books.single.originConfirmed, isTrue);
  });

  test('skips downloads of another server', () async {
    await start(_Kind.classic, otherOrigins: {_gone: 'http://other|u|'});
    expect((await service.find()).books, isEmpty);
  });

  test('fails when the server does not even find a listed book', () async {
    await start(_Kind.classic);
    answersNothing = true;
    await expectLater(service.find(), throwsException);
  });
}
