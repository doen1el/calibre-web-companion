import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:calibre_web_companion/shared/widgets/app_options_sheet.dart';
import 'package:flutter/material.dart';

IconData bookFormatIcon(String format) => switch (format.toLowerCase()) {
  'epub' => Icons.menu_book,
  'pdf' => Icons.picture_as_pdf,
  'cbz' || 'cbr' => Icons.collections_bookmark_rounded,
  'kepub' => Icons.book,
  _ => Icons.file_present,
};

/// The format to open without asking, or null when the user has to choose.
String? resolveReaderFormat(List<String> formats, String preferredFormat) {
  final available = formats.map((f) => f.toLowerCase()).toSet();
  if (available.isEmpty) return 'epub';
  if (available.length == 1) return available.first;
  final preferred = preferredFormat.toLowerCase();
  return available.contains(preferred) ? preferred : null;
}

Future<String?> pickReaderFormat(
  BuildContext context, {
  required List<String> formats,
  required String preferredFormat,
  Set<String> downloadedFormats = const {},
}) async {
  final resolved = resolveReaderFormat(formats, preferredFormat);
  if (resolved != null) return resolved;

  final localizations = AppLocalizations.of(context)!;
  final available = formats.map((f) => f.toLowerCase()).toSet();

  return showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder:
        (sheetContext) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppOptionsSheetHeader(title: localizations.chooseFormat),
                for (final format in available)
                  AppOptionTile(
                    icon: bookFormatIcon(format),
                    title: format.toUpperCase(),
                    subtitle:
                        downloadedFormats.contains(format)
                            ? localizations.formatAlreadyDownloaded
                            : null,
                    onTap: () => Navigator.pop(sheetContext, format),
                  ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
  );
}
