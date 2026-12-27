import 'dart:typed_data';

import 'pdf_partial_document.dart';
import 'pdf_view_settings.dart';

/// The parameters handed to a native PDF view when it is first created.
///
/// Exactly one document source is expected:
///
/// * [filePath]: a file on disk, as a plain path or a URI. Every
///   implementation accepts `file:` URIs; Android also opens `content:` URIs.
/// * [assetPath]: a Flutter asset key such as `assets/manual.pdf`, which the
///   implementation resolves in the app bundle itself.
/// * [pdfData]: the raw bytes of the document.
/// * [partialDocument]: a document that is still downloading. Only for a
///   [PdfPartialDocumentPlatform], which opened it.
///
/// Sources that need work in Dart first (a download, for example) are
/// resolved by `flutter_pdfview` before the view is created and arrive here as
/// a [filePath].
class PdfViewCreationParams {
  /// Creates the creation parameters for a native PDF view.
  PdfViewCreationParams({
    this.filePath,
    this.assetPath,
    this.pdfData,
    this.partialDocument,
    required this.settings,
  });

  /// The path or URI of the document to load from disk.
  final String? filePath;

  /// The key of a Flutter asset holding the document, as listed in
  /// `pubspec.yaml` (for example `assets/manual.pdf`, or
  /// `packages/<package>/assets/manual.pdf` for a package's asset).
  final String? assetPath;

  /// The binary data of a PDF document.
  final Uint8List? pdfData;

  /// A document that is still downloading. Not part of [toMap].
  final PdfPartialDocument? partialDocument;

  /// The initial settings of the view.
  final PdfViewSettings settings;

  /// Serializes the document source and every setting into the wire format
  /// expected by the native view factories.
  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'filePath': filePath,
      'assetPath': assetPath,
      'pdfData': pdfData,
      ...settings.toMap(),
    };
  }
}
