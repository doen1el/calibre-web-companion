import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/cwa_api_v1.dart';
import 'package:calibre_web_companion/core/services/server_capabilities.dart';
import 'package:calibre_web_companion/core/utils/opds_entry_mapper.dart';
import 'package:calibre_web_companion/core/utils/upload_file_name.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CancellationToken {
  bool _isCancelled = false;

  void cancel() => _isCancelled = true;
  bool get isCancelled => _isCancelled;
}

class BookViewRemoteDatasource {
  final ApiService _apiService;
  final Logger _logger;
  final SharedPreferences _preferences;

  BookViewRemoteDatasource({
    required SharedPreferences preferences,
    ApiService? apiService,
    Logger? logger,
  }) : _preferences = preferences,
       _apiService = apiService ?? ApiService(),
       _logger = logger ?? Logger();

  /// [complete] asks for the fields that `/api/v1` leaves out of its lists,
  /// such as the uuid. Costs extra requests there.
  Future<List<BookViewModel>> fetchBooks({
    required int offset,
    required int limit,
    String? searchQuery,
    String sortBy = '',
    String sortOrder = '',
    bool complete = false,
  }) async {
    try {
      final serverType = _preferences.getString('server_type');

      if (serverType == 'grimmory' || serverType == 'booklore') {
        return await _fetchBooksBooklore(
          offset: offset,
          limit: limit,
          searchQuery: searchQuery,
        );
      } else if (serverType == 'opds') {
        return await _fetchBooksOpds();
      } else if (serverType == 'calibre') {
        return await _fetchBooksCalibre(
          offset: offset,
          limit: limit,
          searchQuery: searchQuery,
          sortBy: sortBy,
          sortOrder: sortOrder,
        );
      }

      Future<List<BookViewModel>> fetch(bool usesApiV1) =>
          usesApiV1
              ? CwaApiV1(api: _apiService, logger: _logger).fetchBooks(
                offset: offset,
                limit: limit,
                searchQuery: searchQuery,
                sortBy: sortBy,
                sortOrder: sortOrder,
                complete: complete,
              )
              : _fetchBooksClassic(
                offset: offset,
                limit: limit,
                searchQuery: searchQuery,
                sortBy: sortBy,
                sortOrder: sortOrder,
              );

      final usesApiV1 = await _apiService.usesApiV1();
      try {
        return await fetch(usesApiV1);
      } catch (e) {
        if (!e.toString().contains('404')) rethrow;
        // The server may have been upgraded since the app last checked.
        await _apiService.probeBookList();
        if (await _apiService.usesApiV1() == usesApiV1) rethrow;
        return await fetch(!usesApiV1);
      }
    } catch (e) {
      _logger.e('Error fetching books: $e');
      throw Exception('Failed to load books: $e');
    }
  }

  Future<List<BookViewModel>> _fetchBooksClassic({
    required int offset,
    required int limit,
    String? searchQuery,
    required String sortBy,
    required String sortOrder,
  }) async {
    final List<BookViewModel> books = [];

    final queryParams = {
      'offset': offset.toString(),
      'limit': limit.toString(),
      'sort': sortBy,
      'order': sortOrder,
    };

    if (searchQuery != null && searchQuery.isNotEmpty) {
      queryParams['search'] = searchQuery;
    }

    var response = await _apiService.getJson(
      endpoint: '/ajax/listbooks',
      authMethod: AuthMethod.cookie,
      queryParams: queryParams,
    );

    // CWA 4.x fails the paged title sort server-side ("no such column:
    // title") and answers with empty rows. Its search path sorts fine, so
    // retry with a match-all term (#207).
    if (_isSwallowedSortError(response, offset) &&
        !queryParams.containsKey('search')) {
      _logger.w('Server returned no rows for sort=$sortBy, retrying');
      response = await _apiService.getJson(
        endpoint: '/ajax/listbooks',
        authMethod: AuthMethod.cookie,
        queryParams: {...queryParams, 'search': '%'},
      );
    }

    if (response.containsKey('rows') && response['rows'] is List) {
      final List<dynamic> rows = response['rows'];
      if (rows.isEmpty) {
        _logger.i('Received empty book list');
        return books;
      }
      for (final bookData in rows) {
        try {
          final book = BookViewModel.fromJson(bookData);
          books.add(book);
        } catch (e) {
          _logger.e('Error parsing book: $e');
        }
      }
      _logger.i('Parsed ${books.length} books');
      return books;
    }
    throw Exception('Invalid response format: $response');
  }

  bool _isSwallowedSortError(Map<String, dynamic> response, int offset) {
    final rows = response['rows'];
    final total = response['total'];
    return rows is List && rows.isEmpty && total is int && offset < total;
  }

  Future<List<BookViewModel>> _fetchBooksOpds() async {
    try {
      final response = await _apiService.getXmlAsJson(
        endpoint: '',
        authMethod: AuthMethod.basic,
      );

      final List<BookViewModel> books = [];

      if (response.containsKey('feed') && response['feed'] != null) {
        final feed = response['feed'];

        if (feed.containsKey('entry')) {
          final entries = feed['entry'];

          if (entries is List) {
            for (final entry in entries) {
              final book = mapOpdsEntry(entry);
              if (book != null) books.add(book);
            }
          } else if (entries is Map) {
            final book = mapOpdsEntry(entries);
            if (book != null) books.add(book);
          }
        }
      }

      _logger.i('Parsed ${books.length} OPDS books');
      return books;
    } catch (e) {
      _logger.e('Error fetching OPDS books: $e');
      throw Exception('Failed to load OPDS books: $e');
    }
  }

  Future<List<BookViewModel>> _fetchBooksBooklore({
    required int offset,
    required int limit,
    String? searchQuery,
  }) async {
    try {
      final int page = (offset / limit).floor() + 1;

      final queryParams = {'page': page.toString(), 'size': limit.toString()};

      if (searchQuery != null && searchQuery.isNotEmpty) {
        queryParams['q'] = searchQuery;
      }

      final response = await _apiService.getXmlAsJson(
        endpoint: '/catalog',
        authMethod: AuthMethod.basic,
        queryParams: queryParams,
      );

      final List<BookViewModel> books = [];

      if (response.containsKey('feed') && response['feed'] != null) {
        final feed = response['feed'];

        if (feed.containsKey('entry')) {
          final entries = feed['entry'];

          if (entries is List) {
            for (final entry in entries) {
              final book = mapOpdsEntry(entry);
              if (book != null) books.add(book);
            }
          } else if (entries is Map) {
            final book = mapOpdsEntry(entries);
            if (book != null) books.add(book);
          }
        }
      }

      _logger.i('Parsed ${books.length} OPDS books');
      return books;
    } catch (e) {
      _logger.e('Error fetching OPDS books: $e');
      throw Exception('Failed to load OPDS books: $e');
    }
  }

  Future<List<BookViewModel>> _fetchBooksCalibre({
    required int offset,
    required int limit,
    String? searchQuery,
    String sortBy = '',
    String sortOrder = '',
  }) async {
    try {
      final libraryId = _preferences.getString('calibre_library_id');
      final librarySegment =
          (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';

      final queryParams = <String, String>{
        'num': limit.toString(),
        'offset': offset.toString(),
      };

      final sortField = _mapCalibreSortField(sortBy);
      if (sortField.isNotEmpty) {
        queryParams['sort'] = sortField;
        queryParams['sort_order'] = sortOrder == 'desc' ? 'desc' : 'asc';
      }

      if (searchQuery != null && searchQuery.isNotEmpty) {
        queryParams['query'] = searchQuery;
      }

      final searchResponse = await _apiService.getJson(
        endpoint: '/ajax/search$librarySegment',
        authMethod: AuthMethod.auto,
        queryParams: queryParams,
      );

      final bookIds =
          (searchResponse['book_ids'] as List?)
              ?.map((id) => id.toString())
              .toList() ??
          const <String>[];

      if (bookIds.isEmpty) {
        _logger.i('Calibre search returned no books');
        return [];
      }

      final booksResponse = await _apiService.getJson(
        endpoint: '/ajax/books$librarySegment',
        authMethod: AuthMethod.auto,
        queryParams: {'ids': bookIds.join(','), 'category_urls': 'false'},
      );

      final books = <BookViewModel>[];

      for (final id in bookIds) {
        final data = booksResponse[id];
        if (data is Map) {
          final book = _mapCalibreBook(
            Map<String, dynamic>.from(data),
            id,
            libraryId,
          );
          if (book != null) books.add(book);
        }
      }

      _logger.i('Parsed ${books.length} Calibre books');
      return books;
    } catch (e) {
      _logger.e('Error fetching Calibre books: $e');
      throw Exception('Failed to load Calibre books: $e');
    }
  }

  String _mapCalibreSortField(String sortBy) {
    switch (sortBy) {
      case 'title':
        return 'title';
      case 'authors':
        return 'authors';
      case 'series':
        return 'series';
      case 'added':
        return 'timestamp';
      default:
        return '';
    }
  }

  BookViewModel? _mapCalibreBook(
    Map<String, dynamic> data,
    String idString,
    String? libraryId,
  ) {
    try {
      final id = int.tryParse(idString) ?? 0;

      String joinList(dynamic value) {
        if (value is List) return value.map((e) => e.toString()).join(', ');
        return value?.toString() ?? '';
      }

      final authors = joinList(data['authors']);
      final tags =
          (data['tags'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[];
      final formats =
          (data['formats'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[];

      final seriesIndex =
          double.tryParse(data['series_index']?.toString() ?? '') ?? 0;

      final librarySegment =
          (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';
      final coverUrl =
          data['cover']?.toString().isNotEmpty == true
              ? data['cover'].toString()
              : '/get/cover/$id$librarySegment';

      return BookViewModel(
        id: id,
        uuid: data['uuid']?.toString() ?? '',
        title: data['title']?.toString() ?? 'Unknown Title',
        authors: authors.isEmpty ? 'Unknown' : authors,
        series: data['series']?.toString() ?? '',
        seriesIndex: seriesIndex,
        publishers: data['publisher']?.toString() ?? '',
        languages: joinList(data['languages']),
        pubdate: data['pubdate']?.toString() ?? '',
        data: data['comments']?.toString() ?? '',
        hasCover: true,
        coverUrl: coverUrl,
        formats: formats,
        tags: tags,
      );
    } catch (e) {
      _logger.w('Error mapping Calibre book $idString: $e');
      return null;
    }
  }

  ServerCapabilities getCapabilities() =>
      ServerCapabilities.fromServerType(_preferences.getString('server_type'));

  Map<String, String> getLibraries() {
    final raw = _preferences.getString('calibre_library_map');
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((key, value) => MapEntry(key, value.toString()));
    } catch (e) {
      _logger.w('Could not decode calibre_library_map: $e');
      return const {};
    }
  }

  String? getCurrentLibraryId() => _preferences.getString('calibre_library_id');

  Future<void> setCurrentLibraryId(String libraryId) async {
    await _preferences.setString('calibre_library_id', libraryId);
  }

  Future<bool> uploadEbook(
    File book,
    CancellationToken cancelToken, {
    String? fileName,
  }) async {
    try {
      if (_preferences.getString('server_type') == 'calibre') {
        return await _uploadEbookCalibre(book, fileName: fileName);
      }

      final result = await _apiService.uploadFile(
        file: book,
        endpoint: '/upload',
        fileName: fileName,
        cancelToken: cancelToken,
        timeoutSeconds: 60,
      );

      if (result['cancelled'] == true) {
        _logger.i('Upload was cancelled');
        return false;
      }

      if (result['success'] == true) {
        return true;
      } else {
        _logger.e('Upload failed: ${result['error']}');
        throw Exception(result['error']);
      }
    } catch (e) {
      _logger.e('Error uploading book: $e');
      if (!cancelToken.isCancelled) {
        throw Exception('Upload error: $e');
      }
      return false;
    }
  }

  Future<bool> _uploadEbookCalibre(File book, {String? fileName}) async {
    final libraryId = _preferences.getString('calibre_library_id');
    final librarySegment =
        (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';

    final jobId = DateTime.now().millisecondsSinceEpoch.toString();
    final bytes = await book.readAsBytes();

    final rawName =
        (fileName != null && fileName.trim().isNotEmpty)
            ? fileName.trim()
            : book.path.split('/').last.split('\\').last;
    final filename = UploadFileName.resolve(rawName, head: bytes);
    if (!UploadFileName.hasExtension(filename)) {
      throw Exception('The file needs an extension to upload to Calibre.');
    }

    final response = await _apiService.post(
      endpoint:
          '/cdb/add-book/$jobId/y/${Uri.encodeComponent(filename)}$librarySegment',
      authMethod: AuthMethod.auto,
      contentType: 'application/octet-stream',
      body: bytes,
    );

    if (response.statusCode == 200) {
      _logger.i('Calibre add-book succeeded for "$filename"');
      return true;
    }
    if (response.statusCode == 403) {
      throw Exception(
        'The Calibre server does not allow adding books (read-only mode or a '
        'user without write permission).',
      );
    }
    throw Exception('Upload failed (${response.statusCode})');
  }

  Future<int> getColumnCount() async {
    return _preferences.getInt('grid_column_count') ?? 0;
  }

  Future<void> setColumnCount(int count) async {
    if (count < 0) count = 0;
    if (count > 5) count = 5;
    await _preferences.setInt('grid_column_count', count);
  }

  Future<bool> getIsListView() async {
    return _preferences.getBool('is_list_view') ?? false;
  }

  Future<void> setIsListView(bool isList) async {
    await _preferences.setBool('is_list_view', isList);
  }

  // 'series:folders' stands for the series folder view.
  String? getSortOption() => _preferences.getString('book_view_sort');

  Future<void> setSortOption(String option) =>
      _preferences.setString('book_view_sort', option);

  bool getShowCoverDetails() {
    return _preferences.getBool('grid_show_cover_details') ?? true;
  }

  Future<void> setShowCoverDetails(bool show) async {
    await _preferences.setBool('grid_show_cover_details', show);
  }

  bool getIsOpds() {
    return _preferences.getString('server_type') == 'opds' ||
        _preferences.getString('server_type') == 'grimmory' ||
        _preferences.getString('server_type') == 'booklore';
  }
}
