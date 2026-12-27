import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../engine/engine.dart';
import 'document_fonts.dart';
import 'document_opener.dart';

/// A document whose pages are drawn without a viewer.
class RustPdfDocument extends PdfPlatformDocument implements PdfTextPlatformDocument {
  /// Takes ownership of [_document].
  RustPdfDocument(this._document) : _fonts = DocumentFonts(_document);

  final PdfEngineDocument _document;
  final DocumentFonts _fonts;
  final Set<_Render> _renders = <_Render>{};
  Future<void>? _closing;

  @override
  List<Size> get pageSizes => _document.pageSizes;

  @override
  PdfPlatformRender render(PdfPageRenderParams params) {
    final _Render render = _Render();
    _renders.add(render);
    unawaited(
      render._start(_document, params, _fonts.ready).whenComplete(() => _renders.remove(render)),
    );
    return render;
  }

  @override
  Future<PdfTextPage> pageText(int pageIndex) async {
    try {
      return await _document.pageText(pageIndex);
    } catch (error, stack) {
      Error.throwWithStackTrace(_documentException(error), stack);
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() {
    for (final _Render render in _renders.toList()) {
      render.cancel();
    }
    _fonts.close();
    return _document.close();
  }
}

PdfDocumentException _documentException(Object error) => switch (error) {
  PdfEngineException(:final String? message) => PdfDocumentException(
    documentErrorOf(error),
    message,
  ),
  _ => PdfDocumentException(PdfDocumentError.internal, '$error'),
};

class _Render extends PdfPlatformRender {
  final Completer<Uint8List?> _pixels = Completer<Uint8List?>();
  PdfRenderTask? _task;

  @override
  Future<Uint8List?> get pixels => _pixels.future;

  Future<void> _start(
    PdfEngineDocument document,
    PdfPageRenderParams params,
    Future<void>? fonts,
  ) async {
    try {
      if (params.pageIndex < 0 ||
          params.pageIndex >= document.pageSizes.length ||
          !params.scale.isFinite ||
          params.scale <= 0 ||
          params.width <= 0 ||
          params.height <= 0 ||
          params.width > PdfPageRenderParams.maxSide ||
          params.height > PdfPageRenderParams.maxSide ||
          params.width * params.height > PdfPageRenderParams.maxPixels ||
          params.x < -0x80000000 ||
          params.x > 0x7fffffff ||
          params.y < -0x80000000 ||
          params.y > 0x7fffffff ||
          params.colorMode == PdfColorMode.system) {
        throw const PdfEngineException(PdfEngineError.invalidArgument);
      }
      if (fonts != null) {
        await fonts;
        if (_pixels.isCompleted) return;
      }
      final PdfRenderTask task = _task = document.render(
        PdfRenderRequest(
          pageIndex: params.pageIndex,
          scale: params.scale,
          x: params.x,
          y: params.y,
          width: params.width,
          height: params.height,
          dark: params.colorMode == PdfColorMode.dark,
          tint: params.colorMode == PdfColorMode.sepia ? kPdfSepiaPaper : null,
        ),
      );
      final Uint8List? pixels = await task.pixels;
      if (!_pixels.isCompleted) _pixels.complete(pixels);
    } catch (error, stack) {
      if (!_pixels.isCompleted) _pixels.completeError(_documentException(error), stack);
    }
  }

  @override
  void cancel() {
    if (_pixels.isCompleted) return;
    _pixels.complete(null);
    _task?.cancel();
  }
}
