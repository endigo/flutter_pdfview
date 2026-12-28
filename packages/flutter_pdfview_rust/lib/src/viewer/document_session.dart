import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../document/document_opener.dart';
import '../engine/engine.dart';
import '../engine/web/buffer_stub.dart' if (dart.library.js_interop) '../engine/web/buffer.dart';

/// Opens the document of one viewer, retrying in place with other passwords.
class DocumentSession {
  /// Creates a session for the source in `params`. Nothing is read until [open].
  DocumentSession({
    required this._params,
    required this._createEngine,
    required this.onOpened,
    required this.onFailed,
  }) : _downloading = switch (_params.partialDocument) {
         final PdfGrowingDocument document => document,
         _ => null,
       };

  final PdfViewCreationParams _params;
  final PdfEngine Function() _createEngine;

  /// The document of the first [open], if it was still downloading before that.
  PdfGrowingDocument? _downloading;

  late final DocumentOpener _opener = DocumentOpener(
    filePath: _params.filePath ?? _downloadedPath,
    assetPath: _params.assetPath,
    pdfData: _params.pdfData,
    createEngine: _createEngine,
  );
  String? _downloadedPath;

  /// Receives the document once it is open.
  final void Function(PdfEngineDocument document) onOpened;

  /// Receives the reason an attempt failed; the second argument is set when a
  /// password is needed.
  final void Function(String message, PDFPasswordFailure? passwordFailure) onFailed;

  PdfEngineDocument? _document;

  /// Kept only until the document opens, so a password can be retried without
  /// reading the source again.
  Uint8List? _bytes;
  int _attempt = 0;

  /// The open document, if any.
  PdfEngineDocument? get document => _document;

  /// Whether [open] was ever called.
  bool get hasStarted => _attempt > 0;

  /// The password of the last attempt.
  String? password;

  /// Reads the source and opens it with [password].
  ///
  /// Returns whether the document is now open. A newer attempt or [close]
  /// silently ends an older one, which then returns false.
  Future<bool> open(String? password) async {
    final int attempt = ++_attempt;
    this.password = password;
    if (_downloading case final PdfGrowingDocument document) {
      _downloading = null;
      _document = document;
      onOpened(document);
      return true;
    }
    try {
      final Uint8List? bytes = _bytes ?? await _opener.read(allowRetry: true);
      if (attempt != _attempt) return false;
      _bytes = bytes;
      final PdfEngineDocument document = await _opener.open(bytes, password: password);
      if (attempt != _attempt) {
        closeUnused(document);
        return false;
      }
      // The worker has its own copy. Only the viewer's downloads and asset
      // loads are disposable, and only once password retries have finished.
      if (bytes != null && _params.pdfData == null) releaseBuffer(bytes);
      _bytes = null;
      _opener.releaseSnapshot();
      _document = document;
      onOpened(document);
      return true;
    } on PdfDocumentException catch (error) {
      if (attempt != _attempt) return false;
      final PDFPasswordFailure? failure = switch (error.error) {
        PdfDocumentError.passwordMissing || PdfDocumentError.passwordIncorrect =>
          password == null || password.isEmpty
              ? PDFPasswordFailure.missing
              : PDFPasswordFailure.incorrect,
        _ => null,
      };
      if (failure == null) _opener.releaseSnapshot();
      onFailed(error.message!, failure);
      return false;
    }
  }

  /// Closes the document and ends any attempt that is still running.
  void close() {
    _attempt++;
    _bytes = null;
    final PdfEngineDocument? document = _document ?? _downloading;
    _document = _downloading = null;
    if (document is PdfGrowingDocument) _downloadedPath = document.filePath;
    _opener.releaseSnapshot();
    if (document != null) closeUnused(document);
  }
}
