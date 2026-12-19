import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../engine/engine.dart';
import 'platform/platform_files.dart';
import 'platform/source_exception.dart';

/// Opens the document of one viewer, retrying in place with other passwords.
class DocumentSession {
  /// Creates a session for the source in [params]. Nothing is read until [open].
  DocumentSession({
    required this.params,
    required this.createEngine,
    required this.onOpened,
    required this.onFailed,
  });

  /// Names the document source.
  final PdfViewCreationParams params;

  /// Creates the engine on the first attempt.
  final PdfEngine Function() createEngine;

  /// Receives the document once it is open.
  final void Function(PdfEngineDocument document) onOpened;

  /// Receives the reason an attempt failed; the second argument is set when a
  /// password is needed.
  final void Function(String message, PDFPasswordFailure? passwordFailure) onFailed;

  PdfEngineDocument? _document;
  PdfEngine? _engine;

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
    final String? given = password == null || password.isEmpty ? null : password;
    String message;
    PDFPasswordFailure? passwordFailure;
    try {
      final Uint8List bytes = _bytes ?? await _readSource();
      if (attempt != _attempt) return false;
      _bytes = bytes;
      final PdfEngineDocument document = await (_engine ??= _loadEngine()).open(
        bytes,
        password: given,
      );
      if (attempt != _attempt) {
        _close(document);
        return false;
      }
      if (document.pageSizes.isNotEmpty) {
        _bytes = null;
        _document = document;
        onOpened(document);
        return true;
      }
      _close(document);
      message = 'PDF has no pages.';
    } on PdfSourceException catch (error) {
      message = error.message;
    } on PdfEngineException catch (error) {
      (message, passwordFailure) = _describe(error, passwordGiven: given != null);
    } on Exception catch (error) {
      message = 'cannot create document: $error';
    }
    if (attempt != _attempt) return false;
    onFailed(message, passwordFailure);
    return false;
  }

  PdfEngine _loadEngine() {
    try {
      return createEngine();
    } on PdfEngineException {
      rethrow;
    } on Object catch (error) {
      // A missing native library surfaces as an ArgumentError.
      throw PdfEngineException(PdfEngineError.unavailable, '$error');
    }
  }

  Future<Uint8List> _readSource() async {
    final String? filePath = params.filePath;
    if (filePath != null) return readDocumentFile(filePath);
    final String? asset = params.assetPath;
    if (asset != null) {
      final ByteData data;
      try {
        data = await rootBundle.load(asset);
      } on FlutterError {
        throw PdfSourceException(
          'cannot create document: Asset not found: $asset. '
          'Is it listed under flutter/assets in pubspec.yaml?',
        );
      }
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final Uint8List? data = params.pdfData;
    if (data == null) {
      throw const PdfSourceException(
        'cannot create document: No filePath, assetPath or pdfData provided.',
      );
    }
    if (data.isEmpty) {
      throw const PdfSourceException('cannot create document: pdfData is empty.');
    }
    return data;
  }

  static (String, PDFPasswordFailure?) _describe(
    PdfEngineException error, {
    required bool passwordGiven,
  }) {
    final String details = error.message == null ? '' : ' (${error.message})';
    return switch (error.error) {
      PdfEngineError.passwordMissing || PdfEngineError.passwordIncorrect => (
        'Password required or incorrect password.',
        passwordGiven ? PDFPasswordFailure.incorrect : PDFPasswordFailure.missing,
      ),
      PdfEngineError.invalid => (
        'cannot create document: File not in PDF format or corrupted.',
        null,
      ),
      PdfEngineError.unsupportedEncryption => (
        'cannot create document: The document uses encryption that is not supported.',
        null,
      ),
      PdfEngineError.unavailable => (
        'cannot create document: The PDF engine could not be loaded$details.',
        null,
      ),
      PdfEngineError.invalidArgument ||
      PdfEngineError.internal => ('cannot create document: The PDF engine failed$details.', null),
    };
  }

  void _close(PdfEngineDocument document) {
    unawaited(
      document.close().catchError((Object error) {
        debugPrint('flutter_pdfview: closing a document failed: $error');
      }),
    );
  }

  /// Closes the document and ends any attempt that is still running.
  void dispose() {
    _attempt++;
    _bytes = null;
    final PdfEngineDocument? document = _document;
    _document = null;
    if (document != null) _close(document);
  }
}
