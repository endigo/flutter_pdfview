import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../engine/engine.dart';
import '../viewer/platform/platform_files.dart';

/// Reads and opens one document, for a viewer or to draw its pages without one.
///
/// Fails with a [PdfDocumentException] that always has a message.
class DocumentOpener {
  /// Creates an opener for the one source that is not null.
  DocumentOpener({this.filePath, this.assetPath, this.pdfData, required this.createEngine});

  /// The path or URI of a file.
  final String? filePath;

  /// The key of a Flutter asset.
  final String? assetPath;

  /// The bytes of the document.
  final Uint8List? pdfData;

  /// Creates the engine on the first [open].
  final PdfEngine Function() createEngine;

  PdfEngine? _engine;
  Future<PdfFileSnapshot>? _snapshot;

  /// Reads bytes only when the engine cannot open the source directly.
  /// A session that sets [allowRetry] must call [releaseSnapshot] when done.
  Future<Uint8List?> read({bool allowRetry = false}) => _describingFailures(() async {
    if (kIsWeb && allowRetry && pdfData == null && (filePath != null || assetPath != null)) {
      final PdfEngine engine = _engine ??= _loadEngine();
      if (engine is PdfBufferEngine) {
        Future<PdfFileSnapshot> snapshot() async {
          final data = filePath != null
              ? await readDocumentFile(filePath!)
              : await _readAsset(assetPath!);
          return engine.snapshotBytes(data);
        }

        await (_snapshot ??= snapshot());
        return null;
      }
    }
    if (filePath case final String path) {
      final PdfEngine engine = _engine ??= _loadEngine();
      if (engine is PdfFileEngine) {
        if (allowRetry) await (_snapshot ??= engine.snapshotFile(path));
        return null;
      }
      return readDocumentFile(path);
    }
    if (assetPath case final String asset) return _readAsset(asset);
    final Uint8List? data = pdfData;
    if (data == null) {
      throw const PdfDocumentException(
        PdfDocumentError.notFound,
        'cannot create document: No filePath, assetPath or pdfData provided.',
      );
    }
    if (data.isEmpty) {
      throw const PdfDocumentException(
        PdfDocumentError.invalid,
        'cannot create document: pdfData is empty.',
      );
    }
    return data;
  });

  /// Opens [bytes] or the native file. An empty [password] counts as none.
  Future<PdfEngineDocument> open(Uint8List? bytes, {String? password}) =>
      _describingFailures(() async {
        final PdfEngine engine = _engine ??= _loadEngine();
        final String? secret = password == null || password.isEmpty ? null : password;
        final PdfEngineDocument document;
        if (bytes != null) {
          document = await engine.open(bytes, password: secret);
        } else if (_snapshot case final Future<PdfFileSnapshot> file) {
          document = await (await file).open(password: secret);
        } else {
          document = await (engine as PdfFileEngine).openFile(filePath!, password: secret);
        }
        if (document.pageSizes.isNotEmpty) return document;
        closeUnused(document);
        throw const PdfDocumentException(PdfDocumentError.invalid, 'PDF has no pages.');
      });

  /// Also releases a snapshot still being read when the viewer goes away.
  void releaseSnapshot() {
    final Future<PdfFileSnapshot>? snapshot = _snapshot;
    _snapshot = null;
    if (snapshot == null) return;
    unawaited(
      snapshot
          .then<void>(
            (file) => file.close(),
            // A failed read is already reported by open.
            onError: (Object _) {},
          )
          .catchError((Object error) {
            debugPrint('flutter_pdfview: closing a snapshot failed: $error');
          }),
    );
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

  static Future<Uint8List> _readAsset(String asset) async {
    final ByteData data;
    try {
      data = await rootBundle.load(asset);
    } on FlutterError {
      throw PdfDocumentException(
        PdfDocumentError.notFound,
        'cannot create document: Asset not found: $asset. '
        'Is it listed under flutter/assets in pubspec.yaml?',
      );
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static Future<T> _describingFailures<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PdfDocumentException {
      rethrow;
    } on PdfEngineException catch (error) {
      throw PdfDocumentException(documentErrorOf(error), _describe(error));
    } on Exception catch (error) {
      throw PdfDocumentException(PdfDocumentError.internal, 'cannot create document: $error');
    }
  }

  static String _describe(PdfEngineException error) {
    final String details = error.message == null ? '' : ' (${error.message})';
    return switch (error.error) {
      PdfEngineError.passwordMissing ||
      PdfEngineError.passwordIncorrect => 'Password required or incorrect password.',
      PdfEngineError.invalid => 'cannot create document: File not in PDF format or corrupted.',
      PdfEngineError.unsupportedEncryption =>
        'cannot create document: The document uses encryption that is not supported.',
      PdfEngineError.unavailable =>
        'cannot create document: The PDF engine could not be loaded$details.',
      PdfEngineError.unreadable => 'cannot create document: The file cannot be read$details.',
      PdfEngineError.invalidArgument ||
      PdfEngineError.internal => 'cannot create document: The PDF engine failed$details.',
    };
  }
}

/// What [error] is called outside this package.
PdfDocumentError documentErrorOf(PdfEngineException error) => switch (error.error) {
  PdfEngineError.invalid => PdfDocumentError.invalid,
  PdfEngineError.passwordMissing => PdfDocumentError.passwordMissing,
  PdfEngineError.passwordIncorrect => PdfDocumentError.passwordIncorrect,
  PdfEngineError.unsupportedEncryption => PdfDocumentError.unsupported,
  PdfEngineError.invalidArgument => PdfDocumentError.invalidArgument,
  PdfEngineError.unavailable ||
  PdfEngineError.unreadable ||
  PdfEngineError.internal => PdfDocumentError.internal,
};

/// Closes a [document] that nobody waits for.
void closeUnused(PdfEngineDocument document) {
  unawaited(
    document.close().catchError((Object error) {
      debugPrint('flutter_pdfview: closing a document failed: $error');
    }),
  );
}
