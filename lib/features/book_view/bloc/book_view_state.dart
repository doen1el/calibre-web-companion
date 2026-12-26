import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:equatable/equatable.dart';

enum UploadStatus { initial, loading, uploading, success, failed }

class BookViewState extends Equatable {
  final List<BookViewModel> books;
  final bool isLoading;
  final bool hasError;
  final String errorMessage;
  final bool hasMoreBooks;
  final int offset;
  final int limit;
  final String sortBy;
  final String sortOrder;
  final String? searchQuery;

  /// 0 lets the screen width decide.
  final int columnCount;
  final bool isListView;
  final bool showCoverDetails;
  final UploadStatus uploadStatus;
  final bool isOpds;
  final bool canAddBooks;
  final bool canLookupMetadata;
  final bool canBrowseSeriesFolders;
  final bool seriesFolderMode;
  final bool multiLibrary;
  final Map<String, String> libraries;
  final String? currentLibraryId;

  const BookViewState({
    this.books = const [],
    this.isLoading = false,
    this.hasError = false,
    this.errorMessage = '',
    this.hasMoreBooks = true,
    this.offset = 0,
    this.limit = 20,
    this.sortBy = '',
    this.sortOrder = '',
    this.searchQuery,
    this.columnCount = 0,
    this.isListView = false,
    this.showCoverDetails = true,
    this.uploadStatus = UploadStatus.initial,
    this.isOpds = false,
    this.canAddBooks = true,
    this.canLookupMetadata = true,
    this.canBrowseSeriesFolders = false,
    this.seriesFolderMode = false,
    this.multiLibrary = false,
    this.libraries = const {},
    this.currentLibraryId,
  });

  BookViewState copyWith({
    List<BookViewModel>? books,
    bool? isLoading,
    bool? hasError,
    String? errorMessage,
    bool? hasMoreBooks,
    int? offset,
    int? limit,
    String? sortBy,
    String? sortOrder,
    String? searchQuery,
    int? columnCount,
    bool? isListView,
    bool? showCoverDetails,
    UploadStatus? uploadStatus,
    bool? isOpds,
    bool? canAddBooks,
    bool? canLookupMetadata,
    bool? canBrowseSeriesFolders,
    bool? seriesFolderMode,
    bool? multiLibrary,
    Map<String, String>? libraries,
    String? currentLibraryId,
  }) {
    return BookViewState(
      books: books ?? this.books,
      isLoading: isLoading ?? this.isLoading,
      hasError: hasError ?? this.hasError,
      errorMessage: errorMessage ?? this.errorMessage,
      hasMoreBooks: hasMoreBooks ?? this.hasMoreBooks,
      offset: offset ?? this.offset,
      limit: limit ?? this.limit,
      sortBy: sortBy ?? this.sortBy,
      sortOrder: sortOrder ?? this.sortOrder,
      searchQuery: searchQuery ?? this.searchQuery,
      columnCount: columnCount ?? this.columnCount,
      isListView: isListView ?? this.isListView,
      showCoverDetails: showCoverDetails ?? this.showCoverDetails,
      uploadStatus: uploadStatus ?? this.uploadStatus,
      isOpds: isOpds ?? this.isOpds,
      canAddBooks: canAddBooks ?? this.canAddBooks,
      canLookupMetadata: canLookupMetadata ?? this.canLookupMetadata,
      canBrowseSeriesFolders:
          canBrowseSeriesFolders ?? this.canBrowseSeriesFolders,
      seriesFolderMode: seriesFolderMode ?? this.seriesFolderMode,
      multiLibrary: multiLibrary ?? this.multiLibrary,
      libraries: libraries ?? this.libraries,
      currentLibraryId: currentLibraryId ?? this.currentLibraryId,
    );
  }

  @override
  List<Object?> get props => [
    books,
    isLoading,
    hasError,
    errorMessage,
    hasMoreBooks,
    offset,
    limit,
    sortBy,
    sortOrder,
    searchQuery,
    columnCount,
    isListView,
    showCoverDetails,
    uploadStatus,
    isOpds,
    canAddBooks,
    canLookupMetadata,
    canBrowseSeriesFolders,
    seriesFolderMode,
    multiLibrary,
    libraries,
    currentLibraryId,
  ];
}
