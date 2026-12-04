import 'dart:convert';
import 'dart:io';

import 'package:calibre_web_companion/core/services/webdav_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _file = 'calibre_web_companion_reading_progress.json';

void main() {
  group('mergeProgress', () {
    test('a newer reading replaces the entry, an older one does not', () {
      final remote = <String, dynamic>{
        'a': {'locator': 'remote-a', 'timestamp': 200},
        'b': {'locator': 'remote-b', 'timestamp': 200},
        'c': {'locator': 'remote-c', 'timestamp': 1},
      };
      final merged =
          WebDavSyncService.mergeProgress(remote, {
            'a': {'locator': 'local-a', 'timestamp': 100},
            'b': {'locator': 'local-b', 'timestamp': 300},
            'd': {'locator': 'local-d', 'timestamp': 5},
          })!;
      expect(merged['a']['locator'], 'remote-a');
      expect(merged['b']['locator'], 'local-b');
      expect(merged['c']['locator'], 'remote-c');
      expect(merged['d']['locator'], 'local-d');
    });

    test('returns null when nothing has to be written', () {
      expect(
        WebDavSyncService.mergeProgress(
          {
            'a': {'locator': 'x', 'timestamp': 200},
          },
          {
            'a': {'locator': 'y', 'timestamp': 100},
          },
        ),
        isNull,
      );
      expect(WebDavSyncService.mergeProgress({}, {}), isNull);
    });
  });

  group('WebDavSyncService progress', () {
    late HttpServer server;
    late Map<String, List<int>> files;
    late Map<String, int> versions;
    var online = true;
    var sendEtags = true;
    var conflicts = 0;
    // Runs before a PUT is applied: lets a test play "the other device".
    void Function()? beforePut;

    setUp(() async {
      files = {};
      versions = {};
      online = true;
      sendEtags = true;
      conflicts = 0;
      beforePut = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final name = req.uri.pathSegments.last;
        final body = await req.fold<List<int>>([], (a, b) => a..addAll(b));
        final res = req.response;
        String etag() => '"v${versions[name] ?? 0}"';
        if (!online) {
          res.statusCode = 503;
        } else if (req.method == 'GET') {
          if (files.containsKey(name)) {
            if (sendEtags) res.headers.set('etag', etag());
            res.add(files[name]!);
          } else {
            res.statusCode = 404;
          }
        } else if (req.method == 'PUT') {
          beforePut?.call();
          beforePut = null;
          final ifMatch = req.headers.value('if-match');
          if (ifMatch != null && ifMatch != etag()) {
            conflicts++;
            res.statusCode = 412;
          } else {
            files[name] = body;
            versions[name] = (versions[name] ?? 0) + 1;
            res.statusCode = 201;
          }
        } else {
          res.statusCode = 200;
        }
        await res.close();
      });
    });

    tearDown(() => server.close(force: true));

    Future<WebDavSyncService> device() async {
      SharedPreferences.setMockInitialValues({
        'webdav_enabled': true,
        'webdav_url': 'http://127.0.0.1:${server.port}/',
        'webdav_username': 'u',
        'webdav_password': 'p',
      });
      return WebDavSyncService.fromPrefs(
        await SharedPreferences.getInstance(),
        Logger(level: Level.off),
      )!;
    }

    Map<String, dynamic> remote() =>
        jsonDecode(utf8.decode(files[_file]!)) as Map<String, dynamic>;

    void putRemote(Map<String, dynamic> data) {
      files[_file] = utf8.encode(jsonEncode(data));
      versions[_file] = (versions[_file] ?? 0) + 1;
    }

    Future<String?> pending() async => (await SharedPreferences.getInstance())
        .getString(WebDavSyncService.pendingProgressKey);

    test('progress saved offline is uploaded once back online', () async {
      final service = await device();
      online = false;
      await service.saveProgress('book', 'page-40', 100);
      expect(files, isEmpty);
      expect(await pending(), contains('page-40'));

      online = true;
      await service.flushPending();
      expect(remote()['book'], {'locator': 'page-40', 'timestamp': 100});
      expect(await pending(), isNull);
    });

    test('opening a book uploads pending progress first', () async {
      final service = await device();
      online = false;
      await service.saveProgress('book', 'page-40', 100);

      online = true;
      final fetched = await service.fetchProgress();
      expect(fetched['book']['locator'], 'page-40');
      expect(remote()['book']['locator'], 'page-40');
    });

    test(
      'an older reading synced late does not overwrite a newer one',
      () async {
        putRemote({
          'book': {'locator': 'other-device', 'timestamp': 200},
        });
        final service = await device();
        await service.saveProgress('book', 'stale', 100);
        expect(remote()['book']['locator'], 'other-device');
        expect(await pending(), isNull);
      },
    );

    test(
      'a write from another device in between is merged, not lost',
      () async {
        putRemote({
          'book': {'locator': 'old', 'timestamp': 1},
        });
        final service = await device();
        beforePut =
            () => putRemote({
              'book': {'locator': 'old', 'timestamp': 1},
              'other': {'locator': 'from-b', 'timestamp': 50},
            });
        await service.saveProgress('book', 'new', 100);

        expect(conflicts, 1);
        expect(remote()['book']['locator'], 'new');
        expect(remote()['other']['locator'], 'from-b');
      },
    );

    test('servers without ETags still get written', () async {
      sendEtags = false;
      putRemote({
        'other': {'locator': 'x', 'timestamp': 1},
      });
      final service = await device();
      await service.saveProgress('book', 'new', 100);
      expect(remote().keys, containsAll(['book', 'other']));
    });
  });
}
