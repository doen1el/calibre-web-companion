import 'dart:convert';
import 'dart:io';

import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/cwa_api_v1.dart';
import 'package:calibre_web_companion/features/book_view/data/datasources/book_view_remote_datasource.dart';
import 'package:calibre_web_companion/features/login/bloc/login_state.dart';
import 'package:calibre_web_companion/features/login/data/datasources/login_remote_datasource.dart';
import 'package:calibre_web_companion/features/login/data/models/login_credentials.dart';
import 'package:calibre_web_companion/features/shelf_details/data/datasources/shelf_details_remote_datasource.dart';
import 'package:calibre_web_companion/features/shelf_view.dart/data/datasources/shelf_view_remote_datasource.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum _Kind { classic, nextGen, v5 }

/// Calibre-Web Automated up to 4.x (`classic`), Calibre-Web-NextGen (classic
/// endpoints plus `/api/v1`) and Calibre-Web Automated 5.0 (`/api/v1` only).
class _FakeServer {
  _FakeServer(this.kind);

  _Kind kind;
  late final HttpServer server;
  final requests = <String>[];
  final bodies = <String, dynamic>{};
  final bookCount = 450;
  final archivedCount = 3;

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    final query = request.uri.queryParameters;
    final response = request.response;
    final body = await utf8.decoder.bind(request).join();
    requests.add('${request.method} $path');
    final signedIn = request.cookies.any(
      (c) => c.name == 'session' && c.value == 'user',
    );

    void json(Object data, [int status = 200]) {
      response.statusCode = status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(data));
    }

    void html(String text) {
      response.headers.contentType = ContentType.html;
      response.write('<!DOCTYPE html><html><body>$text</body></html>');
    }

    void error(int status, String code) => json({
      'error': {'code': code, 'message': code},
    }, status);

    final hasClassic = kind != _Kind.v5;
    final hasV1 = kind != _Kind.classic;

    if (path == '/ajax/listbooks' && hasClassic) {
      if (signedIn) {
        json({
          'total': 1,
          'rows': [
            {'id': 1, 'uuid': 'u1', 'title': 'Classic', 'authors': 'A'},
          ],
        });
      } else {
        html('login');
      }
    } else if (path == '/login' && hasClassic) {
      if (request.method == 'POST') {
        response.headers.set('set-cookie', 'session=user; Path=/');
        response.statusCode = 302;
        response.headers.set('location', '/');
      } else {
        html('<input type="hidden" name="csrf_token" value="t">');
      }
    } else if (path == '/api/v1/health' && hasV1) {
      json({'status': 'ok', 'api': 'v1'});
    } else if (path == '/api/v1/auth/csrf' && hasV1) {
      json({'csrf_token': 'token'});
    } else if (path == '/api/v1/auth/login' && kind == _Kind.v5) {
      final credentials = jsonDecode(body) as Map;
      if (request.headers.value('x-csrftoken') != 'token') {
        error(400, 'csrf');
      } else if (credentials['password'] == 'secret') {
        response.headers.set('set-cookie', 'session=user; Path=/');
        json({'id': 1});
      } else {
        error(401, 'invalid_credentials');
      }
    } else if (path == '/api/v1/books' && hasV1) {
      if (!signedIn) {
        error(401, 'unauthorized');
      } else {
        final page = int.parse(query['page'] ?? '1');
        final perPage = int.parse(query['per_page'] ?? '20');
        final first = (page - 1) * perPage;
        json({
          'total': bookCount,
          'items': [
            for (var i = first; i < first + perPage && i < bookCount; i++)
              {
                'id': i + 1,
                'title': 'Book ${i + 1}',
                'authors': ['A', 'B'],
                'cover_url': '/prefix/cover/${i + 1}/sm?c=9',
                'formats': ['EPUB'],
              },
          ],
        });
      }
    } else if (path == '/api/v1/lists/archived' && kind == _Kind.v5) {
      final page = int.parse(query['page']!);
      final perPage = int.parse(query['per_page']!);
      final first = (page - 1) * perPage;
      json({
        'total': archivedCount,
        'items': [
          for (var i = first; i < first + perPage && i < archivedCount; i++)
            {
              'id': 1001 + i,
              'title': 'Archived',
              'authors': ['A'],
              'archived': true,
            },
        ],
      });
    } else if (path == '/api/v1/shelves' && kind == _Kind.v5) {
      json({
        'items': [
          {'id': 5, 'name': 'Mine', 'is_public': false},
          {'id': 6, 'name': 'Ours', 'is_public': true},
        ],
      });
    } else if (path == '/api/v1/shelves/5' && kind == _Kind.v5) {
      json({
        'name': 'Mine',
        'is_public': false,
        'books': {
          'total': 51,
          'items': [
            {
              'id': 7,
              'title': 'Seven',
              'authors': ['A'],
            },
          ],
        },
      });
    } else if (path.startsWith('/opds/')) {
      response.statusCode = HttpStatus.unauthorized;
    } else if (path == '/api/v1/books/7' && kind == _Kind.v5) {
      if (request.method == 'PATCH') bodies['patch'] = jsonDecode(body);
      json(_detail);
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}

const _detail = {
  'id': 7,
  'title': 'Seven',
  'authors': [
    {'id': 1, 'name': 'Tolkien, J.R.R.'},
    {'id': 2, 'name': 'Jane Doe'},
  ],
  'series': {'id': 1, 'name': 'Saga'},
  'series_index': 2.0,
  'rating': 8,
  'pubdate': '2020-05-17',
  'description_html': '<p>About <b>it</b></p>',
  'tags': [
    {'id': 3, 'name': 'Fantasy'},
  ],
  'languages': [
    {'id': 'deu', 'name': 'German'},
  ],
  'publishers': [
    {'id': 4, 'name': 'Pub'},
  ],
  'custom_columns': [
    {
      'name': 'My Rating',
      'datatype': 'rating',
      'values': [
        {'value': 7},
      ],
    },
    {
      'name': 'Owned',
      'datatype': 'bool',
      'values': [
        {'value': false},
      ],
    },
    {'name': 'Empty', 'datatype': 'text', 'values': []},
  ],
  'formats': [
    {'format': 'EPUB', 'size_bytes': 5},
    {'format': 'PDF', 'size_bytes': 6},
  ],
};

void main() {
  final logger = Logger(level: Level.off);
  final api = ApiService();
  late SharedPreferences prefs;
  late _FakeServer server;

  Future<bool> login(String password) => LoginRemoteDataSource(
    apiService: api,
    logger: logger,
  ).login(
    LoginCredentials(baseUrl: server.url, username: 'u', password: password),
    ServerType.calibreWeb,
  );

  Future<void> start(_Kind kind) async {
    HttpOverrides.global = null;
    server = _FakeServer(kind);
    await server.start();
    addTearDown(() => server.server.close(force: true));
    SharedPreferences.setMockInitialValues({
      'base_url': server.url,
      'server_type': 'calibreWeb',
    });
    prefs = await SharedPreferences.getInstance();
    await api.initialize();
  }

  BookViewRemoteDatasource list() => BookViewRemoteDatasource(
    preferences: prefs,
    apiService: api,
    logger: logger,
  );

  group('server detection', () {
    for (final kind in [_Kind.classic, _Kind.nextGen]) {
      test('${kind.name} servers stay on the classic endpoints', () async {
        await start(kind);
        expect(await login('secret'), isTrue);

        final books = await list().fetchBooks(offset: 0, limit: 10);
        expect(books.single.title, 'Classic');
        expect(await api.usesApiV1(), isFalse);
        expect(server.requests, contains('POST /login'));
        expect(
          server.requests.where((r) => r.contains('/api/v1/books')),
          isEmpty,
        );
      });
    }

    test('a server without /ajax/listbooks is used through /api/v1', () async {
      await start(_Kind.v5);
      expect(await login('secret'), isTrue);
      expect(await api.usesApiV1(), isTrue);
      expect(server.requests, isNot(contains('POST /login')));
    });

    test('other server types never ask', () async {
      await start(_Kind.v5);
      await prefs.setString('server_type', 'opds');
      expect(await api.usesApiV1(), isFalse);
      expect(server.requests, isEmpty);
    });

    test('a server upgrade is noticed while the app is signed in', () async {
      await start(_Kind.classic);
      await login('secret');
      await list().fetchBooks(offset: 0, limit: 10);

      server.kind = _Kind.v5;
      final books = await list().fetchBooks(offset: 0, limit: 10);
      expect(books, hasLength(10));

      server.kind = _Kind.classic;
      final downgraded = await list().fetchBooks(offset: 0, limit: 10);
      expect(downgraded.single.title, 'Classic');
    });
  });

  test('a wrong password is reported as such', () async {
    await start(_Kind.v5);
    await expectLater(
      login('wrong'),
      throwsA(
        predicate((e) => e.toString().contains('Invalid username or password')),
      ),
    );
  });

  test('pages are joined to the requested window', () async {
    await start(_Kind.v5);
    await login('secret');

    Future<List<int>> ids(int offset, int limit) async =>
        (await list().fetchBooks(
          offset: offset,
          limit: limit,
        )).map((b) => b.id).toList();

    expect(await ids(0, 3), [1, 2, 3]);
    expect(await ids(5, 4), [6, 7, 8, 9]);
    expect(await ids(500, 50), isEmpty);
  });

  test('archived books follow at the end of the list', () async {
    await start(_Kind.v5);
    await login('secret');

    Future<List<int>> ids(int offset, int limit) async =>
        (await list().fetchBooks(
          offset: offset,
          limit: limit,
        )).map((b) => b.id).toList();

    expect(await ids(400, 50), hasLength(50));
    expect(server.requests, isNot(contains('GET /api/v1/lists/archived')));
    expect(await ids(448, 4), [449, 450, 1001, 1002]);
    expect(await ids(452, 4), [1003]);
    expect(await ids(0, 100000), hasLength(453));
  });

  test('without a password shelves are read by the session', () async {
    await start(_Kind.v5);
    await login('secret');

    final details = ShelfDetailsRemoteDataSource(
      apiService: api,
      logger: logger,
      preferences: prefs,
    );
    final shelves = ShelfViewRemoteDataSource(
      apiService: api,
      logger: logger,
      shelfDetailsRemoteDataSource: details,
      preferences: prefs,
    );
    await expectLater(shelves.loadShelves(), throwsException);

    await prefs.remove('password');
    await api.initialize();
    expect((await shelves.loadShelves()).shelves.map((s) => s.title), [
      'Mine',
      'Ours (Public)',
    ]);
    final shelf = await details.getShelfDetails('5');
    expect(CwaApiV1.idFromFallbackUuid(shelf.books.single.uuid), 7);
    expect(shelf.nextOffset, 50);
  });

  test('covers go by the session only without a password', () async {
    await start(_Kind.v5);
    await login('secret');
    final withPassword = await list().fetchBooks(offset: 0, limit: 1);
    expect(withPassword.single.coverUrl, isNull);

    await prefs.remove('password');
    await api.initialize();
    final withoutPassword = await list().fetchBooks(offset: 0, limit: 1);
    expect(withoutPassword.single.coverUrl, '/cover/1/md?c=9');
  });

  Future<Map<String, dynamic>?> save({
    String title = 'Seven',
    String authors = 'Tolkien, J.R.R., Jane Doe',
    String comments = 'About it',
    String languages = 'deu',
    double rating = 4,
  }) async {
    await CwaApiV1(api: api, logger: logger).updateBook(
      7,
      title: title,
      authors: authors,
      comments: comments,
      tags: 'Fantasy',
      series: 'Saga',
      seriesIndex: '2.0',
      pubdate: '2020-05-17',
      publisher: 'Pub',
      languages: languages,
      rating: rating,
    );
    return server.bodies['patch'] as Map<String, dynamic>?;
  }

  test('saving sends only what was changed', () async {
    await start(_Kind.v5);
    await login('secret');

    expect(await save(), isNull);
    expect(await save(title: 'New', languages: 'Englisch', rating: 5), {
      'title': 'New',
      'languages': ['eng'],
      'rating': 10,
    });
    expect(await save(authors: 'Tolkien, J.R.R., Max Muster'), {
      'authors': ['Tolkien, J.R.R.', 'Max Muster'],
    });
  });

  test('custom columns read like on the classic detail page', () {
    final columns = CwaApiV1.customColumns(_detail);
    expect(columns, hasLength(2));
    expect(columns.first.name, 'My Rating');
    expect(columns.first.value, '3.5');
    expect(columns.last.boolValue, isFalse);
  });

  test('metadata search results are mapped', () {
    final response = CwaApiV1.metadataResponse({
      'results': [
        {'title': 'T', 'cover_url': 'http://c', 'rating': 4},
      ],
      'failed': ['google'],
      'blocked': ['amazon'],
    });
    expect(response.results.single.coverUrl, 'http://c');
    expect(response.results.single.rating, 8);
    expect(response.problems.map((p) => p.id), ['amazon', 'google']);
  });

  test('the web view session is only judged by a real /api/v1 answer', () {
    expect(ApiService.signedInFromAuthMe('200 {"id":1,"role":{}}'), isTrue);
    expect(
      ApiService.signedInFromAuthMe('401 {"error":{"code":"unauthorized"}}'),
      isFalse,
    );
    expect(ApiService.signedInFromAuthMe('200 <html></html>'), isNull);
    expect(ApiService.signedInFromAuthMe('404 {"error":{}}'), isNull);
    expect(ApiService.signedInFromAuthMe(''), isNull);
  });
}
