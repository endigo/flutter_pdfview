import 'dart:typed_data';
import 'dart:ui' as ui;

import '../engine/engine.dart';
import 'scene_painter.dart';

/// Draws what [scene] shows into a PNG at the screen's resolution.
///
/// The visible part of each page is rendered anew: on screen it may still be a
/// blurred preview. Returns null when the document closed meanwhile.
Future<Uint8List?> captureScene({
  required ScenePainter scene,
  required PdfEngineDocument document,
  required Future<ui.Image> Function(Uint8List pixels, int width, int height) decodePixels,
}) async {
  final viewport = scene.viewport;
  final double ratio = scene.devicePixelRatio;
  final int width = (viewport.size.width * ratio).round();
  final int height = (viewport.size.height * ratio).round();
  final ui.Rect view = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  final ui.PictureRecorder highlights = ui.PictureRecorder();
  final pages = viewport.visiblePages();

  // Read before anything is awaited, so that scrolling meanwhile cannot mix two
  // positions in one picture.
  final ui.Color background = scene.options.effectiveBackground;
  final ui.ColorFilter? pageFilter = scene.options.pageFilter;
  final List<({ui.Rect area, PdfRenderRequest request})> parts =
      <({ui.Rect area, PdfRenderRequest request})>[];
  for (int page = pages.first; page <= pages.last; page++) {
    final ui.Rect rect = scene.alignedPageRect(page);
    final ui.Rect pixels = ui.Rect.fromLTRB(
      (rect.left * ratio).roundToDouble(),
      (rect.top * ratio).roundToDouble(),
      (rect.right * ratio).roundToDouble(),
      (rect.bottom * ratio).roundToDouble(),
    );
    final ui.Rect area = pixels.intersect(view);
    if (area.width < 1 || area.height < 1) continue;
    parts.add((
      area: area,
      request: PdfRenderRequest(
        pageIndex: page,
        scale: viewport.pageScale(page) * ratio,
        x: (area.left - pixels.left).round(),
        y: (area.top - pixels.top).round(),
        width: area.width.round(),
        height: area.height.round(),
        dark: scene.options.dark,
      ),
    ));
  }
  scene.paintHighlights(ui.Canvas(highlights)..scale(ratio));
  final ui.Picture highlightPicture = highlights.endRecording();

  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(recorder)..drawRect(view, ui.Paint()..color = background);
  ui.Picture? picture;
  ui.Image? result;
  final List<ui.Image> images = <ui.Image>[];
  try {
    for (final (:ui.Rect area, :PdfRenderRequest request) in parts) {
      final Uint8List? pixels = await document.render(request).pixels;
      if (pixels == null) return null;
      final ui.Image image = await decodePixels(pixels, request.width, request.height);
      images.add(image);
      canvas.drawImage(image, area.topLeft, ui.Paint()..colorFilter = pageFilter);
    }
    canvas.drawPicture(highlightPicture);
    picture = recorder.endRecording();
    result = await picture.toImage(width, height);
    return (await result.toByteData(format: ui.ImageByteFormat.png))?.buffer.asUint8List();
  } finally {
    for (final ui.Image image in images) {
      image.dispose();
    }
    highlightPicture.dispose();
    picture?.dispose();
    result?.dispose();
  }
}
