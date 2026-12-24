import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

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

  /// The contents of the index, or null without a readable one.
  Future<Object?> readIndex() async {
    try {
      return jsonDecode(await _index.readAsString());
    } on FileSystemException {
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

  /// Deletes every document whose file name is not in [names].
  Future<void> keepOnly(Set<String> names) async {
    await for (final FileSystemEntity file in Directory(path).list()) {
      final String name = file.uri.pathSegments.last;
      if (file is File && name.endsWith('.pdf') && !names.contains(name)) await file.delete();
    }
  }
}
