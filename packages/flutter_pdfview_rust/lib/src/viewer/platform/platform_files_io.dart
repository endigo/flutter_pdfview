import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// Whether [writeImageFile] can work on this platform.
const bool canWriteFiles = true;

/// Reads the document that `PdfViewCreationParams.filePath` names: a path, a
/// `file:` URI or, on Android, a `content:` URI.
Future<Uint8List> readDocumentFile(String filePath) =>
    withDocumentPath(filePath, (String path, bool temporary) => _readFile(path));

/// Resolves a local path for the duration of [use], including Android copies.
Future<T> withDocumentPath<T>(String filePath, Future<T> Function(String, bool) use) async {
  if (Platform.isAndroid && filePath.toLowerCase().startsWith('content:')) {
    return withContentPath(filePath, (String copy) => use(copy, true));
  }
  if (RegExp('^[a-z][a-z0-9+.-]+://', caseSensitive: false).hasMatch(filePath) &&
      !_isFileUri(filePath)) {
    throw PdfDocumentException(
      PdfDocumentError.notFound,
      'cannot create document: Only file paths and file: URIs can be opened, not $filePath.',
    );
  }
  final String path = localPath(filePath);
  if (await FileSystemEntity.type(path) != FileSystemEntityType.file) {
    throw PdfDocumentException(
      PdfDocumentError.notFound,
      'cannot create document: File not found at $path.',
    );
  }
  return use(path, false);
}

Future<Uint8List> _readFile(String path) async {
  try {
    return await File(path).readAsBytes();
  } on FileSystemException catch (error) {
    throw PdfDocumentException(
      PdfDocumentError.notFound,
      'cannot create document: File is not readable at $path: '
      '${error.osError?.message ?? error.message}.',
    );
  }
}

const MethodChannel _android = MethodChannel('plugins.endigo.io/pdfview_android_rust');

/// Reads a temporary copy of a content URI.
@visibleForTesting
Future<Uint8List> readContentUri(String uri) => withContentPath(uri, _readFile);

/// Opens a document that another Android app provides.
///
/// Only Android itself can open it, so `flutter_pdfview_android_rust` copies it
/// to a temporary file.
@visibleForTesting
Future<T> withContentPath<T>(String uri, Future<T> Function(String) use) async {
  final String path;
  try {
    path = (await _android.invokeMethod<String>('copyContent', uri))!;
  } on PlatformException catch (error) {
    throw PdfDocumentException(
      PdfDocumentError.notFound,
      'cannot create document: Could not open $uri: ${error.message}.',
    );
  }
  final File copy = File(path);
  try {
    return await use(path);
  } finally {
    await copy.delete().then<void>((_) {}, onError: (_) {});
  }
}

bool _isFileUri(String path) => path.toLowerCase().startsWith('file:');

/// The path that [filePath], a path or a `file:` URI, refers to.
///
/// Apps often build the URI by hand, so one with unescaped characters that
/// does not parse as intended is read literally instead of being rejected.
String localPath(String filePath) {
  if (!_isFileUri(filePath)) return filePath;
  final Uri? uri = Uri.tryParse(filePath);
  if (uri != null && !uri.hasQuery && !uri.hasFragment) {
    final bool keepHost = Platform.isWindows && uri.host != 'localhost';
    try {
      return (keepHost ? uri : uri.replace(host: '')).toFilePath();
    } on UnsupportedError {
      // Falls through to the literal reading.
    } on ArgumentError {
      // Malformed percent escapes; read literally too.
    }
  }
  String path = filePath.substring('file:'.length);
  if (path.startsWith('//')) {
    final int slash = path.indexOf('/', 2);
    path = slash < 0 ? path.substring(2) : path.substring(slash);
  }
  try {
    return Uri.decodeComponent(path);
  } on ArgumentError {
    return path;
  }
}

/// Writes [png] to [fileName] and returns the absolute path.
///
/// Missing directories are created. The file is renamed into place so a reader
/// never sees half an image.
Future<String> writeImageFile(String fileName, Uint8List png) async {
  final File file = File(fileName).absolute;
  await file.parent.create(recursive: true);
  final File temporary = File('${file.path}.$pid-${DateTime.now().microsecondsSinceEpoch}.tmp');
  try {
    await temporary.writeAsBytes(png, flush: true);
    await temporary.rename(file.path);
  } on FileSystemException {
    if (temporary.existsSync()) temporary.deleteSync();
    rethrow;
  }
  return file.path;
}
