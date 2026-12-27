import 'dart:typed_data';

/// A file that is still being downloaded, and that can be read anywhere meanwhile.
abstract interface class PdfPartialFile {
  /// The size of the whole file in bytes.
  int get length;

  /// The bytes from [start] up to [end]. Fails if they cannot be had yet.
  Future<Uint8List> read(int start, int end);
}

/// A document that shows some pages before all of its file is there.
///
/// `FlutterPdfViewPlatform.buildView` gets it as
/// `PdfViewCreationParams.partialDocument`, and the viewer then closes it.
abstract interface class PdfPartialDocument {
  /// Reads the document from the complete file at [filePath] from now on.
  void complete(String filePath);

  /// Releases the document. Idempotent.
  Future<void> close();
}

/// Implemented by a `FlutterPdfViewPlatform` whose viewer shows a
/// [PdfPartialDocument].
///
/// It is separate from that class, so that implementations written before it
/// keep working: they get the document once it is downloaded.
abstract interface class PdfPartialDocumentPlatform {
  /// Opens [file] with [page] ready to show.
  ///
  /// Null if this document has to be complete first.
  Future<PdfPartialDocument?> openPartialDocument(PdfPartialFile file, {required int page});
}
