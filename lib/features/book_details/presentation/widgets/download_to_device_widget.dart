import 'dart:io';

import 'package:calibre_web_companion/core/services/snackbar.dart';
import 'package:calibre_web_companion/core/utils/friendly_error.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_bloc.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_event.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_state.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/offline/data/services/local_copy_service.dart';
import 'package:calibre_web_companion/features/settings/bloc/settings_bloc.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:calibre_web_companion/shared/widgets/app_options_sheet.dart';
import 'package:calibre_web_companion/shared/widgets/remove_from_device_dialog.dart';
import 'package:docman/docman.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:open_file/open_file.dart';

class DownloadToDeviceWidget extends StatelessWidget {
  final BookDetailsModel book;
  final bool isLoading;

  const DownloadToDeviceWidget({
    super.key,
    required this.book,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;

    return BlocBuilder<BookDetailsBloc, BookDetailsState>(
      buildWhen:
          (previous, current) =>
              previous.downloadState != current.downloadState ||
              previous.downloadProgress != current.downloadProgress ||
              previous.isDownloaded != current.isDownloaded,
      builder: (context, state) {
        final isDownloaded = state.isDownloaded;

        return IconButton(
          icon: CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
            child:
                state.downloadState == DownloadState.downloading
                    ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        value:
                            state.downloadProgress > 0
                                ? state.downloadProgress / 100
                                : null,
                      ),
                    )
                    : Icon(
                      isDownloaded
                          ? Icons.download_done_rounded
                          : Icons.download_rounded,
                    ),
          ),
          onPressed:
              isLoading || state.downloadState == DownloadState.downloading
                  ? null
                  : () {
                    _showDownloadOptions(
                      context,
                      localizations,
                      book,
                      isDownloaded: isDownloaded,
                    );
                  },
          tooltip:
              isDownloaded
                  ? localizations.bookAlreadyDownloaded
                  : localizations.downloadToDevice,
        );
      },
    );
  }

  void _showDownloadOptions(
    BuildContext context,
    AppLocalizations localizations,
    BookDetailsModel book, {
    required bool isDownloaded,
  }) {
    if (book.formats.length == 1 && !isDownloaded) {
      _downloadBook(
        context,
        localizations,
        book,
        book.formats.first.toLowerCase(),
      );
      return;
    }

    final bloc = context.read<BookDetailsBloc>();
    // The key the download was registered under.
    final uuid = bloc.state.bookViewModel?.uuid ?? book.uuid;
    final downloadedFormats = bloc.downloadManager.downloadedFormats(uuid);

    showAppOptionsSheet(
      context,
      title:
          book.formats.length == 1
              ? localizations.bookAlreadyDownloaded
              : localizations.downlaodFomat,
      options: [
        if (book.formats.length > 1)
          for (final format in book.formats)
            AppSheetOption(
              icon: _formatIcon(format),
              title: format.toUpperCase(),
              subtitle:
                  downloadedFormats.contains(format.toLowerCase())
                      ? localizations.bookAlreadyDownloaded
                      : null,
              trailing:
                  downloadedFormats.contains(format.toLowerCase())
                      ? Icon(
                        Icons.check_circle_rounded,
                        color: Theme.of(context).colorScheme.primary,
                      )
                      : null,
              onTap: () => _downloadBook(context, localizations, book, format),
            ),
        if (isDownloaded)
          AppSheetOption(
            icon: Icons.delete_outline_rounded,
            title: localizations.removeFromDevice,
            isDestructive: true,
            onTap: () => _removeDownload(context, localizations, book, uuid),
          ),
      ],
    );
  }

  Future<void> _removeDownload(
    BuildContext context,
    AppLocalizations localizations,
    BookDetailsModel book,
    String uuid,
  ) async {
    final confirmed = await showRemoveFromDeviceDialog(context, book.title);
    if (!confirmed || !context.mounted) return;

    final bloc = context.read<BookDetailsBloc>();
    try {
      await GetIt.instance<LocalCopyService>().remove(uuid);
      if (!bloc.isClosed) bloc.add(const DownloadRemoved());
      if (context.mounted) {
        context.showSnackBar(localizations.deletedBooksRemoved(1));
      }
    } catch (_) {
      if (context.mounted) {
        context.showSnackBar(
          localizations.removeFromDeviceFailed,
          isError: true,
        );
      }
    }
  }

  IconData _formatIcon(String format) {
    switch (format.toLowerCase()) {
      case 'epub':
        return Icons.menu_book;
      case 'pdf':
        return Icons.picture_as_pdf;
      case 'mobi':
        return Icons.book_online;
      default:
        return Icons.file_present;
    }
  }

  void _downloadBook(
    BuildContext context,
    AppLocalizations localizations,
    BookDetailsModel book,
    String format,
  ) async {
    final settingsState = context.read<SettingsBloc>().state;
    DocumentFile? selectedDirectory;

    if (Platform.isAndroid) {
      if (settingsState.defaultDownloadPath.isEmpty) {
        _showDownloadStatusSheet(
          // ignore: use_build_context_synchronously
          context,
          localizations,
          DownloadState.selectingDestination,
          null,
          0,
          () {
            Navigator.pop(context);
          },
        );

        selectedDirectory = await DocMan.pick.directory();
        if (selectedDirectory == null) {
          // ignore: use_build_context_synchronously
          Navigator.pop(context);

          // ignore: use_build_context_synchronously
          context.showSnackBar(
            localizations.noFolderWasSelected,
            isError: true,
          );
          return;
        }
      } else {
        final uri = settingsState.defaultDownloadPath;
        selectedDirectory =
            uri.isNotEmpty ? await DocumentFile.fromUri(uri) : null;
        if (selectedDirectory == null || !selectedDirectory.isDirectory) {
          // ignore: use_build_context_synchronously
          context.showSnackBar(
            localizations.noFolderWasSelected,
            isError: true,
          );
          return;
        }

        _showDownloadStatusSheet(
          // ignore: use_build_context_synchronously
          context,
          localizations,
          DownloadState.downloading,
          null,
          0,
          () {
            context.read<BookDetailsBloc>().add(CancelDownload());
            Navigator.pop(context);
          },
        );
      }
    } else {
      _showDownloadStatusSheet(
        context,
        localizations,
        DownloadState.downloading,
        null,
        0,
        () {
          context.read<BookDetailsBloc>().add(CancelDownload());
          Navigator.pop(context);
        },
      );
    }

    // ignore: use_build_context_synchronously
    context.read<BookDetailsBloc>().add(
      DownloadBook(
        bookId: book.id.toString(),
        format: format,
        title: book.title,
        author: book.authors,
        series: book.series,
        seriesIndex: book.seriesIndex,
        directory: selectedDirectory,
        schema: settingsState.downloadSchema,
        pathTemplate: settingsState.downloadPathTemplate,
      ),
    );
  }

  void _showDownloadStatusSheet(
    BuildContext context,
    AppLocalizations localizations,
    DownloadState initialStatus,
    String? errorMessage,
    int initialProgress,
    VoidCallback? onCancel,
  ) {
    final BuildContext outerContext = context;

    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      barrierColor: Colors.black54,
      builder: (BuildContext context) {
        return PopScope(
          canPop: false,
          child: BlocProvider.value(
            value: BlocProvider.of<BookDetailsBloc>(outerContext),
            child: BlocConsumer<BookDetailsBloc, BookDetailsState>(
              listenWhen: (previous, current) {
                return previous.downloadState != current.downloadState ||
                    previous.downloadErrorMessage !=
                        current.downloadErrorMessage;
              },
              listener: (context, state) {
                if (state.downloadState == DownloadState.success &&
                    !Platform.isAndroid &&
                    state.downloadFilePath != null) {
                  OpenFile.open(state.downloadFilePath!);
                }
              },
              buildWhen: (previous, current) {
                return previous.downloadState != current.downloadState ||
                    previous.downloadProgress != current.downloadProgress ||
                    previous.downloadErrorMessage !=
                        current.downloadErrorMessage;
              },
              builder: (context, state) {
                final currentStatus =
                    state.downloadState != DownloadState.initial
                        ? state.downloadState
                        : initialStatus;
                final currentError =
                    state.downloadErrorMessage?.isNotEmpty == true
                        ? state.downloadErrorMessage
                        : errorMessage;
                final currentProgress =
                    state.downloadState == DownloadState.downloading
                        ? state.downloadProgress
                        : initialProgress;

                return SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildStatusIcon(currentStatus, context),
                        const SizedBox(height: 20),

                        Text(
                          _getStatusMessage(currentStatus, localizations),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),

                        if (currentError != null &&
                            currentStatus == DownloadState.failed)
                          Padding(
                            padding: const EdgeInsets.only(top: 8.0),
                            child: Text(
                              friendlyError(
                                localizations,
                                currentError,
                                fallback: localizations.downloadFailed,
                              ),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12,
                              ),
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                            ),
                          ),

                        const SizedBox(height: 20),

                        if (currentStatus == DownloadState.selectingDestination)
                          LinearProgressIndicator(
                            backgroundColor: Colors.grey[200],
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Theme.of(context).primaryColor,
                            ),
                          ),

                        if (currentStatus == DownloadState.downloading)
                          Column(
                            children: [
                              LinearProgressIndicator(
                                backgroundColor: Colors.grey[200],
                                value:
                                    currentProgress > 0
                                        ? currentProgress / 100
                                        : null,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  Theme.of(context).primaryColor,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '$currentProgress%',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ],
                          ),

                        const SizedBox(height: 20),

                        Card(
                          elevation: 2,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12.0),
                          ),
                          child: Material(
                            color:
                                Theme.of(
                                  context,
                                ).colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(12.0),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12.0),
                              onTap: () {
                                if (currentStatus == DownloadState.initial ||
                                    currentStatus ==
                                        DownloadState.selectingDestination ||
                                    currentStatus ==
                                        DownloadState.downloading) {
                                  if (onCancel != null) onCancel();
                                } else {
                                  Navigator.of(context).pop();
                                }
                              },
                              child: Container(
                                width: double.infinity,
                                height: 50,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16.0,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      currentStatus == DownloadState.success ||
                                              currentStatus ==
                                                  DownloadState.failed
                                          ? Icons.close
                                          : Icons.cancel_rounded,
                                      color:
                                          Theme.of(
                                            context,
                                          ).colorScheme.onSecondaryContainer,
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      currentStatus == DownloadState.success ||
                                              currentStatus ==
                                                  DownloadState.failed
                                          ? localizations.close
                                          : localizations.cancel,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color:
                                            Theme.of(
                                              context,
                                            ).colorScheme.onSecondaryContainer,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

Widget _buildStatusIcon(DownloadState status, BuildContext context) {
  switch (status) {
    case DownloadState.initial:
      return const CircularProgressIndicator();
    case DownloadState.selectingDestination:
      return const Icon(Icons.folder_open_rounded, size: 48);
    case DownloadState.downloading:
      return const Icon(Icons.download_rounded, size: 48);
    case DownloadState.success:
      return Icon(
        Icons.check_circle,
        size: 48,
        color: Theme.of(context).colorScheme.primary,
      );
    case DownloadState.failed:
      return Icon(
        Icons.error_outline,
        size: 48,
        color: Theme.of(context).colorScheme.error,
      );
    case DownloadState.canceled:
      return Icon(
        Icons.cancel_outlined,
        size: 48,
        color: Theme.of(context).colorScheme.secondary,
      );
  }
}

String _getStatusMessage(DownloadState status, AppLocalizations localizations) {
  switch (status) {
    case DownloadState.initial:
      return localizations.preparingDownload;
    case DownloadState.selectingDestination:
      return localizations.selectDownloadDestination;
    case DownloadState.downloading:
      return localizations.downloadingBook;
    case DownloadState.success:
      return localizations.successfullyDownloadedBook;
    case DownloadState.failed:
      return localizations.downloadFailed;
    case DownloadState.canceled:
      return localizations.downloadCancelled;
  }
}
