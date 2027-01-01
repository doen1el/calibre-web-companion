import 'package:calibre_web_companion/core/utils/saf_file_copy.dart';
import 'package:docman/docman.dart';

/// Remembers folder contents while many books are saved.
///
/// docman's `find` asks Android for the name of every file in the folder one
/// by one, so in a folder with thousands of books each lookup takes thousands
/// of queries.
class SafFolderIndex {
  final _contents = <String, Future<Map<String, SafEntry>?>>{};
  final _directories = <String, DocumentFile>{};
  Future<void> _previous = Future.value();

  Future<SafEntry?> find(DocumentFile folder, String name) async {
    final entries =
        await (_contents[folder.uri] ??= listSafDirectory(folder.uri));
    if (entries != null) return entries[name];

    final doc = await folder.find(name);
    return doc == null ? null : (uri: doc.uri, isDirectory: doc.isDirectory);
  }

  Future<void> add(DocumentFile folder, String name, SafEntry entry) async {
    (await _contents[folder.uri])?[name] = entry;
  }

  /// The subfolder [name], created when missing. `null` when that fails.
  ///
  /// One at a time: two books of a new author would otherwise both create the
  /// folder, and Android names the second one "Author (1)".
  Future<DocumentFile?> directory(DocumentFile parent, String name) {
    final result = _previous.then((_) => _directory(parent, name));
    _previous = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<DocumentFile?> _directory(DocumentFile parent, String name) async {
    final key = '${parent.uri}\n$name';
    final known = _directories[key];
    if (known != null) return known;

    final entry = await find(parent, name);
    final existing =
        entry != null && entry.isDirectory
            ? await DocumentFile.fromUri(entry.uri)
            : null;
    final directory = existing ?? await parent.createDirectory(name);
    if (directory == null) return null;

    if (existing == null) {
      await add(parent, name, (uri: directory.uri, isDirectory: true));
    }
    return _directories[key] = directory;
  }
}
