import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../document/document_opener.dart';
import '../engine/engine.dart';

/// Opens the document of one viewer, retrying in place with other passwords.
class DocumentSession {
  /// Creates a session for the source in `params`. Nothing is read until [open].
  DocumentSession({
    required PdfViewCreationParams params,
    required PdfEngine Function() createEngine,
    required this.onOpened,
    required this.onFailed,
  }) : _opener = DocumentOpener(
         filePath: params.filePath,
         assetPath: params.assetPath,
         pdfData: params.pdfData,
         createEngine: createEngine,
       );

  final DocumentOpener _opener;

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
  /// Returns whether the document is now open. A newer attempt or [dispose]
  /// silently ends an older one, which then returns false.
  Future<bool> open(String? password) async {
    final int attempt = ++_attempt;
    this.password = password;
    try {
      final Uint8List? bytes = _bytes ?? await _opener.read(allowRetry: true);
      if (attempt != _attempt) return false;
      _bytes = bytes;
      final PdfEngineDocument document = await _opener.open(bytes, password: password);
      if (attempt != _attempt) {
        closeUnused(document);
        return false;
      }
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
  void dispose() {
    _attempt++;
    _bytes = null;
    _opener.releaseSnapshot();
    final PdfEngineDocument? document = _document;
    _document = null;
    if (document != null) closeUnused(document);
  }
}
