import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

/// Marks a cover when the book is on this device.
class DownloadedBadge extends StatelessWidget {
  final String uuid;
  final int bookId;
  final double size;

  const DownloadedBadge({
    super.key,
    required this.uuid,
    required this.bookId,
    this.size = 25,
  });

  bool _isDownloaded(DownloadManager downloads) {
    if (uuid.isNotEmpty) return downloads.isBookDownloaded(uuid);
    // CWA 5 lists books without their uuid.
    final known = GetIt.instance<OfflineLibraryRepository>().uuidsOf(bookId);
    return known.any(
      (uuid) =>
          downloads.isBookDownloaded(uuid) &&
          downloads.originOf(uuid) == downloads.currentServer,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!GetIt.instance.isRegistered<DownloadManager>()) {
      return const SizedBox.shrink();
    }
    final downloads = GetIt.instance<DownloadManager>();
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        if (!_isDownloaded(downloads)) return const SizedBox.shrink();
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.surface.withValues(alpha: 0.8),
          ),
          child: Icon(
            Icons.download_done_rounded,
            size: size * 0.75,
            color: scheme.primary,
            semanticLabel: AppLocalizations.of(context)!.bookAlreadyDownloaded,
          ),
        );
      },
    );
  }
}
