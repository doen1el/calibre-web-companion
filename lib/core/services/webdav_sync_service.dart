import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

class _RemoteJson {
  final Map<String, dynamic> data;
  final String? etag;

  _RemoteJson(this.data, this.etag);
}

enum _PutResult { ok, conflict, failed }

class WebDavSyncService {
  final Logger logger;
  webdav.Client? _client;

  // Shared by all instances: the EPUB reader, the page readers and the
  // bookmark store each build their own service for the same files.
  static Future<void> _queue = Future.value();

  static const String _syncFileName =
      'calibre_web_companion_reading_progress.json';

  // Progress that could not be uploaded yet (offline, server error), kept
  // until a later upload succeeds.
  static const String pendingProgressKey = 'webdav_pending_progress';

  static const int _conditionalAttempts = 3;

  WebDavSyncService({required this.logger});

  // A ready client from the saved settings, or null when sync is off.
  static WebDavSyncService? fromPrefs(SharedPreferences prefs, Logger logger) {
    if (!(prefs.getBool('webdav_enabled') ?? false)) return null;
    final url = prefs.getString('webdav_url') ?? '';
    if (url.isEmpty) return null;
    return WebDavSyncService(logger: logger)..init(
      url,
      prefs.getString('webdav_username') ?? '',
      prefs.getString('webdav_password') ?? '',
      allowSelfSigned: prefs.getBool('allow_self_signed') ?? false,
    );
  }

  void init(
    String url,
    String user,
    String password, {
    bool allowSelfSigned = false,
  }) {
    if (url.isEmpty) return;

    final client = webdav.newClient(
      url,
      user: user,
      password: password,
      debug: false,
    );

    if (allowSelfSigned) {
      client.c.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final httpClient = HttpClient();
          httpClient.badCertificateCallback = (cert, host, port) => true;
          return httpClient;
        },
      );
    }

    client.c.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) {
          if (response.requestOptions.method == 'OPTIONS' &&
              response.statusCode == 204) {
            response.statusCode = 200;
          }
          // webdav_client reads the challenge with headers.value(), which
          // throws when a server (e.g. OpenCloud) sends several of them.
          final challenges = response.headers.map['www-authenticate'];
          if (challenges != null && challenges.length > 1) {
            response.headers.set(
              'www-authenticate',
              _pickChallenge(challenges),
            );
          }
          handler.next(response);
        },
      ),
    );

    client.setConnectTimeout(15000);
    client.setSendTimeout(30000);
    client.setReceiveTimeout(30000);

    _client = client;
  }

  static String _pickChallenge(List<String> challenges) {
    for (final scheme in ['digest', 'basic']) {
      for (final c in challenges) {
        if (c.trimLeft().toLowerCase().startsWith(scheme)) return c;
      }
    }
    return challenges.first;
  }

  Future<T> _locked<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  Future<void> testConnection() {
    final client = _client;
    if (client == null) {
      throw Exception('WebDAV client not initialized');
    }
    return _locked(() async {
      try {
        await client.readDir('/');
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (status == 401 || status == 403) rethrow;
        await client.ping();
      }
    });
  }

  // Null when the file could not be read, so a caller never writes back a
  // state it has not seen.
  Future<_RemoteJson?> _read(webdav.Client client, String fileName) async {
    try {
      final resp = await client.c.req<List<int>>(
        client,
        'GET',
        fileName,
        optionsHandler: (o) => o.responseType = ResponseType.bytes,
      );
      if (resp.statusCode == 404) {
        logger.i('WebDAV sync file $fileName does not exist yet');
        return _RemoteJson({}, null);
      }
      if (resp.statusCode != 200) {
        logger.w('Could not read WebDAV sync file: HTTP ${resp.statusCode}');
        return null;
      }
      final etag = _strongEtag(resp.headers.map['etag']?.first);
      final bytes = resp.data ?? const <int>[];
      if (bytes.isEmpty) return _RemoteJson({}, etag);
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        logger.w('WebDAV sync file $fileName is not a JSON object');
        return null;
      }
      return _RemoteJson(decoded, etag);
    } catch (e) {
      logger.w('Could not read WebDAV sync file: $e');
      return null;
    }
  }

  // If-Match needs a strong comparison, a weak tag would never match.
  static String? _strongEtag(String? etag) =>
      etag == null || etag.startsWith('W/') ? null : etag;

  Future<_PutResult> _put(
    webdav.Client client,
    String fileName,
    Map<String, dynamic> data, {
    String? ifMatch,
  }) async {
    try {
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(data)));
      final resp = await client.c.req<dynamic>(
        client,
        'PUT',
        fileName,
        data: bytes,
        optionsHandler: (o) {
          o.headers?['content-type'] = 'application/json';
          o.headers?['content-length'] = bytes.length;
          if (ifMatch != null) o.headers?['if-match'] = ifMatch;
        },
      );
      final status = resp.statusCode;
      if (status == 200 || status == 201 || status == 204) return _PutResult.ok;
      if (status == 412) return _PutResult.conflict;
      logger.e('Error writing WebDAV file $fileName: HTTP $status');
    } catch (e) {
      logger.e('Error writing WebDAV file $fileName: $e');
    }
    return _PutResult.failed;
  }

  // Read-modify-write that does not overwrite a change another device made
  // in between: written with If-Match, re-read and re-applied on a 412.
  // Servers without ETags get the plain write they always got. [update]
  // returns null to leave the file untouched. Returns the stored state, or
  // null when the file could not be read or written.
  Future<Map<String, dynamic>?> _readModifyWrite(
    webdav.Client client,
    String fileName,
    Map<String, dynamic>? Function(Map<String, dynamic> current) update,
  ) async {
    for (var attempt = 0; attempt <= _conditionalAttempts; attempt++) {
      final remote = await _read(client, fileName);
      if (remote == null) return null;
      final next = update(remote.data);
      if (next == null) return remote.data;

      // The last attempt writes unconditionally, so a server that keeps
      // answering 412 cannot block syncing for good.
      final conditional = attempt < _conditionalAttempts;
      final result = await _put(
        client,
        fileName,
        next,
        ifMatch: conditional ? remote.etag : null,
      );
      switch (result) {
        case _PutResult.ok:
          return next;
        case _PutResult.failed:
          return null;
        case _PutResult.conflict:
          logger.i('WebDAV file $fileName changed meanwhile, merging again');
      }
    }
    return null;
  }

  // Each device's newest reading wins per book, whatever order the devices
  // upload in: an entry is never replaced by an older one.
  static Map<String, dynamic>? mergeProgress(
    Map<String, dynamic> remote,
    Map<String, dynamic> pending,
  ) {
    var changed = false;
    pending.forEach((key, value) {
      if (value is! Map) return;
      final current = remote[key];
      final remoteTs = current is Map ? _timestamp(current['timestamp']) : -1;
      if (_timestamp(value['timestamp']) >= remoteTs) {
        remote[key] = {
          'locator': value['locator'],
          'timestamp': value['timestamp'],
        };
        changed = true;
      }
    });
    return changed ? remote : null;
  }

  static int _timestamp(Object? value) => value is num ? value.toInt() : 0;

  static Map<String, dynamic> _loadPending(SharedPreferences prefs) {
    final raw = prefs.getString(pendingProgressKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  static Future<void> _storePending(
    SharedPreferences prefs,
    Map<String, dynamic> pending,
  ) =>
      pending.isEmpty
          ? prefs.remove(pendingProgressKey)
          : prefs.setString(pendingProgressKey, jsonEncode(pending));

  // Uploads the pending progress and returns the synced remote state, or
  // null when the server could not be reached (pending entries are kept).
  Future<Map<String, dynamic>?> _syncProgressLocked(
    webdav.Client client,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final pending = _loadPending(prefs);

    final stored = await _readModifyWrite(
      client,
      _syncFileName,
      (current) => mergeProgress(current, pending),
    );
    if (stored == null) return null;

    if (pending.isNotEmpty) {
      await _storePending(prefs, {});
      logger.i('Progress synced to WebDAV for ${pending.keys.join(', ')}');
    }
    return stored;
  }

  Future<Map<String, dynamic>> fetchProgress() async {
    final client = _client;
    if (client == null) return {};
    return await _locked<Map<String, dynamic>?>(
          () => _syncProgressLocked(client),
        ) ??
        {};
  }

  Future<void> saveProgress(
    String bookUuid,
    String locatorJson,
    int timestamp,
  ) async {
    final client = _client;
    if (client == null) return;

    return _locked(() async {
      final prefs = await SharedPreferences.getInstance();
      final pending = _loadPending(prefs);
      final existing = pending[bookUuid];
      if (existing is! Map || _timestamp(existing['timestamp']) <= timestamp) {
        pending[bookUuid] = {'locator': locatorJson, 'timestamp': timestamp};
        await _storePending(prefs, pending);
      }

      if (await _syncProgressLocked(client) == null) {
        logger.w('WebDAV unreachable, progress for $bookUuid kept for later');
      }
    });
  }

  // Uploads progress saved while the WebDAV server was unreachable.
  Future<void> flushPending() async {
    final client = _client;
    if (client == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (_loadPending(prefs).isEmpty) return;
    await _locked(() => _syncProgressLocked(client));
  }

  Future<Map<String, dynamic>?> readJsonFile(String fileName) async {
    final client = _client;
    if (client == null) return null;
    return _locked(() async => (await _read(client, fileName))?.data);
  }

  // [update] may run more than once when another device wrote in between.
  // Returns false when the remote file could not be read or written.
  Future<bool> updateJsonFile(
    String fileName,
    Map<String, dynamic>? Function(Map<String, dynamic> current) update,
  ) async {
    final client = _client;
    if (client == null) return false;
    return _locked(
      () async => await _readModifyWrite(client, fileName, update) != null,
    );
  }
}
