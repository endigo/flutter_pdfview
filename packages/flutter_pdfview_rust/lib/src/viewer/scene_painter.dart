import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../engine/engine.dart';
import 'document_search.dart';
import 'page_content.dart';
import 'page_renderer.dart';
import 'page_text.dart';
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
      _paintPage(canvas, page);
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

  void _paintPage(Canvas canvas, int page) {
    final Rect rect = alignedPageRect(page);
    final double scale = viewport.pageScale(page);
    final double target = renderer.targetScale(viewport, page);
    canvas.save();
    canvas.clipRect(rect, doAntiAlias: false);
    canvas.drawColor(
      options.dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      BlendMode.src,
    );
    // Previews first, then sharper and sharper tiles on top of them, with the
    // ones for the current zoom last.
    final List<Tile> tiles = renderer.cache.tilesOf(page).toList()
      ..sort((Tile a, Tile b) => _order(a, target).compareTo(_order(b, target)));
    final Paint paint = Paint()
      ..isAntiAlias = false
      ..filterQuality = FilterQuality.medium;
    for (final Tile tile in tiles) {
      final Rect region = tile.region;
      canvas.drawImageRect(
        tile.image,
        Offset.zero & ui.Size(tile.image.width.toDouble(), tile.image.height.toDouble()),
        Rect.fromLTRB(
          region.left * scale,
          region.top * scale,
          region.right * scale,
          region.bottom * scale,
        ).shift(rect.topLeft),
        paint,
      );
    }
    canvas.restore();
  }

  static double _order(Tile tile, double target) {
    if (tile.key.isPreview) return tile.key.scale - 1e9;
    return tile.key.scale == target ? double.infinity : tile.key.scale;
  }

  /// Draws the search matches and the selection on the visible pages.
  void paintHighlights(Canvas canvas) {
    final ({int first, int last}) pages = viewport.visiblePages();
    final Paint paint = Paint();
    for (int page = pages.first; page <= pages.last; page++) {
      for (final int index in search.matchesOn(page)) {
        paint.color = index == search.current ? _currentMatchColor : _matchColor;
        for (final Rect rect in search.matches[index].rects) {
          canvas.drawRect(viewport.toViewport(page, rect), paint);
        }
      }
      final PdfPageText? text = content.textOf(page);
      if (text == null) continue;
      final ({int start, int end})? range = selection.rangeOn(page, text.text.length);
      if (range == null) continue;
      paint.color = _selectionColor;
      for (final Rect rect in text.lineRects(range.start, range.end)) {
        canvas.drawRect(viewport.toViewport(page, rect), paint);
      }
    }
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
