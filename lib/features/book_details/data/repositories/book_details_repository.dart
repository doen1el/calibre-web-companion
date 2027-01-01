import 'dart:typed_data';

import 'package:calibre_web_companion/core/utils/saf_folder_index.dart';
import 'package:calibre_web_companion/features/book_details/data/datasources/book_details_remote_datasource.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/models/ereader_send_options.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_schema.dart';
import 'package:docman/docman.dart';
import 'package:http/http.dart';
import 'package:logger/logger.dart';

class BookDetailsRepository {
  final BookDetailsRemoteDatasource datasource;
  final Logger logger;

  BookDetailsRepository({required this.datasource, required this.logger});

  Future<BookDetailsModel> getBookDetails(
    BookViewModel bookListModel,
    String bookUuid, {
    bool withCustomColumns = true,
  }) => datasource.fetchBookDetails(
    bookListModel,
    bookUuid,
    withCustomColumns: withCustomColumns,
  );

  Future<Map<int, BookDetailsModel>> getBookDetailsBatch(
    List<BookViewModel> books,
  ) => datasource.fetchBookDetailsBatch(books);

  Future<bool> toggleReadStatus(int bookId) async {
    try {
      return await datasource.toggleReadStatus(bookId);
    } catch (e) {
      rethrow;
    }
  }

  Future<bool> toggleArchiveStatus(int bookId) async {
    try {
      return await datasource.toggleArchiveStatus(bookId);
    } catch (e) {
      rethrow;
    }
  }

  Future<bool> deleteBook(int bookId) async {
    try {
      return await datasource.deleteBook(bookId);
    } catch (e) {
      rethrow;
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
      return await datasource.openInReader(
        book,
        selectedDirectory,
        schema,
        pathTemplate: pathTemplate,
        format: format,
        progressCallback: progressCallback,
        onFileDownloaded: onFileDownloaded,
      );
    } catch (e) {
      rethrow;
    }
  }

  Future<void> openInBrowser(BookDetailsModel book) async {
    try {
      await datasource.openInBrowser(book);
    } catch (e) {
      rethrow;
    }
  }

  Future<StreamedResponse> getDownloadStream(
    String bookId,
    String format, {
    String? downloadUrl,
  }) async {
    try {
      return await datasource.getDownloadStream(
        bookId,
        format,
        downloadUrl: downloadUrl,
      );
    } catch (e) {
      rethrow;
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
      return await datasource.updateBookMetadata(
        bookId,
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
    } catch (e) {
      rethrow;
    }
  }

  Future<EReaderSendOptions?> getEReaderSendOptions(String bookId) =>
      datasource.getEReaderSendOptions(bookId);

  Future<bool> sendBookViaEmail(
    String bookId,
    String format,
    int conversion, {
    List<String>? recipients,
  }) async {
    try {
      return await datasource.sendBookViaEmail(
        bookId,
        format,
        conversion,
        recipients: recipients,
      );
    } catch (e) {
      rethrow;
    }
  }

  Future<bool> uploadToSend2Ereader(
    String url,
    String code,
    String filename,
    List<int> fileBytes, {
    bool isKindle = false,
    Function(int)? onProgressUpdate,
  }) async {
    try {
      return await datasource.uploadToSend2Ereader(
        url,
        code,
        filename,
        fileBytes,
        isKindle: isKindle,
        onProgressUpdate: onProgressUpdate,
      );
    } catch (e) {
      rethrow;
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
    try {
      return await datasource.downloadBook(
        book,
        selectedDirectory,
        schema,
        pathTemplate: pathTemplate,
        format: format,
        progressCallback: progressCallback,
        folderIndex: folderIndex,
      );
    } catch (e) {
      logger.e('Error downloading book: $e');
      rethrow;
    }
  }

  Future<Uint8List> streamBookBytes(
    BookDetailsModel book, {
    String format = 'epub',
    Function(int)? progressCallback,
  }) => datasource.streamBookBytes(
    book,
    format: format,
    progressCallback: progressCallback,
  );

  Future<String> downloadBookToDevice(
    BookDetailsModel book, {
    String format = 'epub',
    Function(int)? progressCallback,
  }) => datasource.downloadBookToDevice(
    book,
    format: format,
    progressCallback: progressCallback,
  );

  Future<Uint8List?> fetchCoverBytes(int bookId, String? coverUrl) =>
      datasource.fetchCoverBytes(bookId, coverUrl);

  Future<Uint8List?> readLocalBookBytes(
    String path, {
    String format = 'epub',
  }) => datasource.readLocalBookBytes(path, format: format);

  Future<bool> openLocalFileExternally(String path, {String format = 'epub'}) =>
      datasource.openLocalFileExternally(path, format: format);

  Future<String?> getSeriesPath(String seriesName) async {
    try {
      return await datasource.getSeriesPath(seriesName);
    } catch (e) {
      rethrow;
    }
  }

  Future<String?> getAuthorPath(String authorName) async {
    try {
      return await datasource.getAuthorPath(authorName);
    } catch (e) {
      rethrow;
    }
  }
}
