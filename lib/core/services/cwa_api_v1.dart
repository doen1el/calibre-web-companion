import 'dart:math';
import 'dart:typed_data';

import 'package:calibre_web_companion/core/exceptions/api_v1_exception.dart';
import 'package:calibre_web_companion/core/exceptions/ereader_send_exception.dart';
import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/utils/opds_entry_mapper.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/models/custom_column_model.dart';
import 'package:calibre_web_companion/features/book_details/data/models/ereader_send_options.dart';
import 'package:calibre_web_companion/features/book_details/data/models/metadata_models.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_path_template.dart';
import 'package:calibre_web_companion/features/shelf_details/data/models/shelf_book_item_model.dart';
import 'package:calibre_web_companion/features/shelf_details/data/models/shelf_details_model.dart';
import 'package:calibre_web_companion/features/shelf_view.dart/data/models/magic_shelf_model.dart';
import 'package:calibre_web_companion/features/shelf_view.dart/data/models/shelf_list_view_model.dart';
import 'package:calibre_web_companion/features/shelf_view.dart/data/models/shelf_view_model.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:logger/logger.dart';

/// The JSON API that replaced the classic interface in Calibre-Web Automated
/// 5.0. Use it only when [ApiService.usesApiV1] says so (#251).
///
/// Shelves, categories, stats and downloads still work through OPDS and are
/// not covered here.
class CwaApiV1 {
  final ApiService api;
  final Logger logger;

  CwaApiV1({required this.api, required this.logger});

  static const _maxPerPage = 200;
  static const _parallelPages = 4;

  // Downloads, progress and bookmarks are stored per uuid, which the API does
  // not report. Only OPDS does.
  static final Map<String, Map<int, String>> _uuidsByServer = {};
  Map<int, String> get _uuids =>
      _uuidsByServer.putIfAbsent(api.getBaseUrl(), () => {});

  Future<Map<String, dynamic>> _getMap(
    String path, [
    Map<String, String> queryParams = const {},
  ]) async {
    final decoded = await api.requestApiV1(
      'GET',
      path,
      queryParams: queryParams,
    );
    if (decoded is Map<String, dynamic>) return decoded;
    throw FormatException('Unexpected answer from $path');
  }

  static List<Map<String, dynamic>> _maps(dynamic value) =>
      value is List
          ? value.whereType<Map<String, dynamic>>().toList()
          : const [];

  // ---- Book list -----------------------------------------------------------

  static String sortKey(String sortBy, String sortOrder) {
    final descending = sortOrder == 'desc';
    return switch (sortBy) {
      'title' => descending ? 'zyx' : 'abc',
      'authors' => descending ? 'authza' : 'authaz',
      _ => 'new',
    };
  }

  /// With [complete], fields the API leaves out of its lists (uuid, tags,
  /// publisher, languages) are filled in from OPDS.
  Future<List<BookViewModel>> fetchBooks({
    required int offset,
    required int limit,
    String? searchQuery,
    String sortBy = '',
    String sortOrder = '',
    bool complete = false,
  }) async {
    // The API cannot sort a book list by series, so that needs all of it.
    final bySeries = sortBy == 'series';
    final searching = searchQuery != null && searchQuery.isNotEmpty;

    final sort = sortKey(sortBy, sortOrder);
    final start = bySeries ? 0 : offset;
    final (rows, total) = await _fetchRows(
      searching ? '/search' : '/books',
      {if (searching) 'q': searchQuery, 'sort': sort},
      offset: start,
      limit: bySeries ? null : limit,
    );

    // Unlike the classic list and the search, `/books` leaves archived books
    // out. They follow at the end.
    if (!searching && (bySeries || start + limit > total)) {
      rows.addAll(
        await _archivedRows(
          sort,
          offset: max(0, start - total),
          limit: bySeries ? null : limit - rows.length,
        ),
      );
    }

    var books = rows.map(bookFromListItem).toList();
    if (bySeries) {
      sortBySeries(books, descending: sortOrder == 'desc');
      books = books.skip(offset).take(limit).toList();
    }
    if (complete) books = await _withOpdsFields(books, offset: offset);
    return books;
  }

  Future<List<Map<String, dynamic>>> _archivedRows(
    String sort, {
    required int offset,
    required int? limit,
  }) async {
    try {
      final (rows, _) = await _fetchRows(
        '/lists/archived',
        {'sort': sort},
        offset: offset,
        limit: limit,
      );
      return rows;
    } on ApiV1Exception catch (e) {
      logger.w('Could not load the archived books: $e');
      return const [];
    }
  }

  /// The rows of the window and how many the server has in total.
  Future<(List<Map<String, dynamic>>, int)> _fetchRows(
    String path,
    Map<String, String> queryParams, {
    required int offset,
    required int? limit,
  }) async {
    final perPage = min(max(limit ?? _maxPerPage, 1), _maxPerPage);
    Future<Map<String, dynamic>> page(int number) => _getMap(path, {
      ...queryParams,
      'page': '$number',
      'per_page': '$perPage',
    });

    final firstPage = offset ~/ perPage + 1;
    final first = await page(firstPage);
    final rows = _maps(first['items']);

    final total = (first['total'] as num?)?.toInt() ?? rows.length;
    final end = limit == null ? total : min(offset + limit, total);
    final lastPage = (end / perPage).ceil();

    for (var next = firstPage + 1; next <= lastPage; next += _parallelPages) {
      final batch = await Future.wait([
        for (var n = next; n <= min(next + _parallelPages - 1, lastPage); n++)
          page(n),
      ]);
      for (final result in batch) {
        rows.addAll(_maps(result['items']));
      }
    }

    final window = rows.skip(offset % perPage);
    return ((limit == null ? window : window.take(limit)).toList(), total);
  }

  BookViewModel bookFromListItem(Map<String, dynamic> item) {
    final id = (item['id'] as num).toInt();
    final coverUrl = item['cover_url']?.toString();
    return BookViewModel(
      id: id,
      uuid: _uuids[id] ?? '',
      title: item['title']?.toString() ?? 'Unknown Title',
      authors: (item['authors'] as List?)?.join(', ') ?? 'Unknown',
      series: item['series']?.toString() ?? '',
      seriesIndex: (item['series_index'] as num?)?.toDouble() ?? 0,
      hasCover: coverUrl != null,
      coverUrl: coverPath(coverUrl),
      formats:
          (item['formats'] as List?)?.map((f) => f.toString()).toList() ??
          const [],
      timestamp: item['date_added']?.toString() ?? '',
      lastModified: item['last_modified']?.toString() ?? '',
      readStatus: item['read'] == true,
      isArchived: item['archived'] == true,
    );
  }

  /// OPDS covers need a password. Accounts that sign in without one (SSO) get
  /// the cover the web app uses, which goes by the session.
  String? coverPath(String? coverUrl) {
    if (coverUrl == null || api.getPassword().isNotEmpty) return null;
    // The address already contains a reverse proxy's path prefix.
    final start = coverUrl.indexOf('/cover/');
    if (start < 0) return null;
    return coverUrl
        .substring(start)
        .replaceFirst(RegExp(r'/sm(?=\?|$)'), '/md');
  }

  static void sortBySeries(
    List<BookViewModel> books, {
    required bool descending,
  }) {
    books.sort((a, b) {
      if (a.series.isEmpty != b.series.isEmpty) {
        return a.series.isEmpty ? 1 : -1;
      }
      final byName = a.series.toLowerCase().compareTo(b.series.toLowerCase());
      if (byName != 0) return descending ? -byName : byName;
      return a.seriesIndex.compareTo(b.seriesIndex);
    });
  }

  // ---- uuids ---------------------------------------------------------------

  /// Stands in for the uuid when OPDS cannot be read (SSO without a password),
  /// so that such books do not share one storage key.
  static String fallbackUuid(int bookId) => '$_fallbackPrefix$bookId';
  static const _fallbackPrefix = 'cwa-book-';

  static int? idFromFallbackUuid(String uuid) =>
      uuid.startsWith(_fallbackPrefix)
          ? int.tryParse(uuid.substring(_fallbackPrefix.length))
          : null;

  Future<List<BookViewModel>> _opdsBooks(
    String endpoint, [
    Map<String, String> queryParams = const {},
  ]) async {
    final feed =
        (await api.getXmlAsJson(
          endpoint: endpoint,
          authMethod: AuthMethod.auto,
          queryParams: queryParams,
        ))['feed'];
    final entries = feed is Map ? feed['entry'] : null;
    final books =
        (entries is List ? entries : [if (entries != null) entries])
            .map(_opdsBook)
            .whereType<BookViewModel>()
            .where((b) => b.id > 0 && b.uuid.isNotEmpty)
            .toList();
    for (final book in books) {
      _uuids[book.id] = book.uuid;
    }
    return books;
  }

  static BookViewModel? _opdsBook(dynamic entry) {
    final book = mapOpdsEntry(entry);
    if (book == null) return null;
    final publisher = (entry as Map)['publisher'];
    final languages = entry['dcterms:language'];
    return book.copyWith(
      publishers: publisher is Map ? publisher['name']?.toString() : null,
      languages:
          languages is List ? languages.join(', ') : languages as String?,
      // The feed repeats the series as the last category.
      tags:
          book.series.isNotEmpty &&
                  book.tags.isNotEmpty &&
                  book.tags.last == book.series
              ? book.tags.sublist(0, book.tags.length - 1)
              : null,
    );
  }

  Future<String> resolveUuid(int bookId, String title) async {
    final known = _uuids[bookId];
    if (known != null) return known;
    try {
      for (var offset = 0; offset < 500;) {
        final page = await _opdsBooks('/opds/search', {
          'query': title,
          'offset': '$offset',
        });
        final uuid = _uuids[bookId];
        if (uuid != null) return uuid;
        if (page.isEmpty) break;
        offset += page.length;
      }
      logger.w('Book $bookId is missing from the OPDS search');
    } catch (e) {
      logger.w('Could not look up the uuid of book $bookId: $e');
    }
    return fallbackUuid(bookId);
  }

  /// `/opds/new` has the same order as the default book list.
  Future<List<BookViewModel>> _withOpdsFields(
    List<BookViewModel> books, {
    required int offset,
  }) async {
    if (books.isEmpty) return books;
    final missing = books.map((b) => b.id).toSet();
    final fromOpds = <int, BookViewModel>{};
    var opdsReadable = true;
    try {
      for (var read = 0; read < books.length && missing.isNotEmpty;) {
        final page = await _opdsBooks('/opds/new', {
          'offset': '${offset + read}',
        });
        if (page.isEmpty) break;
        for (final book in page) {
          if (missing.remove(book.id)) fromOpds[book.id] = book;
        }
        read += page.length;
      }
    } catch (e) {
      logger.w('Could not complete the book list from OPDS: $e');
      // Only the "recent" feed can be switched off (404) on its own.
      opdsReadable = e.toString().contains('404');
    }

    final result = <BookViewModel>[];
    for (final book in books) {
      final opds = fromOpds[book.id];
      result.add(
        book.copyWith(
          uuid:
              opds?.uuid ??
              (opdsReadable
                  ? await resolveUuid(book.id, book.title)
                  : fallbackUuid(book.id)),
          tags: opds?.tags,
          publishers: opds?.publishers,
          languages: opds?.languages,
        ),
      );
    }
    return result;
  }

  // ---- Book details --------------------------------------------------------

  Future<Map<String, dynamic>> fetchBook(int bookId) =>
      _getMap('/books/$bookId');

  /// [detail] in the shape of the classic `/ajax/book/<uuid>`.
  static Map<String, dynamic> toAjaxBook(Map<String, dynamic> detail) {
    final id = detail['id'];
    final formats = _maps(detail['formats']);
    final names = [for (final f in formats) f['format'].toString()];
    String link(String format) => '/opds/download/$id/${format.toLowerCase()}/';

    return {
      'application_id': id,
      'title': detail['title'] ?? '',
      'title_sort': detail['title_sort'] ?? '',
      'authors': [for (final a in _maps(detail['authors'])) a['name']],
      'series': (detail['series'] as Map?)?['name'] ?? '',
      'series_index': detail['series_index'],
      'publisher': _maps(
        detail['publishers'],
      ).map((p) => p['name'].toString()).join(', '),
      'languages': [for (final l in _maps(detail['languages'])) l['id']],
      'tags': [for (final t in _maps(detail['tags'])) t['name']],
      'pubdate': detail['pubdate'] ?? '',
      'rating': detail['rating'] ?? 0,
      'comments': detail['description_html'] ?? '',
      'cover': '/opds/cover/$id',
      'thumbnail': '/opds/cover/$id',
      'formats': names,
      'format_metadata': {
        for (final f in formats)
          f['format'].toString(): {
            'mtime': detail['last_modified'] ?? '',
            'size': f['size_bytes'] ?? 0,
            'path': '',
          },
      },
      'main_format': {for (final n in names.take(1)) n.toLowerCase(): link(n)},
      'other_formats': {
        for (final n in names.skip(1)) n.toLowerCase(): link(n),
      },
    };
  }

  static List<CustomColumnModel> customColumns(Map<String, dynamic> detail) {
    final columns = <CustomColumnModel>[];
    for (final column in _maps(detail['custom_columns'])) {
      final name = column['name']?.toString() ?? '';
      if (name.isEmpty) continue;
      // Same key as the classic detail page gives, so that download path
      // templates keep working after a server upgrade.
      final key = DownloadPathTemplate.normalizeCustomField(name);
      final values = _maps(column['values']);

      if (column['datatype'] == 'bool') {
        final value = values.isEmpty ? null : values.first['value'];
        if (value is bool) {
          columns.add(
            CustomColumnModel(key: key, name: name, boolValue: value),
          );
        }
        continue;
      }

      final value = values
          .map((v) => _customValue(column['datatype'], v))
          .where((v) => v.isNotEmpty)
          .join(', ');
      if (value.isNotEmpty) {
        columns.add(CustomColumnModel(key: key, name: name, value: value));
      }
    }
    return columns;
  }

  static String _number(num value) =>
      value == value.roundToDouble() ? '${value.toInt()}' : '$value';

  static String _customValue(dynamic datatype, Map<String, dynamic> entry) {
    final html = entry['value_html'];
    if (html != null) return BookDetailsModel.removeHtmlTags(html.toString());
    final value = entry['value'];
    if (value == null) return '';
    // Stored as half stars.
    if (datatype == 'rating' && value is num) return _number(value / 2);
    final text = value is num ? _number(value) : value.toString();
    final extra = entry['extra'];
    return extra is num ? '$text [${_number(extra)}]' : text;
  }

  Future<void> toggleRead(int bookId) =>
      api.requestApiV1('POST', '/books/$bookId/read');

  Future<void> toggleArchived(int bookId) =>
      api.requestApiV1('POST', '/books/$bookId/archive');

  Future<void> deleteBook(int bookId) =>
      api.requestApiV1('DELETE', '/books/$bookId');

  // ---- Editing -------------------------------------------------------------

  /// Sends only what differs from the stored book: the form shows some values
  /// simplified (no HTML, translated languages), and saving those unchanged
  /// would lose the original.
  Future<void> updateBook(
    int bookId, {
    required String title,
    required String authors,
    required String comments,
    required String tags,
    required String series,
    required String seriesIndex,
    required String pubdate,
    required String publisher,
    required String languages,
    required double rating,
    Uint8List? coverImageBytes,
    String? coverFileName,
    String? coverUrl,
  }) async {
    final detail = await fetchBook(bookId);
    final current = toAjaxBook(detail);
    final changes = <String, dynamic>{};

    if (title.trim() != current['title']) changes['title'] = title.trim();

    final currentAuthors = (current['authors'] as List).cast<String>();
    if (authors.trim() != currentAuthors.join(', ')) {
      changes['authors'] = splitAuthors(authors, currentAuthors);
    }

    if (comments.trim() !=
        BookDetailsModel.removeHtmlTags(current['comments'] as String)) {
      changes['description'] = comments;
    }

    final currentTags = (current['tags'] as List).cast<String>();
    if (tags.trim() != currentTags.join(', ')) {
      changes['tags'] = _splitList(tags);
    }

    if (series.trim() != current['series']) changes['series'] = series.trim();
    final index =
        series.trim().isEmpty
            ? null
            : double.tryParse(seriesIndex.trim().replaceAll(',', '.'));
    if (index != null && index != (detail['series_index'] as num?)) {
      changes['series_index'] = index;
    }

    if (pubdate.trim() != current['pubdate']) {
      changes['pubdate'] = pubdate.trim();
    }
    if (publisher.trim() != current['publisher']) {
      changes['publisher'] = publisher.trim();
    }

    final stars = (rating * 2).round();
    if (stars != ((detail['rating'] as num?)?.round() ?? 0)) {
      changes['rating'] = stars;
    }

    final currentCodes = (current['languages'] as List).cast<String>();
    final codes = await _languageCodes(_splitList(languages), currentCodes);
    if (codes.join(',') != currentCodes.join(',')) changes['languages'] = codes;

    if (changes.isNotEmpty) {
      await api.requestApiV1('PATCH', '/books/$bookId', body: changes);
    }

    if (coverImageBytes != null && coverImageBytes.isNotEmpty) {
      await api.requestApiV1(
        'POST',
        '/books/$bookId/cover',
        file:
            () => http.MultipartFile.fromBytes(
              'cover',
              coverImageBytes,
              filename: coverFileName ?? 'cover.jpg',
              contentType: MediaType('image', 'jpeg'),
            ),
      );
    } else if (coverUrl != null && coverUrl.isNotEmpty) {
      await api.requestApiV1(
        'POST',
        '/books/$bookId/cover',
        body: {'url': coverUrl},
      );
    }
  }

  static List<String> _splitList(String value) =>
      value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  /// The form joins authors with a comma, which a single name can contain too
  /// ("Tolkien, J.R.R."), so names the book already has are kept whole.
  static List<String> splitAuthors(String text, List<String> known) {
    if (text.contains('&')) {
      return text
          .split('&')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    final names = <String>[];
    var rest = text.trim();
    while (rest.isNotEmpty) {
      final match = known.where(
        (name) =>
            name.isNotEmpty && (rest == name || rest.startsWith('$name,')),
      );
      final comma = rest.indexOf(',');
      final name =
          match.isNotEmpty
              ? match.reduce((a, b) => a.length >= b.length ? a : b)
              : (comma < 0 ? rest : rest.substring(0, comma));
      if (name.trim().isNotEmpty) names.add(name.trim());
      rest = rest.substring(name.length);
      rest = rest.replaceFirst(RegExp(r'^\s*,?\s*'), '');
    }
    return names;
  }

  /// The API takes ISO 639-3 codes, the form shows translated names.
  Future<List<String>> _languageCodes(
    List<String> names,
    List<String> known,
  ) async {
    final codes = <String>[];
    for (final name in names) {
      final lower = name.toLowerCase();
      final code =
          known.contains(lower)
              ? lower
              : _translatedLanguages[lower] ?? await _findLanguage(lower);
      codes.add(code ?? lower);
    }
    return codes.toSet().toList();
  }

  static final Map<String, String> _translatedLanguages = {
    for (final locale in AppLocalizations.supportedLocales)
      ...() {
        final l = lookupAppLocalizations(locale);
        return {
          l.english.toLowerCase(): 'eng',
          l.german.toLowerCase(): 'deu',
          l.french.toLowerCase(): 'fra',
          l.spanish.toLowerCase(): 'spa',
          l.italian.toLowerCase(): 'ita',
          l.japanese.toLowerCase(): 'jpn',
          l.russian.toLowerCase(): 'rus',
          l.portuguese.toLowerCase(): 'por',
          l.chineese.toLowerCase(): 'zho',
          l.dutch.toLowerCase(): 'nld',
        };
      }(),
  };

  Future<String?> _findLanguage(String name) async {
    final result = await _getMap('/search/suggest', {
      'kind': 'languages',
      'q': name,
    });
    for (final item in _maps(result['items'])) {
      if (item['name'].toString().toLowerCase() == name) {
        return item['id'].toString();
      }
    }
    return null;
  }

  // ---- Metadata search -----------------------------------------------------

  Future<List<MetadataProvider>> metadataProviders() async {
    final result = await _getMap('/metadata/providers');
    return _maps(result['providers'])
        .where((p) => p['globally_enabled'] != false)
        .map(MetadataProvider.fromJson)
        .toList();
  }

  Future<MetadataSearchResponse> searchMetadata(
    String query,
    List<String> providerIds,
  ) async {
    final decoded = await api.requestApiV1(
      'POST',
      '/metadata/search',
      body: {
        'query': query,
        if (providerIds.isNotEmpty) 'providers': providerIds,
      },
    );
    return metadataResponse(decoded as Map<String, dynamic>);
  }

  static MetadataSearchResponse metadataResponse(Map<String, dynamic> json) {
    final blocked = (json['blocked'] as List?) ?? const [];
    final failed = (json['failed'] as List?) ?? const [];
    return MetadataSearchResponse.fromDecoded({
      'results': [
        for (final result in _maps(json['results']))
          {
            ...result,
            'cover': result['cover_url'],
            // 0-5 stars; the app expects calibre's 0-10.
            'rating': ((result['rating'] as num?) ?? 0) * 2,
            'series_index':
                result['series_index'] is num
                    ? _number(result['series_index'] as num)
                    : null,
          },
      ],
      'providers': [
        for (final id in {...blocked, ...failed})
          {'id': id, 'status': blocked.contains(id) ? 'blocked' : 'error'},
      ],
    });
  }

  // ---- Send to eReader -----------------------------------------------------

  Future<EReaderSendOptions?> sendOptions(String bookId) async =>
      eReaderOptions(await _getMap('/ereaders', {'book_id': bookId}));

  static EReaderSendOptions? eReaderOptions(Map<String, dynamic> json) {
    final recipients = [
      for (final e in _maps(json['ereaders']))
        if ((e['address'] ?? '').toString().isNotEmpty)
          EReaderRecipient(
            address: e['address'].toString(),
            label: e['label']?.toString() ?? '',
          ),
    ];
    final formats = [
      for (final f in _maps(json['formats']))
        EReaderSendFormat(
          format: f['format'].toString(),
          conversion: (f['convert'] as num?)?.toInt() ?? 0,
          label: f['text']?.toString() ?? f['format'].toString(),
        ),
    ];
    if (recipients.isEmpty || formats.isEmpty) return null;
    return EReaderSendOptions(recipients: recipients, formats: formats);
  }

  Future<void> sendBook(
    String bookId,
    String format,
    int conversion, {
    List<String>? recipients,
  }) async {
    try {
      await api.requestApiV1(
        'POST',
        '/books/$bookId/send',
        body: {
          'format': format,
          'convert': conversion,
          if (recipients != null) 'email': recipients,
        },
      );
    } on ApiV1Exception catch (e) {
      if (e.statusCode == 400) throw EReaderSendException(e.message);
      rethrow;
    }
  }

  // ---- Shelves -------------------------------------------------------------

  /// The shelf lists normally come from OPDS, which knows the uuids but needs
  /// a password. These go by the session.
  Future<ShelfListViewModel> shelves() async {
    final result = await _getMap('/shelves');
    return ShelfListViewModel(
      shelves: [
        for (final shelf in _maps(result['items']))
          ShelfViewModel(
            id: shelf['id'].toString(),
            // OPDS marks public shelves like this.
            title:
                '${shelf['name']}${shelf['is_public'] == true ? ' (Public)' : ''}',
            isPublic: shelf['is_public'] == true,
          ),
      ],
    );
  }

  Future<MagicShelfListModel> magicShelves() async {
    final result = await _getMap('/magic-shelves');
    return MagicShelfListModel(
      shelves: [
        for (final shelf in _maps(result['items']))
          MagicShelfModel.fromJson({
            'id': shelf['id'],
            'title': [
              shelf['icon'] ?? '',
              shelf['name'],
              if (shelf['is_public'] == true) '(Public)',
            ].join(' '),
          }),
      ],
    );
  }

  Future<ShelfDetailsModel> shelfDetails(
    String shelfId, {
    required int offset,
    required bool isMagic,
  }) async {
    const perPage = 50;
    final shelf = await _getMap(
      isMagic ? '/magic-shelves/$shelfId/books' : '/shelves/$shelfId',
      {'page': '${offset ~/ perPage + 1}', 'per_page': '$perPage'},
    );
    final page = shelf['books'] as Map<String, dynamic>;
    final books = _maps(page['items']).map(bookFromListItem).toList();
    final next = offset + perPage;
    return ShelfDetailsModel(
      name: shelf['name'].toString(),
      isPublic: shelf['is_public'] == true,
      nextOffset: next < ((page['total'] as num?) ?? 0) ? next : null,
      books: [
        for (final book in books)
          ShelfBookItem(
            id: fallbackUuid(book.id),
            uuid: fallbackUuid(book.id),
            title: book.title,
            authors: book.authors,
            coverUrl: book.coverUrl,
            formats: book.formats,
          ),
      ],
    );
  }

  Future<String> createShelf(String name, {required bool isPublic}) async {
    final shelf = await api.requestApiV1(
      'POST',
      '/shelves',
      body: {'name': name, 'is_public': isPublic},
    );
    return (shelf as Map)['id'].toString();
  }

  Future<void> editShelf(
    String shelfId,
    String name, {
    required bool isPublic,
  }) => api.requestApiV1(
    'PATCH',
    '/shelves/$shelfId',
    body: {'name': name, 'is_public': isPublic},
  );

  Future<void> deleteShelf(String shelfId) =>
      api.requestApiV1('DELETE', '/shelves/$shelfId');

  Future<void> addToShelf(String shelfId, String bookId) async {
    final result = await api.requestApiV1(
      'POST',
      '/shelves/$shelfId/books',
      body: {
        'book_ids': [int.parse(bookId)],
      },
    );
    final books = _maps((result as Map)['results']);
    if (books.any((b) => b['status'] == 'not_found')) {
      throw const ApiV1Exception(404, 'not_found', 'Book not found');
    }
  }

  Future<void> removeFromShelf(String shelfId, String bookId) =>
      api.requestApiV1('DELETE', '/shelves/$shelfId/books/$bookId');

  // ---- Magic shelves -------------------------------------------------------

  Future<Map<String, dynamic>> magicShelf(String shelfId) =>
      _getMap('/magic-shelves/$shelfId/books', {'per_page': '1'});

  Future<bool> canEditPublicShelves() async =>
      ((await _getMap('/auth/me'))['role'] as Map?)?['edit_shelfs'] == true;

  Future<Map<String, String>> libraryLanguages() async {
    final result = await _getMap('/magic-shelves/values', {
      'field': 'language',
    });
    return {
      for (final item in _maps(result['items']))
        item['value'].toString(): item['label'].toString(),
    };
  }

  Future<String> createMagicShelf(Map<String, dynamic> fields) async {
    final shelf = await api.requestApiV1(
      'POST',
      '/magic-shelves',
      body: fields,
    );
    return (shelf as Map)['id'].toString();
  }

  Future<void> editMagicShelf(String shelfId, Map<String, dynamic> fields) =>
      api.requestApiV1('PATCH', '/magic-shelves/$shelfId', body: fields);

  Future<void> deleteMagicShelf(String shelfId) =>
      api.requestApiV1('DELETE', '/magic-shelves/$shelfId');

  Future<void> setMagicShelfHidden(String shelfId, {required bool hidden}) =>
      api.requestApiV1(
        'POST',
        '/magic-shelves/$shelfId/${hidden ? 'hide' : 'unhide'}',
      );

  /// The API has no duplicate call; names follow the classic server's.
  Future<String> duplicateMagicShelf(String shelfId) async {
    final shelf = await magicShelf(shelfId);
    for (var copy = 1; ; copy++) {
      try {
        return await createMagicShelf({
          'name': '${shelf['name']} (Copy${copy == 1 ? '' : ' $copy'})',
          'rules': shelf['rules'],
          'icon': shelf['icon'],
        });
      } on ApiV1Exception catch (e) {
        if (e.code != 'duplicate_name' || copy >= 20) rethrow;
      }
    }
  }

  Future<Map<String, dynamic>> previewMagicShelf(
    Map<String, dynamic> rules,
  ) async {
    final result =
        await api.requestApiV1(
              'POST',
              '/magic-shelves/preview',
              body: {'rules': rules},
            )
            as Map<String, dynamic>;
    return {
      'count': result['count'],
      'sample_books': [
        for (final book in _maps(result['books']).take(5)) book['title'],
      ],
    };
  }

  // ---- Categories ----------------------------------------------------------

  Future<Map<String, int>> tagIds() async {
    final result = await _getMap('/browse/tags');
    return {
      for (final tag in _maps(result['items']))
        if (tag['id'] is int && (tag['id'] as int) > 0)
          tag['name'].toString(): tag['id'] as int,
    };
  }
}
