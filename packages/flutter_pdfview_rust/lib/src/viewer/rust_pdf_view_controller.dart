import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../engine/engine.dart';
import 'platform/platform_files.dart';
import 'scene_painter.dart';
import 'screenshot.dart';
import 'viewer_core.dart';
import 'viewport_model.dart';

/// Controls one viewer on behalf of the app.
class RustPdfViewController
    implements
        PdfViewPlatformController,
        PdfOutlinePlatformController,
        PdfSelectionPlatformController,
        PdfCoordinatesPlatformController,
        PdfLayoutPlatformController {
  /// Creates the controller of [core].
  ///
  /// [createPainter] draws the current scene for a screenshot, and
  /// [decodePixels] its images.
  RustPdfViewController({
    required this.core,
    required this.createPainter,
    required this.decodePixels,
  });

  /// The viewer.
  final ViewerCore core;

  /// Creates a painter for the current state.
  final ScenePainter Function() createPainter;

  /// Turns pixels into an image.
  final Future<ui.Image> Function(Uint8List pixels, int width, int height) decodePixels;

  Future<void> _positions = Future<void>.value();
  Future<void> _scales = Future<void>.value();

  @override
  void updateCallbacks(PdfViewCallbacks callbacks) => core.callbacks = callbacks;

  @override
  void dispose() => core.callbacks = null;

  @override
  Future<int?> getPageCount() async => core.pageSizes?.length;

  @override
  Future<int?> getCurrentPage() async =>
      core.viewport.layout == null ? null : core.viewport.currentPage;

  @override
  Future<bool?> setPage(int page, {bool withAnimation = false}) async =>
      core.goToPage(page, animate: withAnimation);

  @override
  Future<Size> getCurrentPageSize() async {
    if (core.viewport.layout == null) {
      throw PlatformException(code: 'INVALID_STATE', message: 'No page loaded');
    }
    return core.pageSizes![core.viewport.currentPage];
  }

  @override
  Future<Offset> getPosition() async {
    await _positions;
    return core.position;
  }

  @override
  Future<bool> setPosition(Offset position) {
    final Future<bool> result = _positions.then((_) {
      if (!position.isFinite) {
        throw PlatformException(code: 'INVALID_ARGS', message: 'position must be finite');
      }
      if (core.isDisposed || core.viewport.layout == null) return false;
      core.motion.stop();
      core.viewport.scrollTo(-position);
      return true;
    });
    // A failed call must not stop the ones queued behind it.
    _positions = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<double> getScale() async {
    await _scales;
    return core.viewport.zoom;
  }

  @override
  Future<bool> setScale(double scale) {
    final Future<bool> result = _scales.then((_) {
      if (!scale.isFinite || scale <= 0) {
        throw PlatformException(code: 'INVALID_ARGS', message: 'scale must be > 0');
      }
      if (core.isDisposed) return false;
      core.motion.stop();
      core.viewport.zoomTo(scale, core.viewport.size.center(Offset.zero));
      core.settleZoom();
      return true;
    });
    _scales = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<PdfPagePosition?> viewToPage(Offset offset) async {
    await _movesAskedFor();
    if (core.isDisposed) return null;
    final PagePoint? at = core.viewport.hitTest(offset);
    return at == null ? null : PdfPagePosition(pageIndex: at.page, position: at.point);
  }

  @override
  Future<Offset?> pageToView(PdfPagePosition position) async {
    await _movesAskedFor();
    final int pageCount = core.viewport.layout?.pageCount ?? 0;
    if (core.isDisposed || position.pageIndex < 0 || position.pageIndex >= pageCount) return null;
    return core.viewport.pointInViewport((page: position.pageIndex, point: position.position));
  }

  Future<void> _movesAskedFor() => Future.wait(<Future<void>>[_positions, _scales]);

  @override
  Future<bool> setZoomLimits(double minZoom, double midZoom, double maxZoom) async {
    if (!minZoom.isFinite || !maxZoom.isFinite || minZoom <= 0 || maxZoom < minZoom) {
      throw PlatformException(
        code: 'INVALID_ARGS',
        message: 'Expected 0 < minZoom \u{2264} maxZoom',
      );
    }
    if (core.isDisposed) return false;
    core.navigator.doubleTapZoom = midZoom.isFinite ? midZoom.clamp(minZoom, maxZoom) : null;
    core.setZoomLimits(minZoom, maxZoom);
    return true;
  }

  @override
  Future<String> getScreenshot(String fileName) async {
    // The documented value for a failure. There are no files in a browser.
    if (!canWriteFiles) return '';
    if (fileName.isEmpty) throw _screenshotError('fileName is required');
    if (!_hasDirectory(fileName)) {
      throw _screenshotError('fileName must include a directory path');
    }
    final PdfEngineDocument? document = core.document;
    if (document == null || core.viewport.layout == null) {
      throw _screenshotError('PDFView is not laid out yet');
    }
    try {
      final Uint8List? png = await captureScene(
        scene: createPainter(),
        document: document,
        decodePixels: decodePixels,
      );
      if (png == null) throw _screenshotError('Failed to generate image');
      return await writeImageFile(fileName, png);
    } on PlatformException {
      rethrow;
    } on Exception catch (error) {
      throw _screenshotError('Failed to generate image', error.toString());
    }
  }

  static bool _hasDirectory(String fileName) =>
      fileName.contains('/') ||
      (defaultTargetPlatform == TargetPlatform.windows && fileName.contains(r'\'));

  static PlatformException _screenshotError(String message, [String? details]) =>
      PlatformException(code: 'FAIL', message: message, details: details);

  @override
  Future<bool> unlock(String password) => core.unlock(password);

  @override
  Future<bool> reload() => core.reload();

  @override
  Future<void> updateSettings(Map<String, dynamic> updates) async => core.applySettings(updates);

  @override
  Future<Set<PdfLayoutFeature>> getLayoutFeatures() async => const <PdfLayoutFeature>{
    PdfLayoutFeature.horizontalPaging,
    PdfLayoutFeature.doublePage,
    PdfLayoutFeature.rtl,
  };

  @override
  Future<bool> isOutlineSupported() async => true;

  @override
  Future<List<PdfOutlineEntry>> getOutline() async {
    final PdfEngineDocument? document = core.document;
    if (document == null) {
      throw PlatformException(code: 'INVALID_STATE', message: 'No document is open');
    }
    try {
      return await document.outline();
    } on PdfEngineException catch (error) {
      throw PlatformException(code: 'FAIL', message: 'Failed to read the outline: $error');
    }
  }

  @override
  Future<bool> isTextLayerSupported() async => true;

  @override
  Future<List<PdfTextMatch>> searchText(String query, {bool caseSensitive = false}) async =>
      core.isDisposed
      ? const <PdfTextMatch>[]
      : core.text.searchText(query, caseSensitive: caseSensitive);

  @override
  Future<PdfTextMatch?> nextMatch() async => core.isDisposed ? null : core.text.stepMatch(1);

  @override
  Future<PdfTextMatch?> previousMatch() async => core.isDisposed ? null : core.text.stepMatch(-1);

  @override
  Future<PdfTextMatch?> setCurrentMatch(int index) async =>
      core.isDisposed ? null : core.text.activateMatch(index);

  @override
  Future<void> clearSearch() async {
    if (!core.isDisposed) core.text.clearSearch();
  }

  @override
  Future<String?> getSelectedText() async => core.isDisposed ? null : core.text.selectedText();

  @override
  Future<List<PdfTextArea>> getSelectedTextAreas() async =>
      core.isDisposed ? const <PdfTextArea>[] : core.text.selectedAreas();

  @override
  Future<void> clearSelection() async {
    if (!core.isDisposed) core.text.clearSelection();
  }
}
