import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:web/web.dart' as web;

/// Whether [writeImageFile] can work on this platform.
const bool canWriteFiles = false;

/// Fetches the document that `PdfViewCreationParams.filePath` names.
///
/// A page has no access to the file system, so only URLs can be opened.
Future<Uint8List> readDocumentFile(String filePath) async {
  const Set<String> schemes = <String>{'http', 'https', 'blob', 'data'};
  if (!schemes.contains(Uri.tryParse(filePath)?.scheme)) {
    throw PdfDocumentException(
      PdfDocumentError.notFound,
      'cannot create document: A browser cannot open the file path $filePath. '
      'Use an asset, bytes, or an http(s), blob or data URL.',
    );
  }
  final web.Response response;
  try {
    response = await web.window.fetch(filePath.toJS).toDart;
  } on Object catch (error) {
    // The browser does not say whether the network or CORS refused it.
    throw PdfDocumentException(
      PdfDocumentError.notFound,
      'cannot create document: Could not fetch the document: $error',
    );
  }
  if (!response.ok) {
    throw PdfDocumentException(
      PdfDocumentError.notFound,
      'cannot create document: The server answered with HTTP status ${response.status}.',
    );
  }
  return (await response.arrayBuffer().toDart).toDart.asUint8List();
}

/// Writes [png] to [fileName] and returns the absolute path.
Future<String> writeImageFile(String fileName, Uint8List png) =>
    throw UnsupportedError('A browser cannot write files.');
