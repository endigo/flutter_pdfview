import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'download_io.dart';

/// A folder for saved documents, inside the cache folder of the app.
final class PdfFolder {
  PdfFolder._(this.path);

  /// Opens the folder called [name], creating it if needed.
  static Future<PdfFolder?> open(String name) async {
    final Directory caches = await getApplicationCacheDirectory();
    final Directory folder = Directory('${caches.path}/flutter_pdfview/$name');
    await folder.create(recursive: true);
    return PdfFolder._(folder.path);
  }

  /// The absolute path. It can differ between runs: iOS moves apps on an update.
  final String path;

  File get _index => File('$path/index.json');

  /// The contents of the index, or null if it is missing or damaged.
  Future<Object?> readIndex() async {
    try {
      return jsonDecode(utf8.decode(await _index.readAsBytes()));
    } on PathNotFoundException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Replaces the index, so that a crash leaves either the old or the new one.
  Future<void> writeIndex(Object index) async {
    final File next = File('$path/index.next');
    await next.writeAsString(jsonEncode(index), flush: true);
    await next.rename(_index.path);
  }

  /// Deletes every document whose file name is not in [names]. Returns the paths
  /// of those that it could not delete.
  Future<List<String>> keepOnly(Set<String> names) async {
    final List<String> undeleted = <String>[];
    await for (final FileSystemEntity file in Directory(path).list()) {
      final String name = file.uri.pathSegments.last;
      if (file is! File || !name.endsWith('.pdf') || names.contains(name)) continue;
      try {
        await deleteFile('$path/$name');
      } on FileSystemException {
        undeleted.add('$path/$name');
      }
    }
    return undeleted;
  }
}
