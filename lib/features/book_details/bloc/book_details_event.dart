import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_view/data/models/book_view_model.dart';
import 'package:calibre_web_companion/features/settings/data/models/download_schema.dart';
import 'package:docman/docman.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

abstract class BookDetailsEvent extends Equatable {
  const BookDetailsEvent();

  @override
  List<Object?> get props => [];
}

class LoadBookDetails extends BookDetailsEvent {
  final BookViewModel bookViewModel;
  final String bookUuid;

  const LoadBookDetails(this.bookViewModel, this.bookUuid);

  @override
  List<Object?> get props => [bookUuid];
}

class ReloadBookDetails extends BookDetailsEvent {
  final BookViewModel bookViewModel;
  final String bookUuid;

  const ReloadBookDetails(this.bookViewModel, this.bookUuid);

  @override
  List<Object?> get props => [bookUuid];
}

class DownloadRemoved extends BookDetailsEvent {
  const DownloadRemoved();
}

class ToggleReadStatus extends BookDetailsEvent {
  final int bookId;

  const ToggleReadStatus(this.bookId);

  @override
  List<Object?> get props => [bookId];
}

class ToggleArchiveStatus extends BookDetailsEvent {
  final int bookId;

  const ToggleArchiveStatus(this.bookId);

  @override
  List<Object?> get props => [bookId];
}

class DeleteBook extends BookDetailsEvent {
  final int bookId;

  const DeleteBook(this.bookId);

  @override
  List<Object?> get props => [bookId];
}

class DownloadBook extends BookDetailsEvent {
  final String bookId;
  final String format;
  final String title;
  final String author;
  final String series;
  final double seriesIndex;
  final DocumentFile? directory;
  final DownloadSchema schema;
  final String pathTemplate;

  const DownloadBook({
    required this.bookId,
    required this.format,
    required this.title,
    required this.author,
    required this.series,
    required this.seriesIndex,
    this.directory,
    required this.schema,
    required this.pathTemplate,
  });

  @override
  List<Object?> get props => [
    bookId,
    format,
    title,
    author,
    series,
    seriesIndex,
    directory,
    schema,
    pathTemplate,
  ];
}

class CancelDownload extends BookDetailsEvent {}

class SendBookByEmail extends BookDetailsEvent {
  final String bookId;
  final String format;
  final int conversion;

  const SendBookByEmail({
    required this.bookId,
    required this.format,
    required this.conversion,
  });

  @override
  List<Object?> get props => [bookId, format, conversion];
}

class OpenBookInReader extends BookDetailsEvent {
  final DocumentFile? selectedDirectory;
  final DownloadSchema schema;
  final String pathTemplate;
  final String format;

  const OpenBookInReader({
    this.selectedDirectory,
    required this.schema,
    required this.pathTemplate,
    required this.format,
  });

  @override
  List<Object?> get props => [selectedDirectory, schema, pathTemplate, format];
}

class OpenBookInInternalReader extends BookDetailsEvent {
  final BookDetailsModel book;
  final String format;

  const OpenBookInInternalReader({required this.book, required this.format});

  @override
  List<Object> get props => [book, format];
}

class OpenBookInBrowser extends BookDetailsEvent {
  const OpenBookInBrowser();
}

class UpdateDownloadProgress extends BookDetailsEvent {
  final int progress;

  const UpdateDownloadProgress(this.progress);

  @override
  List<Object?> get props => [progress];
}

class UpdateBookMetadata extends BookDetailsEvent {
  final String bookId;
  final String title;
  final String authors;
  final String comments;
  final String tags;
  final String series;
  final String seriesIndex;
  final String pubdate;
  final String publisher;
  final String languages;
  final double rating;
  final Uint8List? coverImageBytes;
  final String? coverFileName;
  final String? coverUrl;
  final BookDetailsModel bookDetails;

  const UpdateBookMetadata({
    required this.bookId,
    required this.title,
    required this.authors,
    required this.comments,
    required this.tags,
    required this.series,
    required this.seriesIndex,
    required this.pubdate,
    required this.publisher,
    required this.languages,
    required this.rating,
    required this.bookDetails,
    this.coverImageBytes,
    this.coverFileName,
    this.coverUrl,
  });

  @override
  List<Object?> get props => [
    bookId,
    title,
    authors,
    comments,
    tags,
    series,
    seriesIndex,
    pubdate,
    publisher,
    languages,
    rating,
    coverImageBytes,
    coverUrl,
    coverFileName,
    bookDetails,
  ];
}

class SendToEReaderViaBrowser extends BookDetailsEvent {
  final String bookId;
  final String code;
  final bool isKindle;
  final String title;
  final String send2ereaderUrl;
  final bool downloadToDeviceFirst;
  final DocumentFile? selectedDirectory;
  final DownloadSchema? schema;
  final String pathTemplate;

  const SendToEReaderViaBrowser({
    required this.bookId,
    required this.code,
    required this.isKindle,
    required this.title,
    required this.send2ereaderUrl,
    this.downloadToDeviceFirst = false,
    this.selectedDirectory,
    this.schema,
    required this.pathTemplate,
  });

  @override
  List<Object?> get props => [
    bookId,
    code,
    isKindle,
    title,
    send2ereaderUrl,
    downloadToDeviceFirst,
    selectedDirectory,
    schema,
    pathTemplate,
  ];
}

class SendToEReaderByEmail extends BookDetailsEvent {
  final String bookId;
  final String format;
  final int conversion;
  final List<String>? recipients;

  const SendToEReaderByEmail({
    required this.bookId,
    required this.format,
    this.conversion = 0,
    this.recipients,
  });

  @override
  List<Object?> get props => [bookId, format, conversion, recipients];
}

class CancelSendToEReader extends BookDetailsEvent {}

class ClearSnackBarStates extends BookDetailsEvent {
  const ClearSnackBarStates();
}

class UpdateSendToEReaderProgress extends BookDetailsEvent {
  final int progress;
  const UpdateSendToEReaderProgress(this.progress);
}

class OpenSeries extends BookDetailsEvent {
  final String seriesName;

  const OpenSeries(this.seriesName);

  @override
  List<Object> get props => [seriesName];
}

class OpenAuthor extends BookDetailsEvent {
  final String authorName;

  const OpenAuthor(this.authorName);

  @override
  List<Object> get props => [authorName];
}

class LoadReadingProgress extends BookDetailsEvent {
  final String bookUuid;
  const LoadReadingProgress(this.bookUuid);
  @override
  List<Object> get props => [bookUuid];
}

class SyncReadingProgress extends BookDetailsEvent {
  final String bookUuid;
  final String locatorJson;
  const SyncReadingProgress(this.bookUuid, this.locatorJson);
  @override
  List<Object> get props => [bookUuid, locatorJson];
}
