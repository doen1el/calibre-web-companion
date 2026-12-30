import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:calibre_web_companion/core/exceptions/ereader_send_exception.dart';
import 'package:calibre_web_companion/core/services/api_service.dart';
import 'package:calibre_web_companion/core/services/cwa_api_v1.dart';
import 'package:calibre_web_companion/core/services/tag_service.dart';
import 'package:calibre_web_companion/core/utils/book_drop.dart';
import 'package:calibre_web_companion/core/utils/book_mime_types.dart';
import 'package:calibre_web_companion/core/utils/document_bytes.dart';
import 'package:calibre_web_companion/core/utils/file_name_utils.dart';
import 'package:calibre_web_companion/core/utils/pubdate.dart';
import 'package:calibre_web_companion/core/utils/saf_file_copy.dart';
import 'package:calibre_web_companion/core/utils/saf_folder_index.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/models/custom_column_model.dart';
import 'package:calibre_web_companion/features/book_details/data/models/ereader_send_options.dart';
import 'package:calibre_web_companion/features/book_details/data/models/metadata_models.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/reader/data/internal_reader_formats.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_file_name_options.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_path_template.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_schema.dart';
import 'package:docman/docman.dart';
import 'package:get_it/get_it.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:http/http.dart';
import 'package:logger/logger.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class BookDetailsRemoteDatasource {
  final ApiService apiService;
  final Logger logger;
  final TagService tagService;

  BookDetailsRemoteDatasource({
    required this.apiService,
    required this.logger,
    required this.tagService,
  });

  CwaApiV1 get _apiV1 => CwaApiV1(api: apiService, logger: logger);

  Future<BookDetailsModel> fetchBookDetails(
    BookViewModel bookListModel,
    String bookUuid, {
    bool withCustomColumns = true,
  }) async {
    try {
      final prefs = GetIt.instance<SharedPreferences>();
      final serverType = prefs.getString('server_type');
      final isOpds =
          serverType == 'opds' ||
          serverType == 'grimmory' ||
          serverType == 'booklore';

      if (serverType == 'calibre') {
        return await _fetchCalibreBookDetails(bookListModel, prefs);
      }

      if (isOpds) {
        String comments = bookListModel.data;

        if (comments.isNotEmpty) {
          comments = _removeHtmlTags(comments);
        }

        return BookDetailsModel(
          id: bookListModel.id,
          uuid: bookListModel.uuid,
          title: bookListModel.title,
          authors: bookListModel.authors,
          cover: bookListModel.coverUrl ?? '',
          formats:
              bookListModel.formats.isNotEmpty
                  ? bookListModel.formats
                  : const ['epub'],
          comments: comments,
          tags: bookListModel.tags,
          coverUrl: bookListModel.coverUrl,
          series: bookListModel.series,
          seriesIndex: bookListModel.seriesIndex,
          pubdate: bookListModel.pubdate,
          downloadLinks: bookListModel.downloadLinks,
        );
      }

      if (!tagService.isInitialized) {
        await tagService.initialize();
      }

      if (await apiService.usesApiV1()) {
        return await _fetchApiV1BookDetails(bookListModel, bookUuid);
      }

      // Custom columns are only in the detail page HTML, so load it alongside.
      // Shelf books arrive with id 0; their id is only known from the ajax
      // payload, so the detail page has to wait for it.
      final earlyCustomColumns =
          withCustomColumns && bookListModel.id > 0
              ? _fetchCalibreWebCustomColumns(bookListModel.id)
              : null;

      final response = await apiService.getJson(
        endpoint: '/ajax/book/$bookUuid',
        authMethod: AuthMethod.auto,
      );

      final details = BookDetailsModel.fromBookListModel(
        bookListModel,
        response,
        tagService,
      );
      if (earlyCustomColumns != null) {
        return details.copyWith(customColumns: await earlyCustomColumns);
      }
      if (!withCustomColumns || details.id <= 0) return details;
      return details.copyWith(
        customColumns: await _fetchCalibreWebCustomColumns(details.id),
      );
    } catch (e) {
      logger.e('Error fetching book details: $e');
      throw Exception('Failed to fetch book details: $e');
    }
  }

  Future<BookDetailsModel> _fetchApiV1BookDetails(
    BookViewModel bookListModel,
    String bookUuid,
  ) async {
    var id =
        bookListModel.id > 0
            ? bookListModel.id
            : CwaApiV1.idFromFallbackUuid(bookUuid) ?? 0;
    if (id <= 0) {
      final book = await apiService.getJson(
        endpoint: '/ajax/book/$bookUuid',
        authMethod: AuthMethod.auto,
      );
      id = int.parse(book['application_id'].toString());
    }

    final detail = await _apiV1.fetchBook(id);
    final uuid =
        bookUuid.isNotEmpty
            ? bookUuid
            : await _apiV1.resolveUuid(id, detail['title']?.toString() ?? '');

    return BookDetailsModel.fromBookListModel(
      bookListModel.copyWith(
        id: id,
        uuid: uuid,
        readStatus: detail['read'] == true,
        isArchived: detail['archived'] == true,
        hasCover: detail['cover_url'] != null,
      ),
      CwaApiV1.toAjaxBook(detail),
      tagService,
      customColumns: CwaApiV1.customColumns(detail),
    ).copyWith(coverUrl: _apiV1.coverPath(detail['cover_url']?.toString()));
  }

  String _removeHtmlTags(String htmlString) {
    final RegExp exp = RegExp(r'<[^>]*>', multiLine: true, caseSensitive: true);
    String parsedString = htmlString.replaceAll(exp, '');

    parsedString = parsedString
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");

    return parsedString.trim();
  }

  Future<BookDetailsModel> _fetchCalibreBookDetails(
    BookViewModel bookListModel,
    SharedPreferences prefs,
  ) async {
    final libraryId = prefs.getString('calibre_library_id');
    final librarySegment =
        (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';

    Map<String, dynamic> data = const {};
    try {
      data = await apiService.getJson(
        endpoint: '/ajax/book/${bookListModel.id}$librarySegment',
        authMethod: AuthMethod.auto,
      );
    } catch (e) {
      logger.w(
        'Calibre book detail fetch failed, falling back to list data: $e',
      );
    }

    return _mapCalibreBookDetails(bookListModel, data, librarySegment);
  }

  /// Details of many books in one request, by book id. Empty on servers that
  /// have no such request; books can also be missing from the result.
  Future<Map<int, BookDetailsModel>> fetchBookDetailsBatch(
    List<BookViewModel> books,
  ) async {
    final prefs = GetIt.instance<SharedPreferences>();
    if (prefs.getString('server_type') != 'calibre') return const {};

    final libraryId = prefs.getString('calibre_library_id');
    final librarySegment =
        (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';
    final data = await apiService.getJson(
      endpoint: '/ajax/books$librarySegment',
      authMethod: AuthMethod.auto,
      queryParams: {
        'ids': books.map((book) => book.id).join(','),
        'category_urls': 'false',
      },
    );
    return {
      for (final book in books)
        if (data['${book.id}'] case final Map<String, dynamic> details)
          book.id: _mapCalibreBookDetails(book, details, librarySegment),
    };
  }

  BookDetailsModel _mapCalibreBookDetails(
    BookViewModel bookListModel,
    Map<String, dynamic> data,
    String librarySegment,
  ) {
    String joinList(dynamic value, String fallback) {
      if (value is List) return value.map((e) => e.toString()).join(', ');
      final str = value?.toString();
      return (str == null || str.isEmpty) ? fallback : str;
    }

    final formats =
        (data['formats'] as List?)?.map((e) => e.toString()).toList() ??
        (bookListModel.formats.isNotEmpty
            ? bookListModel.formats
            : const ['EPUB']);

    final tags =
        (data['tags'] as List?)?.map((e) => e.toString()).toList() ??
        bookListModel.tags;

    final seriesIndex =
        double.tryParse(data['series_index']?.toString() ?? '') ??
        bookListModel.seriesIndex;

    final rating = double.tryParse(data['rating']?.toString() ?? '') ?? 0.0;

    final coverUrl =
        data['cover']?.toString().isNotEmpty == true
            ? data['cover'].toString()
            : (bookListModel.coverUrl ??
                '/get/cover/${bookListModel.id}$librarySegment');

    final rawComments =
        data['comments']?.toString() ??
        (bookListModel.data.isNotEmpty ? bookListModel.data : '');

    return BookDetailsModel(
      id: bookListModel.id,
      uuid: data['uuid']?.toString() ?? bookListModel.uuid,
      title: data['title']?.toString() ?? bookListModel.title,
      authors: joinList(data['authors'], bookListModel.authors),
      authorList:
          data['authors'] is List
              ? (data['authors'] as List)
                  .map((e) => e.toString().trim())
                  .where((e) => e.isNotEmpty)
                  .toList()
              : const [],
      cover: coverUrl,
      coverUrl: coverUrl,
      hasCover: true,
      formats: formats,
      series: data['series']?.toString() ?? bookListModel.series,
      seriesIndex: seriesIndex,
      publishers: data['publisher']?.toString() ?? bookListModel.publishers,
      languages: joinList(data['languages'], bookListModel.languages),
      pubdate: data['pubdate']?.toString() ?? bookListModel.pubdate,
      rating: rating,
      comments: _removeHtmlTags(rawComments),
      tags: tags,
      tagModels: tagService.convertTagsToModels(tags),
      customColumns: parseCalibreUserMetadata(data['user_metadata']),
    );
  }

  Future<bool> toggleReadStatus(int bookId) async {
    try {
      logger.i('Toggling read status for book: $bookId');

      if (await apiService.usesApiV1()) {
        await _apiV1.toggleRead(bookId);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/ajax/toggleread/$bookId',
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/me',
      );

      if (response.statusCode == 200) {
        logger.i('Successfully toggled read status');
        return true;
      } else {
        logger.e('Failed to toggle read status: ${response.statusCode}');
        throw Exception(
          'Failed to toggle read status (${response.statusCode})',
        );
      }
    } catch (e) {
      logger.e('Error toggling read status: $e');
      throw Exception('Error toggling read status: $e');
    }
  }

  Future<bool> toggleArchiveStatus(int bookId) async {
    try {
      logger.i('Toggling archive status for book: $bookId');

      if (await apiService.usesApiV1()) {
        await _apiV1.toggleArchived(bookId);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/ajax/togglearchived/$bookId',
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/me',
      );

      if (response.statusCode == 200) {
        logger.i('Successfully toggled archive status');
        return true;
      } else {
        logger.e('Failed to toggle archive status: ${response.statusCode}');
        throw Exception(
          'Failed to toggle archive status (${response.statusCode})',
        );
      }
    } catch (e) {
      logger.e('Error toggling archive status: $e');
      throw Exception('Error toggling archive status: $e');
    }
  }

  Future<bool> deleteBook(int bookId) async {
    try {
      logger.i('Deleting book: $bookId');

      final prefs = GetIt.instance<SharedPreferences>();
      if (prefs.getString('server_type') == 'calibre') {
        final libraryId = prefs.getString('calibre_library_id');
        final librarySegment =
            (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';

        final response = await apiService.post(
          endpoint: '/cdb/delete-books/$bookId$librarySegment',
          authMethod: AuthMethod.auto,
        );

        if (response.statusCode == 200) {
          logger.i('Successfully deleted book (Calibre)');
          return true;
        }
        if (response.statusCode == 403) {
          throw Exception(
            'The Calibre server does not allow deleting (read-only mode or a '
            'user without write permission).',
          );
        }
        logger.e('Failed to delete book (Calibre): ${response.statusCode}');
        throw Exception('Failed to delete book (${response.statusCode})');
      }

      if (await apiService.usesApiV1()) {
        await _apiV1.deleteBook(bookId);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/delete/$bookId',
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/book/$bookId',
      );

      if (response.statusCode == 200 || response.statusCode == 302) {
        logger.i('Successfully deleted book');
        return true;
      } else {
        logger.e('Failed to delete book: ${response.statusCode}');
        throw Exception('Failed to delete book (${response.statusCode})');
      }
    } catch (e) {
      logger.e('Error deleting book: $e');
      throw Exception('Error deleting book: $e');
    }
  }

  Future<String> downloadBook(
    BookDetailsModel book,
    DocumentFile selectedDirectory,
    DownloadSchema schema, {
    required String pathTemplate,
    String format = 'epub',
    Function(int)? progressCallback,
    SafFolderIndex? folderIndex,
  }) async {
    return downloadBookToPath(
      book: book,
      selectedDirectory: selectedDirectory,
      schema: schema,
      pathTemplate: pathTemplate,
      format: format,
      progressCallback: progressCallback,
      folderIndex: folderIndex,
    );
  }

  Future<void> openInBrowser(BookDetailsModel book) async {
    try {
      final baseUrl = apiService.getBaseUrl();

      if (baseUrl.isEmpty) {
        logger.w('No server URL found');
        throw Exception('Server URL missing');
      }

      final Uri url = Uri.parse('$baseUrl/book/${book.id}');

      if (!await launchUrl(url)) {
        throw Exception('Could not launch $url');
      }

      logger.i('Opened book in browser: $url');
    } catch (e) {
      logger.e('Error opening book in browser: $e');
      throw Exception('Error opening book in browser: $e');
    }
  }

  /// [downloadUrl] is the book's own acquisition link from a generic OPDS
  /// feed; without it the URL is built from the server type.
  Future<StreamedResponse> getDownloadStream(
    String bookId,
    String format, {
    String? downloadUrl,
  }) async {
    try {
      logger.i('Getting download stream for book: $bookId, Format: $format');

      final prefs = GetIt.instance<SharedPreferences>();
      final serverType = prefs.getString('server_type');
      final isOpds =
          serverType == 'opds' ||
          serverType == 'grimmory' ||
          serverType == 'booklore';

      String endpoint;
      AuthMethod authMethod;

      if (serverType == 'calibre') {
        final libraryId = prefs.getString('calibre_library_id');
        final librarySegment =
            (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';
        endpoint = '/get/${format.toUpperCase()}/$bookId$librarySegment';
        authMethod = AuthMethod.auto;
      } else if (isOpds && downloadUrl != null) {
        endpoint = downloadUrl;
        authMethod = AuthMethod.basic;
      } else if (isOpds) {
        endpoint = '/$bookId/download';
        authMethod = AuthMethod.basic;
      } else {
        final lowerFormat = format.toLowerCase();
        endpoint = '/download/$bookId/$lowerFormat/$bookId.$lowerFormat';
        authMethod = AuthMethod.cookie;
      }

      final response = await apiService.getStream(
        endpoint: endpoint,
        authMethod: authMethod,
        expectFile:
            !const {'html', 'htm', 'xhtml'}.contains(format.toLowerCase()),
      );

      if (response.statusCode == 200) {
        logger.i('Successfully got download stream');
        return response;
      } else {
        logger.e('Failed to get download stream: ${response.statusCode}');
        throw Exception(
          'Failed to get download stream (${response.statusCode})',
        );
      }
    } catch (e) {
      logger.e('Error getting download stream: $e');
      throw Exception('Error getting download stream: $e');
    }
  }

  Future<List<MetadataProvider>> getMetadataProviders() async {
    try {
      if (await apiService.usesApiV1()) {
        return await _apiV1.metadataProviders();
      }

      final response = await apiService.get(
        endpoint: '/metadata/provider',
        authMethod: AuthMethod.cookie,
      );

      if (response.statusCode == 200) {
        logger.i(response.body);
        final dynamic decoded = json.decode(response.body);
        logger.i('Decoded metadata providers: $decoded');
        if (decoded is List) {
          return decoded.map((e) => MetadataProvider.fromJson(e)).toList();
        }
      }
      return [];
    } catch (e) {
      logger.e('Error fetching metadata providers: $e');
      return [];
    }
  }

  Future<MetadataSearchResponse> searchMetadata(
    String query,
    List<String> activeProviderIds,
  ) async {
    try {
      if (await apiService.usesApiV1()) {
        return await _apiV1.searchMetadata(query, activeProviderIds);
      }

      // Calibre-Web-NextGen honours the `providers` allowlist; stock
      // Calibre-Web ignores it and uses the per-user provider toggles.
      final body = {
        'query': query,
        if (activeProviderIds.isNotEmpty)
          'providers': activeProviderIds.join(','),
      };

      final response = await apiService.post(
        endpoint: '/metadata/search',
        body: body,
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/me',
        csrfOnlyInHeader: true,
        contentType: 'application/x-www-form-urlencoded',
      );

      logger.i(response.body);

      if (response.statusCode == 200) {
        logger.i(response.body);
        return MetadataSearchResponse.fromDecoded(json.decode(response.body));
      }

      logger.w('Search failed with status: ${response.statusCode}');
      return const MetadataSearchResponse(results: []);
    } catch (e) {
      logger.e('Error searching metadata: $e');
      throw Exception('Search failed: $e');
    }
  }

  Future<bool> updateBookMetadata(
    String bookId, {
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
    try {
      final prefs = GetIt.instance<SharedPreferences>();
      if (prefs.getString('server_type') == 'calibre') {
        return await _updateCalibreMetadata(
          bookId,
          prefs,
          title: title,
          authors: authors,
          comments: comments,
          tags: tags,
          series: series,
          seriesIndex: seriesIndex,
          pubdate: pubdate,
          publisher: publisher,
          languages: languages,
          rating: rating,
          coverImageBytes: coverImageBytes,
        );
      }

      if (await apiService.usesApiV1()) {
        await _apiV1.updateBook(
          int.parse(bookId),
          title: title,
          authors: authors,
          comments: comments,
          tags: tags,
          series: series,
          seriesIndex: seriesIndex,
          pubdate: pubdate,
          publisher: publisher,
          languages: languages,
          rating: rating,
          coverImageBytes: coverImageBytes,
          coverFileName: coverFileName,
          coverUrl: coverUrl,
        );
        return true;
      }

      final body = {
        'title': title,
        'authors': authors,
        'comments': comments,
        'tags': tags,
        'series': series,
        'series_index': seriesIndex,
        'pubdate': pubdate,
        'publisher': publisher,
        'languages': languages,
        'cover_url': coverUrl ?? '',
        'rating': rating.toString(),
        'detail_view': 'on',
      };

      http.MultipartFile multipartFile;

      if (coverImageBytes != null && coverFileName != null) {
        logger.i('Updating book metadata with cover for book: $bookId');
        multipartFile = http.MultipartFile.fromBytes(
          'btn-upload-cover',
          coverImageBytes,
          filename: coverFileName,
          contentType: MediaType('image', 'jpeg'),
        );
      } else {
        logger.i(
          'Updating book metadata (forcing multipart) for book: $bookId',
        );
        multipartFile = http.MultipartFile.fromBytes(
          'btn-upload-cover',
          [],
          filename: '',
          contentType: MediaType('application', 'octet-stream'),
        );
      }

      final response = await apiService.post(
        endpoint: '/admin/book/$bookId',
        body: body,
        authMethod: AuthMethod.cookie,
        files: [multipartFile],
        useCsrf: true,
        csrfTokenUrl: '/me',
      );

      if (response.statusCode == 302) {
        logger.i('Successfully updated book metadata');
        return true;
      } else {
        logger.e(
          'Failed to update book metadata: ${response.statusCode} - ${response.body}',
        );
        return false;
      }
    } catch (e) {
      logger.e('Error updating book metadata: $e');
      throw Exception('Failed to update book metadata: $e');
    }
  }

  Future<bool> _updateCalibreMetadata(
    String bookId,
    SharedPreferences prefs, {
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
  }) async {
    final libraryId = prefs.getString('calibre_library_id');
    final librarySegment =
        (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';

    List<String> splitList(String value) =>
        value
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();

    final changes = <String, dynamic>{
      'title': title,
      'authors': splitList(authors),
      'tags': splitList(tags),
      'comments': comments,
      'publisher': publisher,
      'rating': (rating * 2).round(),
    };

    if (series.trim().isNotEmpty) {
      changes['series'] = series.trim();
      final idx = double.tryParse(seriesIndex.trim().replaceAll(',', '.'));
      if (idx != null) changes['series_index'] = idx;
    } else {
      changes['series'] = null;
    }

    if (pubdate.trim().isNotEmpty) {
      changes['pubdate'] = pubdate.trim();
    }

    if (coverImageBytes != null && coverImageBytes.isNotEmpty) {
      changes['cover'] = base64Encode(coverImageBytes);
    }

    final id = int.tryParse(bookId) ?? 0;

    final response = await apiService.post(
      endpoint: '/cdb/set-fields/$bookId$librarySegment',
      authMethod: AuthMethod.auto,
      contentType: 'application/json',
      body: {
        'changes': changes,
        'loaded_book_ids': [id],
      },
    );

    if (response.statusCode == 200) {
      logger.i('Calibre metadata updated for book $bookId');
      return true;
    }
    if (response.statusCode == 403) {
      throw Exception(
        'The Calibre server does not allow changes (read-only mode or a user '
        'without write permission).',
      );
    }
    logger.e(
      'Calibre set-fields failed: ${response.statusCode} - ${response.body}',
    );
    throw Exception('Failed to update metadata (${response.statusCode})');
  }

  // Downloads from before #223 were saved with '_' instead of spaces and
  // brackets; rename them so KOReader's filename sync matches again.
  Future<String?> _renameLegacyDownload(
    SafFolderIndex folders,
    DocumentFile directory,
    String legacyName,
    String fileName,
  ) async {
    if (legacyName == fileName) return null;
    final entry = await folders.find(directory, legacyName);
    if (entry == null || entry.isDirectory) return null;
    final legacyFile = await DocumentFile.fromUri(entry.uri);
    if (legacyFile == null) return null;

    final renamed = await renameSafDocument(legacyFile, fileName);
    if (renamed == null) {
      logger.w('Could not rename "$legacyName" to "$fileName"');
      return null;
    }
    logger.i('Renamed "$legacyName" to "$fileName"');
    return renamed;
  }

  String? _serverFileName(
    StreamedResponse response,
    String format,
    DownloadFileNameOptions options,
  ) {
    final name = fileNameFromContentDisposition(
      response.headers['content-disposition'],
    );
    if (name == null) return null;
    var baseName = stripBookExtension(name, format);
    if (options.asciiFileName) baseName = transliterateToAscii(baseName);
    baseName = DownloadPathTemplate.sanitizeFileName(baseName);
    return baseName.isEmpty ? null : '$baseName.$format';
  }

  Future<DocumentFile> _getOrCreateDirectory(
    SafFolderIndex folders,
    DocumentFile parent,
    String name,
  ) async {
    final directory = await folders.directory(parent, name);
    if (directory == null) {
      logger.w('Could not create directory "$name", using ${parent.uri}');
      return parent;
    }
    return directory;
  }

  Future<Map<String, String>> _fetchCustomColumns(BookDetailsModel book) async {
    final prefs = GetIt.instance<SharedPreferences>();
    final serverType = prefs.getString('server_type');

    List<CustomColumnModel> columns = const [];
    try {
      if (serverType == 'calibre') {
        columns =
            book.customColumns.isNotEmpty
                ? book.customColumns
                : await _fetchCalibreCustomColumns(book, prefs);
      } else if (serverType == null || serverType == 'calibreWeb') {
        columns =
            book.customColumns.isNotEmpty
                ? book.customColumns
                : await _fetchCalibreWebCustomColumns(book.id);
      }
    } catch (e) {
      logger.w('Could not resolve custom columns for book ${book.id}: $e');
    }
    return customColumnTemplateValues(columns);
  }

  static Map<String, String> customColumnTemplateValues(
    List<CustomColumnModel> columns,
  ) {
    return {
      for (final column in columns)
        if (column.value.isNotEmpty) column.key: column.value,
    };
  }

  Future<List<CustomColumnModel>> _fetchCalibreCustomColumns(
    BookDetailsModel book,
    SharedPreferences prefs,
  ) async {
    final libraryId = prefs.getString('calibre_library_id');
    final librarySegment =
        (libraryId != null && libraryId.isNotEmpty) ? '/$libraryId' : '';

    final data = await apiService.getJson(
      endpoint: '/ajax/book/${book.id}$librarySegment',
      authMethod: AuthMethod.auto,
    );
    return parseCalibreUserMetadata(data['user_metadata']);
  }

  static List<CustomColumnModel> parseCalibreUserMetadata(dynamic metadata) {
    if (metadata is! Map) return const [];

    final columns = <CustomColumnModel>[];
    metadata.forEach((key, meta) {
      final label = key.toString();
      if (!label.startsWith('#') || meta is! Map) return;

      final value = meta['#value#'];
      if (value == null) return;

      final name = meta['name']?.toString() ?? label.substring(1);
      final field = DownloadPathTemplate.normalizeCustomField(label);

      if (value is bool) {
        columns.add(
          CustomColumnModel(key: field, name: name, boolValue: value),
        );
        return;
      }

      final text = switch (meta['datatype']) {
        // calibre stores ratings as 0-10 half stars
        'rating' when value is num => _formatNumber(value / 2),
        'datetime' => _formatCalibreDate(value.toString()),
        'comments' => html_parser.parse(value.toString()).body?.text.trim(),
        'series' when meta['#extra#'] != null =>
          '$value [${_formatNumber(meta['#extra#'])}]',
        _ =>
          value is List
              ? value.map((e) => e.toString()).join(', ')
              : value.toString(),
      };
      if (text == null || text.isEmpty || text == 'null') return;

      columns.add(CustomColumnModel(key: field, name: name, value: text));
    });

    columns.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return columns;
  }

  static String _formatNumber(dynamic value) {
    final number = value is num ? value : num.tryParse(value.toString());
    if (number == null) return value.toString();
    return number == number.roundToDouble()
        ? number.toInt().toString()
        : number.toString();
  }

  static String? _formatCalibreDate(String value) {
    final date = parsePubdate(value);
    if (date == null) return null;
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  Future<List<CustomColumnModel>> _fetchCalibreWebCustomColumns(
    int bookId,
  ) async {
    try {
      if (await apiService.usesApiV1()) {
        return CwaApiV1.customColumns(await _apiV1.fetchBook(bookId));
      }

      final response = await apiService.get(
        endpoint: '/book/$bookId',
        authMethod: AuthMethod.auto,
        extraHeaders: ApiService.browserAcceptHeaders,
      );

      if (response.statusCode != 200) {
        logger.w('Book detail page returned ${response.statusCode}');
        return const [];
      }
      return parseCustomColumnsFromDetailPage(response.body);
    } catch (e) {
      logger.w('Could not load custom columns for book $bookId: $e');
      return const [];
    }
  }

  static List<CustomColumnModel> parseCustomColumnsFromDetailPage(String html) {
    final document = html_parser.parse(html);
    final columns = <CustomColumnModel>[];

    for (final element in document.querySelectorAll('.real_custom_columns')) {
      final text = element.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final separator = text.indexOf(':');
      if (separator <= 0) continue;

      final name = text.substring(0, separator).trim();
      final value = text.substring(separator + 1).trim();
      if (name.isEmpty) continue;

      final field = DownloadPathTemplate.normalizeCustomField(name);
      if (value.isNotEmpty) {
        columns.add(CustomColumnModel(key: field, name: name, value: value));
      } else if (element.querySelector('.glyphicon-ok') != null) {
        columns.add(CustomColumnModel(key: field, name: name, boolValue: true));
      } else if (element.querySelector('.glyphicon-remove') != null) {
        columns.add(
          CustomColumnModel(key: field, name: name, boolValue: false),
        );
      }
    }
    return columns;
  }

  Map<String, String> _pathTemplateValues(
    BookDetailsModel book,
    String format, {
    Map<String, String> customColumns = const {},
  }) {
    return {
      ...customColumns,
      DownloadPathToken.title.key: book.title,
      DownloadPathToken.author.key: book.authors,
      DownloadPathToken.firstAuthor.key:
          book.authorList.isNotEmpty
              ? book.authorList.first
              : book.authors.split('&').first.trim(),
      DownloadPathToken.authorSort.key:
          book.authorSort.isNotEmpty ? book.authorSort : book.authors,
      DownloadPathToken.series.key: book.series,
      DownloadPathToken.seriesIndex.key:
          book.series.isEmpty
              ? ''
              : DownloadPathTemplate.formatSeriesIndex(book.seriesIndex),
      DownloadPathToken.publisher.key: book.publishers,
      DownloadPathToken.year.key: DownloadPathTemplate.yearFromPubdate(
        book.pubdate,
      ),
      DownloadPathToken.language.key: book.languages,
      DownloadPathToken.format.key: format,
      DownloadPathToken.id.key: book.id.toString(),
    };
  }

  Future<String> downloadBookToPath({
    required BookDetailsModel book,
    required DocumentFile selectedDirectory,
    required DownloadSchema schema,
    required String pathTemplate,
    String format = 'epub',
    Function(int)? progressCallback,
    bool reuseExistingFile = true,
    bool deleteOnError = true,
    SafFolderIndex? folderIndex,
  }) async {
    final folders = folderIndex ?? SafFolderIndex();
    try {
      logger.i(
        'Downloading book: ${book.title}, Format: $format, Schema: $schema, Directory: $selectedDirectory',
      );
      final safeTitle = book.title.replaceAll(RegExp(r'[\\/:*?"<>|.]'), '');
      final safeAuthor = book.authors.replaceAll(RegExp(r'[\\/:*?"<>|]'), '');
      final safeAuthorSort = book.authorSort.replaceAll(
        RegExp(r'[\\/:*?"<>|]'),
        '',
      );

      final prefs = GetIt.instance<SharedPreferences>();
      final nameOptions = DownloadFileNameOptions.fromPrefs(prefs);
      String toFileName(String value) =>
          nameOptions.asciiFileName ? transliterateToAscii(value) : value;

      String fileName = '${toFileName(safeTitle)}.$format';
      String legacyBaseName = safeTitle;

      DocumentFile targetDir = selectedDirectory;
      String? safeSeries;

      if (book.series.isNotEmpty) {
        safeSeries = book.series.replaceAll(RegExp(r'[\\/:*?"<>|]'), '');
      }

      switch (schema) {
        case DownloadSchema.flat:
          break;
        case DownloadSchema.authorOnly:
          targetDir = await _getOrCreateDirectory(
            folders,
            selectedDirectory,
            safeAuthor,
          );
        case DownloadSchema.authorBook:
          final authorDir = await _getOrCreateDirectory(
            folders,
            selectedDirectory,
            safeAuthor,
          );
          targetDir = await _getOrCreateDirectory(
            folders,
            authorDir,
            safeTitle,
          );
        case DownloadSchema.authorSeriesBook:
          final authorDir = await _getOrCreateDirectory(
            folders,
            selectedDirectory,
            safeAuthor,
          );
          if (safeSeries != null && safeSeries.isNotEmpty) {
            final seriesDir = await _getOrCreateDirectory(
              folders,
              authorDir,
              safeSeries,
            );
            targetDir = await _getOrCreateDirectory(
              folders,
              seriesDir,
              safeTitle,
            );
          } else {
            targetDir = await _getOrCreateDirectory(
              folders,
              authorDir,
              safeTitle,
            );
          }
        case DownloadSchema.authorSortOnly:
          targetDir = await _getOrCreateDirectory(
            folders,
            selectedDirectory,
            safeAuthorSort,
          );
        case DownloadSchema.authorSortBook:
          final authorDir = await _getOrCreateDirectory(
            folders,
            selectedDirectory,
            safeAuthorSort,
          );
          targetDir = await _getOrCreateDirectory(
            folders,
            authorDir,
            safeTitle,
          );
        case DownloadSchema.authorSortSeriesBook:
          final authorDir = await _getOrCreateDirectory(
            folders,
            selectedDirectory,
            safeAuthorSort,
          );
          if (safeSeries != null && safeSeries.isNotEmpty) {
            final seriesDir = await _getOrCreateDirectory(
              folders,
              authorDir,
              safeSeries,
            );
            targetDir = await _getOrCreateDirectory(
              folders,
              seriesDir,
              safeTitle,
            );
          } else {
            targetDir = await _getOrCreateDirectory(
              folders,
              authorDir,
              safeTitle,
            );
          }
        case DownloadSchema.seriesOnly:
          if (safeSeries != null && safeSeries.isNotEmpty) {
            targetDir = await _getOrCreateDirectory(
              folders,
              selectedDirectory,
              safeSeries,
            );
          }
        case DownloadSchema.custom:
          final requestedColumns = DownloadPathTemplate.customColumnFields(
            pathTemplate,
          );
          final customColumns =
              requestedColumns.isEmpty
                  ? const <String, String>{}
                  : await _fetchCustomColumns(book);

          final missingColumns = requestedColumns.difference(
            customColumns.keys.toSet(),
          );
          if (missingColumns.isNotEmpty) {
            logger.w(
              'Custom columns without a value for "${book.title}": '
              '${missingColumns.join(', ')}',
            );
          }

          final segments = DownloadPathTemplate.resolve(
            pathTemplate,
            _pathTemplateValues(book, format, customColumns: customColumns),
            fallbackName: book.title,
          );
          for (final folder in segments.take(segments.length - 1)) {
            targetDir = await _getOrCreateDirectory(folders, targetDir, folder);
          }
          final baseName = DownloadPathTemplate.sanitizeFileName(
            toFileName(segments.last),
          );
          fileName = '${baseName.isEmpty ? 'book' : baseName}.$format';
          final legacyBase = DownloadPathTemplate.legacySanitizeFileName(
            segments.last,
          );
          legacyBaseName = legacyBase.isEmpty ? 'book' : legacyBase;
      }

      final bookId = book.id.toString();
      if (nameOptions.useServerFileName) {
        final remembered = DownloadFileNameOptions.rememberedServerName(
          prefs,
          bookId,
          format,
        );
        if (remembered != null) fileName = remembered;
      }

      final existingFile = await folders.find(targetDir, fileName);

      if (reuseExistingFile &&
          existingFile != null &&
          !existingFile.isDirectory) {
        logger.w('File already exists: $fileName');
        return existingFile.uri;
      }

      if (reuseExistingFile && !nameOptions.useServerFileName) {
        final renamed = await _renameLegacyDownload(
          folders,
          targetDir,
          '${DownloadPathTemplate.legacyDocmanName(legacyBaseName)}.$format',
          fileName,
        );
        if (renamed != null) return renamed;
      }

      final response = await getDownloadStream(
        bookId,
        format,
        downloadUrl: book.downloadLinks[format.toLowerCase()],
      );

      if (nameOptions.useServerFileName) {
        final serverName = _serverFileName(response, format, nameOptions);
        if (serverName == null) {
          logger.w('Server sent no file name, using the download scheme');
        } else if (serverName != fileName) {
          fileName = serverName;
          await DownloadFileNameOptions.rememberServerName(
            prefs,
            bookId,
            format,
            fileName,
          );
          final existing = await folders.find(targetDir, fileName);
          if (reuseExistingFile && existing != null && !existing.isDirectory) {
            logger.w('File already exists: $fileName');
            await response.stream.listen(null).cancel();
            return existing.uri;
          }
        }
      }
      final contentLength = response.contentLength ?? -1;

      logger.i(
        'Download response status: ${response.statusCode}, Content length: $contentLength',
      );

      // Spool to a temp file and let docman copy it natively: buffering the
      // whole book in Dart and passing it over the platform channel OOMs on
      // large books (#210).
      final tempDir = await Directory(
        '${(await getTemporaryDirectory()).path}/downloads',
      ).create(recursive: true);
      final tempFile = File(
        '${tempDir.path}/${DateTime.now().microsecondsSinceEpoch}-$bookId.$format',
      );

      final String? createdUri;
      final int receivedBytes;
      try {
        receivedBytes = await _writeStreamToFile(
          response,
          tempFile,
          progressCallback,
        );
        createdUri = await copyFileToSafDirectory(
          tempFile,
          targetDir,
          fileName,
        );
      } finally {
        if (tempFile.existsSync()) await tempFile.delete();
      }

      if (createdUri == null) {
        logger.e('Failed to create file in SAF directory');
        throw Exception('Failed to create file in SAF directory');
      }
      await folders.add(targetDir, fileName, (
        uri: createdUri,
        isDirectory: false,
      ));

      logger.i('Download complete: $createdUri with $receivedBytes bytes');
      return createdUri;
    } catch (e) {
      logger.e('Exception while downloading book: $e');
      throw Exception('Error downloading book: $e');
    }
  }

  Future<EReaderSendOptions?> getEReaderSendOptions(String bookId) async {
    if (await apiService.usesApiV1()) return _apiV1.sendOptions(bookId);

    final response = await apiService.get(
      endpoint: '/book/$bookId',
      authMethod: AuthMethod.auto,
      extraHeaders: ApiService.browserAcceptHeaders,
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to load send options (${response.statusCode})');
    }
    return EReaderSendOptions.fromDetailPage(response.body);
  }

  /// Calibre-Web answers 200 even when it refuses to send; the reason is in
  /// the body as `[{"type": "danger", "message": "..."}]`.
  static String? sendFailureMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! List) return null;
      for (final entry in decoded.whereType<Map>()) {
        if (entry['type'] == 'danger') return entry['message']?.toString();
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  Future<bool> sendBookViaEmail(
    String bookId,
    String format,
    int conversion, {
    List<String>? recipients,
  }) async {
    try {
      logger.i(
        'Sending book via email - BookId: $bookId, Format: $format, Conversion: $conversion',
      );

      if (await apiService.usesApiV1()) {
        await _apiV1.sendBook(
          bookId,
          format,
          conversion,
          recipients: recipients,
        );
        return true;
      }

      final response =
          recipients == null
              ? await apiService.post(
                endpoint: '/send/$bookId/$format/$conversion',
                authMethod: AuthMethod.cookie,
                useCsrf: true,
                csrfTokenUrl: '/me',
              )
              : await apiService.post(
                endpoint: '/send_selected/$bookId',
                authMethod: AuthMethod.cookie,
                useCsrf: true,
                csrfTokenUrl: '/me',
                contentType: 'application/x-www-form-urlencoded',
                body: {
                  'selected_emails': recipients.join(','),
                  'book_format': format,
                  'convert': conversion.toString(),
                },
              );

      if (response.statusCode == 200) {
        final failure = sendFailureMessage(response.body);
        if (failure != null) throw EReaderSendException(failure);
        logger.i('Successfully sent book via email');
        return true;
      } else {
        logger.e('Failed to send book via email: ${response.statusCode}');
        throw Exception('Failed to send email (${response.statusCode})');
      }
    } on EReaderSendException catch (e) {
      logger.e('Server refused to send the book: $e');
      rethrow;
    } catch (e) {
      logger.e('Error sending book via email: $e');
      throw Exception('Error sending book via email: $e');
    }
  }

  Future<bool> openInReader(
    BookDetailsModel book,
    DocumentFile? selectedDirectory,
    DownloadSchema schema, {
    required String pathTemplate,
    required String format,
    Function(int)? progressCallback,
    Future<void> Function(String path)? onFileDownloaded,
  }) async {
    try {
      logger.i('Opening book in reader: ${book.title}, format: $format');

      String localPath;
      String durablePath;
      if (selectedDirectory == null) {
        localPath = await downloadBookToDevice(
          book,
          format: format,
          progressCallback: progressCallback,
        );
        durablePath = localPath;
      } else {
        final filePath = await downloadBookToPath(
          book: book,
          selectedDirectory: selectedDirectory,
          schema: schema,
          pathTemplate: pathTemplate,
          format: format,
          progressCallback: progressCallback,
        );

        final file =
            filePath.isNotEmpty ? await DocumentFile.fromUri(filePath) : null;

        if (file == null || !file.isFile) {
          logger.e('Downloaded file is not a valid file: $filePath');
          return false;
        }

        if (await openSafDocument(filePath, mimeType: bookMimeType(format))) {
          await onFileDownloaded?.call(filePath);
          logger.i('Opened downloaded file in place: $filePath');
          return true;
        }

        final cachedFile = await file.cache();
        if (cachedFile == null) {
          logger.e('Could not cache file for opening');
          return false;
        }
        localPath = cachedFile.path;
        durablePath = filePath;
      }

      await onFileDownloaded?.call(durablePath);

      final result = await OpenFile.open(
        localPath,
        type: bookMimeType(localPath) ?? bookMimeType(format),
      );

      if (result.type != ResultType.done) {
        logger.e('Error while opening the file: ${result.message}');
        throw Exception('Error while opening: ${result.message}');
      }

      logger.i('Opened book successfully');
      return true;
    } catch (e) {
      logger.e('Error opening book in reader: $e');
      throw Exception('Error opening book in reader: $e');
    }
  }

  Future<bool> openLocalFileExternally(
    String path, {
    String format = 'epub',
  }) async {
    try {
      String localPath = path;

      if (path.startsWith('file://')) {
        localPath = Uri.parse(path).toFilePath();
      } else if (Platform.isAndroid && path.startsWith('content://')) {
        final doc = await DocumentFile.fromUri(path);
        if (doc == null || !doc.isFile) {
          logger.e('Local file is not available: $path');
          return false;
        }
        if (await openSafDocument(path, mimeType: bookMimeType(format))) {
          return true;
        }
        final cachedFile = await doc.cache();
        if (cachedFile == null) {
          logger.e('Could not cache file for opening');
          return false;
        }
        localPath = cachedFile.path;
      }

      final result = await OpenFile.open(
        localPath,
        type: bookMimeType(localPath) ?? bookMimeType(format),
      );

      if (result.type != ResultType.done) {
        logger.e('Error while opening the file: ${result.message}');
        throw Exception('Error while opening: ${result.message}');
      }
      return true;
    } catch (e) {
      logger.e('Error opening local file: $e');
      throw Exception('Error opening local file: $e');
    }
  }

  Future<bool> addBookToShelf(String shelfId, String bookId) async {
    try {
      logger.i('Adding book $bookId to shelf $shelfId');

      if (await apiService.usesApiV1()) {
        await _apiV1.addToShelf(shelfId, bookId);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/shelf/add/$shelfId/$bookId',
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/me',
        contentType: 'application/x-www-form-urlencoded',
      );

      if (response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 302) {
        logger.i('Successfully added book to shelf');
        return true;
      } else {
        logger.e('Failed to add book to shelf: ${response.statusCode}');
        throw Exception('Failed to add book to shelf (${response.statusCode})');
      }
    } catch (e) {
      logger.e('Error adding book to shelf: $e');
      throw Exception('Error adding book to shelf: $e');
    }
  }

  Future<bool> removeBookFromShelf(String shelfId, String bookId) async {
    try {
      logger.i('Removing book $bookId from shelf $shelfId');

      if (await apiService.usesApiV1()) {
        await _apiV1.removeFromShelf(shelfId, bookId);
        return true;
      }

      final response = await apiService.post(
        endpoint: '/shelf/remove/$shelfId/$bookId',
        authMethod: AuthMethod.cookie,
        useCsrf: true,
        csrfTokenUrl: '/me',
        contentType: 'application/x-www-form-urlencoded',
      );

      if (response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 302) {
        logger.i('Successfully removed book from shelf');
        return true;
      } else {
        logger.e('Failed to remove book from shelf: ${response.statusCode}');
        throw Exception(
          'Failed to remove book from shelf (${response.statusCode})',
        );
      }
    } catch (e) {
      logger.e('Error removing book from shelf: $e');
      throw Exception('Error removing book from shelf: $e');
    }
  }

  Future<StreamedResponse> getDownloadStreamWithProgress(
    String bookId,
    String format,
  ) async {
    try {
      logger.i(
        'Getting download stream with progress - BookId: $bookId, Format: $format',
      );

      final lowerFormat = format.toLowerCase();

      final response = await apiService.getStream(
        endpoint: '/download/$bookId/$lowerFormat/$bookId.$lowerFormat',
        authMethod: AuthMethod.cookie,
      );

      if (response.statusCode == 200) {
        logger.i('Successfully got download stream with progress tracking');
        return response;
      } else {
        logger.e('Failed to get download stream: ${response.statusCode}');
        throw Exception(
          'Failed to get download stream (${response.statusCode})',
        );
      }
    } catch (e) {
      logger.e('Error getting download stream with progress: $e');
      throw Exception('Error getting download stream: $e');
    }
  }

  Future<Uint8List?> fetchCoverBytes(int bookId, String? coverUrl) async {
    try {
      String endpoint;
      if (coverUrl != null && coverUrl.startsWith('http')) {
        endpoint = coverUrl;
      } else if (coverUrl != null && coverUrl.isNotEmpty) {
        var clean = coverUrl.split('/api/v1/opds/').last;
        if (clean.startsWith('/')) clean = clean.substring(1);
        endpoint = '/$clean';
      } else {
        endpoint = '/opds/cover/$bookId';
      }
      final response = await apiService.get(
        endpoint: endpoint,
        authMethod: AuthMethod.auto,
      );
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        return response.bodyBytes;
      }
    } catch (e) {
      logger.w('Could not fetch cover bytes for $bookId: $e');
    }
    return null;
  }

  Future<Uint8List> streamBookBytes(
    BookDetailsModel book, {
    String format = 'epub',
    Function(int)? progressCallback,
  }) async {
    final response = await getDownloadStream(
      book.id.toString(),
      format,
      downloadUrl: book.downloadLinks[format.toLowerCase()],
    );
    final contentLength = response.contentLength ?? -1;

    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (contentLength > 0 && progressCallback != null) {
        progressCallback((bytes.length / contentLength * 100).round());
      }
    }
    return bytes.takeBytes();
  }

  Future<int> _writeStreamToFile(
    StreamedResponse response,
    File file,
    Function(int)? progressCallback,
  ) async {
    final contentLength = response.contentLength ?? -1;
    final sink = file.openWrite();
    int received = 0;
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (contentLength > 0 && progressCallback != null) {
          progressCallback((received / contentLength * 100).round());
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return received;
  }

  Future<String> downloadBookToDevice(
    BookDetailsModel book, {
    String format = 'epub',
    Function(int)? progressCallback,
  }) async {
    logger.i('Downloading "${book.title}" to app sandbox, format: $format');
    final response = await getDownloadStream(
      book.id.toString(),
      format,
      downloadUrl: book.downloadLinks[format.toLowerCase()],
    );

    final dir = await getApplicationDocumentsDirectory();
    String clean(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|.]'), '').trim();
    final safeTitle = clean(book.title);
    final safeAuthors = clean(book.authors);
    // Author keeps two books with the same title from overwriting each other.
    final baseName = [
      safeTitle.isEmpty ? 'book' : safeTitle,
      if (safeAuthors.isNotEmpty) safeAuthors,
    ].join(' - ');
    final fileName =
        '${baseName.length > 150 ? baseName.substring(0, 150).trim() : baseName}'
        '.$format';
    final file = File('${dir.path}/$fileName');
    try {
      await _writeStreamToFile(response, file, progressCallback);
    } catch (_) {
      if (file.existsSync()) await file.delete();
      rethrow;
    }

    logger.i('Saved book to ${file.path}');
    return file.path;
  }

  Future<Uint8List?> readLocalBookBytes(
    String path, {
    String format = 'epub',
  }) async {
    try {
      final lowerFormat = format.toLowerCase();
      bool matchesFormat(String name) {
        final lower = name.toLowerCase();
        if (lowerFormat == 'epub') {
          return lower.endsWith('.epub') || lower.endsWith('.kepub');
        }
        return lower.endsWith('.$lowerFormat');
      }

      Uint8List bytes;

      if (Platform.isAndroid &&
          (path.startsWith('content://') || path.startsWith('file://'))) {
        final doc = await DocumentFile.fromUri(path);
        if (doc == null || !doc.isFile) return null;
        if (!matchesFormat(doc.name)) {
          logger.i('Local copy "${doc.name}" is not $format — will stream.');
          return null;
        }
        bytes = await readDocumentBytes(doc);
      } else {
        final file = File(path);
        if (!file.existsSync()) return null;
        final name = file.path.split('/').last;
        if (!matchesFormat(name)) {
          logger.i('Local copy "$name" is not $format — will stream.');
          return null;
        }
        bytes = await file.readAsBytes();
      }

      if (!_localBytesMatchFormat(lowerFormat, bytes)) {
        logger.i('Local copy at $path is not a valid $format — will stream.');
        return null;
      }

      return bytes;
    } catch (e) {
      logger.w('Could not read local copy ($path), will stream instead: $e');
      return null;
    }
  }

  // Structural check, not just magic bytes: a damaged local copy should fall
  // back to streaming instead of failing inside the reader.
  bool _localBytesMatchFormat(String lowerFormat, Uint8List bytes) {
    if (!InternalReaderFormats.bytesMatch(lowerFormat, bytes)) return false;
    if (lowerFormat != 'epub' && lowerFormat != 'cbz') return true;
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      if (lowerFormat == 'epub') {
        return archive.files.any((f) => f.name == 'META-INF/container.xml');
      }
      return archive.files.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> uploadToSend2Ereader(
    String url,
    String code,
    String filename,
    List<int> bookBytes, {
    bool isKindle = false,
    Function(int)? onProgressUpdate,
  }) async {
    try {
      logger.i(
        'Uploading to BookDrop - URL: $url, Code: $code, Kindle: $isKindle',
      );

      final request = http.MultipartRequest(
        'POST',
        Uri.parse(bookDropUploadUrl(url)),
      );
      // BookDrop rejects uploads without this header (CSRF protection).
      request.headers['X-Requested-With'] = 'XMLHttpRequest';

      request.fields['key'] = code.trim().toUpperCase();
      // Options are checkbox fields: any value counts as enabled, so only send
      // the one we want. BookDrop applies it based on the receiving device.
      request.fields[isKindle ? 'kindlegen' : 'kepubify'] = 'on';

      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          bookBytes,
          filename: path.basename(filename),
        ),
      );

      unawaited(
        _updateProgressWithDelay(onProgressUpdate, [20, 40, 70, 90, 100]),
      );

      final response = await request.send();
      final responseBody = await response.stream.bytesToString();
      final success = response.statusCode == 200;

      if (success) {
        logger.i('Successfully uploaded to BookDrop');
      } else {
        logger.e(
          'BookDrop upload failed: ${response.statusCode}, '
          '${_bookDropError(responseBody)}',
        );
      }

      return success;
    } catch (e) {
      logger.e('Error uploading to BookDrop: $e');
      return false;
    }
  }

  String _bookDropError(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } catch (_) {}
    return body.length > 200 ? body.substring(0, 200) : body;
  }

  Future<void> _updateProgressWithDelay(
    Function(int)? progressCallback,
    List<int> progressSteps,
  ) async {
    if (progressCallback == null) return;

    for (final progress in progressSteps) {
      progressCallback(progress);
      if (progress < progressSteps.last) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
    }
  }

  Future<String?> getSeriesPath(String seriesName) async {
    try {
      if (seriesName.isEmpty) return null;

      final response = await apiService.getXmlAsJson(
        endpoint: '/opds/series/letter/00',
        authMethod: AuthMethod.auto,
      );

      final entriesRaw = response['feed']['entry'];

      logger.d(entriesRaw);

      List<dynamic> entries = [];

      if (entriesRaw is List) {
        entries = entriesRaw;
      } else if (entriesRaw is Map) {
        entries = [entriesRaw];
      }

      for (final entry in entries) {
        final title = entry['title'] as String?;
        logger.i(title);
        if (title != null && title.toLowerCase() == seriesName.toLowerCase()) {
          return entry['id'] as String?;
        }
      }

      return null;
    } catch (e) {
      logger.e('Error finding series path: $e');
      return null;
    }
  }

  Future<String?> getAuthorPath(String authorName) async {
    try {
      if (authorName.trim().isEmpty) return null;

      final response = await apiService.getXmlAsJson(
        endpoint: '/opds/author/letter/00',
        authMethod: AuthMethod.auto,
      );

      final entriesRaw = response['feed']?['entry'];

      List<dynamic> entries = [];

      if (entriesRaw is List) {
        entries = entriesRaw;
      } else if (entriesRaw is Map) {
        entries = [entriesRaw];
      }

      final wanted = _authorMatchKeys(authorName);

      for (final entry in entries) {
        final title = entry['title'] as String?;
        if (title == null) continue;
        if (_authorMatchKeys(title).intersection(wanted).isNotEmpty) {
          return entry['id'] as String?;
        }
      }

      return null;
    } catch (e) {
      logger.e('Error finding author path: $e');
      return null;
    }
  }

  // Calibre may store an author as "Firstname Lastname" or sorted as
  // "Lastname, Firstname", so match on both spellings.
  Set<String> _authorMatchKeys(String name) {
    final normalized = name.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    if (normalized.isEmpty) return {};

    final keys = <String>{normalized};
    final commaIndex = normalized.indexOf(',');
    if (commaIndex > 0) {
      final last = normalized.substring(0, commaIndex).trim();
      final first = normalized.substring(commaIndex + 1).trim();
      if (last.isNotEmpty && first.isNotEmpty) keys.add('$first $last');
    } else {
      final parts = normalized.split(' ');
      if (parts.length > 1) {
        keys.add(
          '${parts.last}, ${parts.sublist(0, parts.length - 1).join(' ')}',
        );
      }
    }
    return keys;
  }
}
