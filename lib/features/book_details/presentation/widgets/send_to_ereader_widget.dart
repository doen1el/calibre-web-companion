import 'dart:io';

import 'package:calibre_web_companion/core/di/injection_container.dart';
import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/core/services/snackbar.dart';
import 'package:calibre_web_companion/core/utils/book_drop.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_bloc.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_event.dart';
import 'package:calibre_web_companion/features/book_details/bloc/book_details_state.dart';
import 'package:calibre_web_companion/features/book_details/data/models/book_details_model.dart';
import 'package:calibre_web_companion/features/book_details/data/repositories/book_details_repository.dart';
import 'package:calibre_web_companion/features/book_details/presentation/widgets/ereader_email_options.dart';
import 'package:calibre_web_companion/features/book_details/presentation/widgets/reader_format_picker.dart';
import 'package:calibre_web_companion/features/settings/bloc/settings_bloc.dart';
import 'package:calibre_web_companion/features/settings/bloc/settings_state.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:calibre_web_companion/shared/widgets/app_dialog_button.dart';
import 'package:docman/docman.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

enum SendMethod { browser, email }

class SendToEreaderWidget extends StatelessWidget {
  final BookDetailsModel book;
  final bool isLoading;

  const SendToEreaderWidget({
    super.key,
    required this.book,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;

    return BlocBuilder<BookDetailsBloc, BookDetailsState>(
      builder: (context, bookDetailsState) {
        return BlocBuilder<SettingsBloc, SettingsState>(
          builder: (context, settingsState) {
            final bool showFab = settingsState.showSendToEReaderButton;
            final bool showReadNow = settingsState.showReadNowButton;

            if (!showFab) {
              return const SizedBox.shrink();
            }

            final bool isOpeningReader =
                bookDetailsState.openInReaderState == OpenInReaderState.loading;

            if (showReadNow) {
              return FloatingActionButton.extended(
                onPressed:
                    (isLoading || isOpeningReader)
                        ? null
                        : () => _handleReadNow(
                          context,
                          localizations,
                          settingsState,
                        ),
                icon:
                    isOpeningReader
                        ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 3),
                        )
                        : const Icon(Icons.open_in_new_rounded),
                label: Text(localizations.readNow),
              );
            }

            return FloatingActionButton.extended(
              onPressed:
                  isLoading
                      ? null
                      : () => _showSendToReaderDialog(context, localizations),
              icon: const Icon(Icons.send),
              label: Text(localizations.sendToEReader),
            );
          },
        );
      },
    );
  }

  Future<void> _handleReadNow(
    BuildContext context,
    AppLocalizations localizations,
    SettingsState settingsState,
  ) async {
    final format = await pickReaderFormat(
      context,
      formats: book.formats,
      preferredFormat: settingsState.preferredReaderFormat,
      downloadedFormats: getIt<DownloadManager>().downloadedFormats(book.uuid),
    );
    if (format == null || !context.mounted) return;

    DocumentFile? selectedDirectory;

    if (Platform.isAndroid) {
      if (settingsState.storeReadNowAndSendToEReaderOnDevice &&
          settingsState.defaultDownloadPath.isEmpty) {
        if (context.mounted) {
          context.showSnackBar(
            localizations.pleaseSetDefaultDownloadFolderFirst,
            isError: true,
          );
        }
        return;
      }

      if (settingsState.defaultDownloadPath.isEmpty) {
        selectedDirectory = await DocMan.pick.directory();
        if (selectedDirectory == null) {
          if (context.mounted) {
            context.showSnackBar(
              localizations.noFolderWasSelected,
              isError: true,
            );
          }
          return;
        }
      } else {
        final uri = settingsState.defaultDownloadPath;
        selectedDirectory =
            uri.isNotEmpty ? await DocumentFile.fromUri(uri) : null;
        if (selectedDirectory == null || !selectedDirectory.isDirectory) {
          if (context.mounted) {
            context.showSnackBar(
              localizations.noFolderWasSelected,
              isError: true,
            );
          }
          return;
        }
      }
    }

    if (context.mounted) {
      context.read<BookDetailsBloc>().add(
        OpenBookInReader(
          selectedDirectory: selectedDirectory,
          schema: settingsState.downloadSchema,
          pathTemplate: settingsState.downloadPathTemplate,
          format: format,
        ),
      );
    }
  }

  void _showSendToReaderDialog(
    BuildContext context,
    AppLocalizations localizations,
  ) {
    final parentContext = context;
    final TextEditingController codeController = TextEditingController();
    bool isKindle = false;
    SendMethod sendMethod = SendMethod.browser;
    EReaderEmailSelection? emailSelection;

    showDialog(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, setState) => AlertDialog(
                  title: Text(localizations.sendToKindleKobo),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildSendMethodToggle(context, sendMethod, (method) {
                          setState(() {
                            sendMethod = method;
                            emailSelection = null;
                          });
                        }),
                        const SizedBox(height: 16),

                        // Browser-specific options
                        if (sendMethod == SendMethod.browser) ...[
                          _buildEReaderTypeToggle(context, isKindle, (kindle) {
                            setState(() => isKindle = kindle);
                          }),
                          const SizedBox(height: 16),
                          _buildCodeInput(
                            context,
                            localizations,
                            codeController,
                          ),
                        ],

                        if (sendMethod == SendMethod.email) ...[
                          EReaderEmailOptions(
                            loadOptions:
                                () => getIt<BookDetailsRepository>()
                                    .getEReaderSendOptions(book.id.toString()),
                            onChanged:
                                (selection) =>
                                    setState(() => emailSelection = selection),
                          ),
                        ],
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(localizations.cancel),
                    ),
                    AppDialogButton(
                      onPressed:
                          sendMethod == SendMethod.email &&
                                  emailSelection == null
                              ? null
                              : () => _handleSendAction(
                                parentContext,
                                context,
                                localizations,
                                sendMethod,
                                codeController,
                                isKindle,
                                emailSelection,
                              ),
                      label: localizations.send,
                    ),
                  ],
                ),
          ),
    );
  }

  Widget _buildSendMethodToggle(
    BuildContext context,
    SendMethod sendMethod,
    ValueChanged<SendMethod> onChanged,
  ) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(SendMethod.browser),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color:
                      sendMethod == SendMethod.browser
                          ? Theme.of(context).colorScheme.primary
                          : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Browser',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color:
                        sendMethod == SendMethod.browser
                            ? Theme.of(context).colorScheme.onPrimary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(SendMethod.email),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color:
                      sendMethod == SendMethod.email
                          ? Theme.of(context).colorScheme.primary
                          : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Email',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color:
                        sendMethod == SendMethod.email
                            ? Theme.of(context).colorScheme.onPrimary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEReaderTypeToggle(
    BuildContext context,
    bool isKindle,
    ValueChanged<bool> onChanged,
  ) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(false),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color:
                      !isKindle
                          ? Theme.of(context).colorScheme.secondary
                          : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Kobo',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color:
                        !isKindle
                            ? Theme.of(context).colorScheme.onSecondary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(true),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color:
                      isKindle
                          ? Theme.of(context).colorScheme.secondary
                          : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Kindle',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color:
                        isKindle
                            ? Theme.of(context).colorScheme.onSecondary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCodeInput(
    BuildContext context,
    AppLocalizations localizations,
    TextEditingController codeController,
  ) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        return Column(
          children: [
            Text(localizations.enter4DigitCode),
            const SizedBox(height: 16),
            TextField(
              controller: codeController,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              maxLength: 4,
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                hintText: 'XXXX',
                counterText: '',
              ),
              onChanged: (value) {
                codeController.value = codeController.value.copyWith(
                  text: value.toUpperCase(),
                  selection: TextSelection.collapsed(offset: value.length),
                );
              },
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                letterSpacing: 8,
              ),
            ),
            const SizedBox(height: 8),
            RichText(
              text: TextSpan(
                text: localizations.visit,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).hintColor,
                ),
                children: <TextSpan>[
                  TextSpan(
                    text:
                        ' ${bookDropReceiveUrl(settingsState.send2ereaderUrl)} ',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextSpan(text: localizations.onYourEReader),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  void _handleSendAction(
    BuildContext parentContext,
    BuildContext dialogContext,
    AppLocalizations localizations,
    SendMethod sendMethod,
    TextEditingController codeController,
    bool isKindle,
    EReaderEmailSelection? emailSelection,
  ) {
    if (sendMethod == SendMethod.browser) {
      final code = codeController.text.trim().toUpperCase();
      if (code.length != 4) {
        parentContext.showSnackBar(
          localizations.pleaseEnter4DigitCode,
          isError: true,
        );
        return;
      }

      Navigator.pop(dialogContext);
      _sendToEReaderViaBrowser(parentContext, localizations, code, isKindle);
    } else if (emailSelection != null) {
      Navigator.pop(dialogContext);
      _sendToEReaderByEmail(parentContext, localizations, emailSelection);
    }
  }

  void _sendToEReaderViaBrowser(
    BuildContext context,
    AppLocalizations localizations,
    String code,
    bool isKindle,
  ) async {
    final settingsState = context.read<SettingsBloc>().state;
    DocumentFile? selectedDirectory;

    // "Store on device first" needs a SAF folder, which iOS doesn't have — there
    // the bytes are streamed straight to the upload instead.
    final storeOnDevice =
        Platform.isAndroid &&
        settingsState.storeReadNowAndSendToEReaderOnDevice;

    if (storeOnDevice) {
      final uri = settingsState.defaultDownloadPath;
      if (uri.isEmpty) {
        context.showSnackBar(
          localizations.pleaseSetDefaultDownloadFolderFirst,
          isError: true,
        );
        return;
      }

      selectedDirectory = await DocumentFile.fromUri(uri);
      if (selectedDirectory == null || !selectedDirectory.isDirectory) {
        if (context.mounted) {
          context.showSnackBar(
            localizations.noFolderWasSelected,
            isError: true,
          );
        }
        return;
      }
    }

    if (!context.mounted) {
      return;
    }

    _showTransferStatusDialog(context, localizations);

    context.read<BookDetailsBloc>().add(
      SendToEReaderViaBrowser(
        bookId: book.id.toString(),
        code: code,
        isKindle: isKindle,
        title: book.title,
        send2ereaderUrl: context.read<SettingsBloc>().state.send2ereaderUrl,
        downloadToDeviceFirst: storeOnDevice,
        selectedDirectory: selectedDirectory,
        schema: settingsState.downloadSchema,
        pathTemplate: settingsState.downloadPathTemplate,
      ),
    );
  }

  void _sendToEReaderByEmail(
    BuildContext context,
    AppLocalizations localizations,
    EReaderEmailSelection selection,
  ) {
    _showTransferStatusDialog(context, localizations);

    context.read<BookDetailsBloc>().add(
      SendToEReaderByEmail(
        bookId: book.id.toString(),
        format: selection.format,
        conversion: selection.conversion,
        recipients: selection.recipients,
      ),
    );
  }

  void _showTransferStatusDialog(
    BuildContext context,
    AppLocalizations localizations,
  ) {
    final outerContext = context;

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
              listenWhen:
                  (previous, current) =>
                      previous.sendToEReaderState != current.sendToEReaderState,
              listener: (context, state) {
                if (state.sendToEReaderState == SendToEReaderState.success) {
                  outerContext.showSnackBar(
                    localizations.successfullySentToEReader,
                    isError: false,
                  );
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  }
                } else if (state.sendToEReaderState ==
                    SendToEReaderState.error) {
                  outerContext.showSnackBar(
                    state.errorMessage ?? localizations.transferFailed,
                    isError: true,
                  );
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  }
                }
              },
              buildWhen:
                  (previous, current) =>
                      previous.sendToEReaderState !=
                          current.sendToEReaderState ||
                      previous.sendToEReaderProgress !=
                          current.sendToEReaderProgress,
              builder: (context, state) {
                return SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildStatusIcon(state.sendToEReaderState, context),
                        const SizedBox(height: 20),
                        Text(
                          _getStatusMessage(
                            state.sendToEReaderState,
                            localizations,
                          ),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),

                        if (state.sendToEReaderState ==
                            SendToEReaderState.loading)
                          LinearProgressIndicator(
                            backgroundColor: Colors.grey[200],
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Theme.of(context).primaryColor,
                            ),
                          ),

                        if (state.sendToEReaderState ==
                                SendToEReaderState.downloading ||
                            state.sendToEReaderState ==
                                SendToEReaderState.uploading)
                          Column(
                            children: [
                              LinearProgressIndicator(
                                backgroundColor: Colors.grey[200],
                                value:
                                    state.sendToEReaderProgress > 0
                                        ? state.sendToEReaderProgress / 100
                                        : null,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  Theme.of(context).primaryColor,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${state.sendToEReaderProgress}%',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ],
                          ),

                        if (state.errorMessage != null &&
                            state.sendToEReaderState ==
                                SendToEReaderState.error)
                          Padding(
                            padding: const EdgeInsets.only(top: 8.0),
                            child: Text(
                              state.errorMessage!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                            ),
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
                                if (state.sendToEReaderState ==
                                        SendToEReaderState.loading ||
                                    state.sendToEReaderState ==
                                        SendToEReaderState.downloading ||
                                    state.sendToEReaderState ==
                                        SendToEReaderState.uploading) {
                                  context.read<BookDetailsBloc>().add(
                                    CancelSendToEReader(),
                                  );
                                }
                                Navigator.of(context).pop();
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
                                      state.sendToEReaderState ==
                                                  SendToEReaderState.success ||
                                              state.sendToEReaderState ==
                                                  SendToEReaderState.error
                                          ? Icons.close
                                          : Icons.cancel_rounded,
                                      color:
                                          Theme.of(
                                            context,
                                          ).colorScheme.onSecondaryContainer,
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      state.sendToEReaderState ==
                                                  SendToEReaderState.success ||
                                              state.sendToEReaderState ==
                                                  SendToEReaderState.error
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

  Widget _buildStatusIcon(SendToEReaderState state, BuildContext context) {
    switch (state) {
      case SendToEReaderState.initial:
      case SendToEReaderState.loading:
        return const CircularProgressIndicator();
      case SendToEReaderState.downloading:
        return const Icon(Icons.download_rounded, size: 48);
      case SendToEReaderState.uploading:
        return const Icon(Icons.upload_rounded, size: 48);
      case SendToEReaderState.success:
        return Icon(
          Icons.check_circle,
          size: 48,
          color: Theme.of(context).colorScheme.primary,
        );
      case SendToEReaderState.error:
        return Icon(
          Icons.error_outline,
          size: 48,
          color: Theme.of(context).colorScheme.error,
        );
      case SendToEReaderState.cancelled:
        return Icon(
          Icons.cancel_outlined,
          size: 48,
          color: Theme.of(context).colorScheme.secondary,
        );
    }
  }

  String _getStatusMessage(
    SendToEReaderState state,
    AppLocalizations localizations,
  ) {
    switch (state) {
      case SendToEReaderState.initial:
      case SendToEReaderState.loading:
        return localizations.preparingTransfer;
      case SendToEReaderState.downloading:
        return localizations.downloadingBook;
      case SendToEReaderState.uploading:
        return localizations.sendToEReader;
      case SendToEReaderState.success:
        return localizations.successfullySentToEReader;
      case SendToEReaderState.error:
        return localizations.transferFailed;
      case SendToEReaderState.cancelled:
        return localizations.transferCancelled;
    }
  }
}
