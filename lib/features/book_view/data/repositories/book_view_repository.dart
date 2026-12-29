import 'dart:io';

import 'package:calibre_web_companion/core/services/server_capabilities.dart';
import 'package:calibre_web_companion/features/book_view/data/datasources/book_view_remote_datasource.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:logger/logger.dart';

class BookViewRepository {
  final BookViewRemoteDatasource datasource;
  final Logger logger;

  BookViewRepository({required this.datasource, required this.logger});

  Future<List<BookViewModel>> fetchBooks({
    required int offset,
    required int limit,
    String? searchQuery,
    String sortBy = '',
    String sortOrder = '',
    bool complete = false,
  }) async {
    try {
      return await datasource.fetchBooks(
        offset: offset,
        limit: limit,
        searchQuery: searchQuery,
        sortBy: sortBy,
        sortOrder: sortOrder,
        complete: complete,
      );
    } catch (e) {
      logger.e('Repository error fetching books: $e');
      rethrow;
    }
  }

  Future<bool> uploadEbook(File book, {String? fileName}) async {
    try {
      final cancelToken = CancellationToken();
      return await datasource.uploadEbook(
        book,
        cancelToken,
        fileName: fileName,
      );
    } catch (e) {
      logger.e('Repository error uploading book: $e');
      rethrow;
    }
  }

  Future<int> getColumnCount() async {
    return datasource.getColumnCount();
  }

  Future<void> setColumnCount(int count) async {
    await datasource.setColumnCount(count);
  }

  String? getSortOption() => datasource.getSortOption();

  Future<void> setSortOption(String option) => datasource.setSortOption(option);

  bool getShowCoverDetails() => datasource.getShowCoverDetails();

  Future<void> setShowCoverDetails(bool show) =>
      datasource.setShowCoverDetails(show);

  Future<bool> getIsListView() async {
    return datasource.getIsListView();
  }

  Future<void> setIsListView(bool isList) async {
    await datasource.setIsListView(isList);
  }

  bool getIsOpds() => datasource.getIsOpds();

  ServerCapabilities getCapabilities() => datasource.getCapabilities();

  Map<String, String> getLibraries() => datasource.getLibraries();

  String? getCurrentLibraryId() => datasource.getCurrentLibraryId();

  Future<void> setCurrentLibraryId(String libraryId) =>
      datasource.setCurrentLibraryId(libraryId);
}
