import 'dart:io';

import 'package:calibre_web_companion/core/services/download_manager.dart';
import 'package:calibre_web_companion/core/services/reader_cache_service.dart';
import 'package:calibre_web_companion/features/offline/data/repositories/offline_library_repository.dart';
import 'package:docman/docman.dart';

class LocalCopyService {
  final DownloadManager downloadManager;
  final OfflineLibraryRepository offlineRepository;
  final ReaderCacheService readerCache;

  LocalCopyService({
    required this.downloadManager,
    required this.offlineRepository,
    required this.readerCache,
  });

  /// Deletes every downloaded format of the book from the device. The book
  /// stays registered when a file cannot be deleted.
  Future<void> remove(String uuid) async {
    for (final path in downloadManager.allBookPaths(uuid)) {
      await _deleteFile(path);
    }
    await downloadManager.unregisterDownload(uuid);
    await readerCache.remove(uuid);
    await offlineRepository.remove(uuid);
  }

  Future<void> _deleteFile(String path) async {
    if (Platform.isAndroid &&
        (path.startsWith('content://') || path.startsWith('file://'))) {
      final doc = await DocumentFile.fromUri(path);
      if (doc != null && doc.exists && !await doc.delete()) {
        throw FileSystemException('Could not delete the file', path);
      }
      return;
    }
    final file = File(path);
    if (file.existsSync()) await file.delete();
  }
}
