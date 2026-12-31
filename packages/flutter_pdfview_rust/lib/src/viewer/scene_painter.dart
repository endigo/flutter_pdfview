import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import 'document_search.dart';
import 'page_content.dart';
import 'page_renderer.dart';
import 'scroll_indicators.dart';
import 'text_selection.dart';
import 'tile_cache.dart';
import 'viewer_options.dart';
import 'viewport_model.dart';

/// Draws the visible pages with their highlights.
class ScenePainter extends CustomPainter {
  /// Creates a painter that repaints whenever [repaint] notifies.
  ScenePainter({
    required this.viewport,
    required this.renderer,
    required this.content,
    required this.selection,
    required this.search,
    required this.options,
    required this.devicePixelRatio,
    super.repaint,
  });

  /// Where the pages are.
  final ViewportModel viewport;

  /// Holds the images.
  final PageRenderer renderer;

  /// Holds the text boxes behind the selection.
  final PageContent content;

  /// What is selected.
  final TextSelectionModel selection;

  /// What was found.
  final DocumentSearch search;

  /// Colors and indicators.
  final ViewerOptions options;

  /// Device pixels per logical pixel.
  final double devicePixelRatio;

  static const Color _selectionColor = Color(0x553390FF);
  static const Color _matchColor = Color(0x55FFEB3B);
  static const Color _currentMatchColor = Color(0x99FF9800);
  static const Color _indicatorColor = Color(0x80808080);

  @override
  void paint(Canvas canvas, Size size) {
    final Rect view = Offset.zero & size;
    canvas.clipRect(view);
    canvas.drawRect(view, Paint()..color = options.effectiveBackground);
    if (viewport.layout == null) return;
    final ({int first, int last}) pages = viewport.visiblePages();
    for (int page = pages.first; page <= pages.last; page++) {
      _paintPage(canvas, page, view);
    }
    paintHighlights(canvas);
    if (options.showScrollIndicators) _paintIndicators(canvas);
  }

  /// The area of [page], moved onto whole device pixels so that a tile drawn at
  /// the current zoom is copied pixel by pixel instead of being resampled.
  Rect alignedPageRect(int page) {
    final Rect rect = viewport.pageRect(page);
    double align(double value) => (value * devicePixelRatio).roundToDouble() / devicePixelRatio;
    return Offset(align(rect.left), align(rect.top)) & rect.size;
  }

  void _paintPage(Canvas canvas, int page, Rect view) {
    final Rect rect = alignedPageRect(page);
    final double scale = viewport.pageScale(page);
    final double target = renderer.targetScale(viewport, page);
    final bool zoomingOut = target < scale * devicePixelRatio - 1e-6;
    canvas.save();
    canvas.clipRect(rect, doAntiAlias: false);
    // Previews first, then sharper and sharper tiles on top of them, with the
    // ones for the current zoom last. On the way out, those are not the sharpest.
    final List<Tile> tiles = renderer.cache.tilesOf(page).toList()
      ..sort((Tile a, Tile b) {
        final double? exact = zoomingOut ? null : target;
        return _order(a, exact).compareTo(_order(b, exact));
      });
    final Paint paint = Paint()
      ..isAntiAlias = false
      ..colorFilter = options.pageFilter
      ..filterQuality = FilterQuality.medium;
    Rect destination(Rect region) => Rect.fromLTRB(
      region.left * scale,
      region.top * scale,
      region.right * scale,
      region.bottom * scale,
    ).shift(rect.topLeft);

    // Engine pixels are opaque. A single sharp crop often covers the entire
    // view, even though the preview remains cached for the next pan.
    final Rect visible = rect.intersect(view);
    final bool covered =
        tiles.isNotEmpty && destination(tiles.last.region).intersect(visible) == visible;
    if (!covered) canvas.drawColor(options.paperColor, BlendMode.src);
    for (int i = covered ? tiles.length - 1 : 0; i < tiles.length; i++) {
      final Tile tile = tiles[i];
      canvas.drawImageRect(
        tile.image,
        Offset.zero & ui.Size(tile.image.width.toDouble(), tile.image.height.toDouble()),
        destination(tile.region),
        paint,
      );
    }
    canvas.restore();
  }

  static double _order(Tile tile, double? exact) {
    if (tile.key.scale == exact) return double.infinity;
    return tile.key.isPreview ? tile.key.scale - 1e9 : tile.key.scale;
  }

  /// Draws the app's marks, the search matches and the selection on the visible
  /// pages.
  void paintHighlights(Canvas canvas) {
    final ({int first, int last}) pages = viewport.visiblePages();
    final Paint paint = Paint();
    for (int page = pages.first; page <= pages.last; page++) {
      _paintAnnotations(canvas, page);
      for (final int index in search.matchesOn(page)) {
        paint.color = index == search.current ? _currentMatchColor : _matchColor;
        for (final Rect rect in search.matches[index].rects) {
          canvas.drawRect(viewport.toViewport(page, rect), paint);
        }
      }
      final PdfTextPage? text = content.textOf(page);
      if (text == null) continue;
      final ({int start, int end})? range = selection.rangeOn(page, text.text.length);
      if (range == null) continue;
      paint.color = _selectionColor;
      for (final Rect rect in text.rectsOf(range.start, range.end)) {
        canvas.drawRect(viewport.toViewport(page, rect), paint);
      }
    }
  }

  void _paintAnnotations(Canvas canvas, int page) {
    final Iterable<PdfAnnotation> annotations = options.annotations.where(
      (PdfAnnotation annotation) => annotation.pageIndex == page,
    );
    if (annotations.isEmpty) return;
    final Rect rect = viewport.pageRect(page);
    canvas
      ..save()
      ..clipRect(rect)
      ..translate(rect.left, rect.top)
      ..scale(viewport.pageScale(page));
    for (final PdfAnnotation annotation in annotations) {
      final Paint fill = Paint()..color = annotation.color;
      switch (annotation) {
        case PdfHighlight(:final List<Rect> rects):
          // One path, so that lines that overlap are not darker there.
          final Path path = Path();
          rects.forEach(path.addRect);
          canvas.drawPath(path, fill);
        case PdfMarker(:final Offset position, :final double radius):
          canvas
            ..drawCircle(position, radius * 0.9, fill)
            ..drawCircle(
              position,
              radius * 0.9,
              Paint()
                ..color = const Color(0xFFFFFFFF)
                ..style = PaintingStyle.stroke
                ..strokeWidth = radius * 0.2,
            );
      }
    }
    canvas.restore();
  }

  void _paintIndicators(Canvas canvas) {
    final ScrollIndicators indicators = ScrollIndicators(viewport);
    final Paint paint = Paint()..color = _indicatorColor;
    for (final Rect? thumb in <Rect?>[indicators.vertical, indicators.horizontal]) {
      if (thumb == null) continue;
      canvas.drawRRect(RRect.fromRectAndRadius(thumb, const Radius.circular(3)), paint);
    }
  }

  @override
  bool shouldRepaint(ScenePainter oldDelegate) => true;
}
