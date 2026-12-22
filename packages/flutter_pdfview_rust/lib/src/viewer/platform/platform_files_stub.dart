import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// Whether [writeImageFile] can work on this platform.
const bool canWriteFiles = false;

/// Reads the document that `PdfViewCreationParams.filePath` names.
Future<Uint8List> readDocumentFile(String filePath) => throw const PdfDocumentException(
  PdfDocumentError.notFound,
  'cannot create document: Files cannot be read here.',
);

/// Writes [png] to [fileName] and returns the absolute path.
Future<String> writeImageFile(String fileName, Uint8List png) =>
    throw UnsupportedError('Files cannot be written here.');
