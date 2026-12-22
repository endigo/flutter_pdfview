import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import 'tile_cache.dart';
import 'viewport_model.dart';

/// Renders the pages near the viewport: first each whole page at a low
/// resolution, then sharp tiles of the part that is visible.
class PageRenderer extends ChangeNotifier {
  /// Creates a renderer that decodes with [decodePixels] and reports each page
  /// that fails to [onPageError] once.
  PageRenderer({required this.decodePixels, required this.onPageError});

  /// The usual edge of a tile, in device pixels. Every tile makes the engine go
  /// through the whole page, so small tiles would multiply that work.
  static const int tileSize = 1024;

  /// The longest edge of a whole-page preview, in device pixels.
  static const int previewSize = 768;

  /// Maximum number of tiles being rendered or uploaded at once.
  static const int maxConcurrent = 4;

  /// Turns pixels into an image.
  final Future<ui.Image> Function(Uint8List pixels, int width, int height) decodePixels;

  /// Called at most once per page.
  final void Function(int page, Object error) onPageError;

  /// The rendered images.
  final TileCache cache = TileCache(maxBytes: 64 << 20);

  PdfEngineDocument? _document;
  List<ui.Size> _pageSizes = const <ui.Size>[];
  final Map<TileKey, _Job> _active = <TileKey, _Job>{};
  _Job? _rendering;
  List<_Job> _queue = <_Job>[];
  final Set<TileKey> _failed = <TileKey>{};
  final Set<int> _reportedPages = <int>{};
  double _zoom = 1;
  double _devicePixelRatio = 1;
  bool _dark = false;
  bool _disposed = false;

  /// Renders from [document], whose pages have [pageSizes].
  void attach(PdfEngineDocument document, List<ui.Size> pageSizes) {
    _document = document;
    _pageSizes = pageSizes;
  }

  /// Device pixels per point of the sharp tiles of [page].
  double targetScale(ViewportModel viewport, int page) =>
      viewport.layout!.fitScale(page) * _zoom * _devicePixelRatio;

  /// Whether every render that [update] asked for has finished.
  bool get isIdle => _active.isEmpty && _queue.isEmpty;

  /// Requests what [viewport] shows and drops requests it no longer needs.
  ///
  /// While a zoom is changing ([settled] is false), only previews are rendered:
  /// tiles would be at the wrong scale before they arrived.
  void update({
    required ViewportModel viewport,
    required double devicePixelRatio,
    required bool dark,
    required bool settled,
  }) {
    if (_document == null || viewport.layout == null || _disposed) return;
    if (dark != _dark) {
      _dark = dark;
      cache.removeWhere((TileKey key) => key.dark != dark);
    }
    if (settled) {
      _zoom = viewport.zoom;
      _devicePixelRatio = devicePixelRatio;
    }
    final double viewBytes =
        viewport.size.width * viewport.size.height * devicePixelRatio * devicePixelRatio * 4;
    cache.maxBytes = (viewBytes * 5).round().clamp(64 << 20, 512 << 20);

    final ui.Rect view = ui.Offset.zero & viewport.size;
    final double margin = (viewport.horizontal ? view.width : view.height) / 2;
    final ui.Rect near = viewport.horizontal
        ? ui.Rect.fromLTRB(view.left - margin, view.top, view.right + margin, view.bottom)
        : ui.Rect.fromLTRB(view.left, view.top - margin, view.right, view.bottom + margin);
    // Finish visible tiles while the worker still holds that page's decoded scan.
    final Map<TileKey, _Job> wanted = <TileKey, _Job>{};
    final int current = viewport.currentPage;
    // No visible page stays blank while another one gets its sharp tiles.
    final ({int first, int last}) visible = viewport.visiblePages();
    for (int page = visible.first; page <= visible.last; page++) {
      if (page != current) _addPreview(wanted, viewport, page);
    }
    for (final (ui.Rect area, double extra) in <(ui.Rect, double)>[(view, 0), (near, margin)]) {
      if (!settled && extra > 0) break;
      final ({int first, int last}) pages = viewport.visiblePages(extra);
      void addPage(int page) {
        _addPreview(wanted, viewport, page);
        if (settled) _addTiles(wanted, viewport, page, area);
      }

      if (current >= pages.first && current <= pages.last) addPage(current);
      for (int page = pages.first; page <= pages.last; page++) {
        if (page != current) addPage(page);
      }
    }

    // Requests are in display priority order. Pinned images cannot be evicted.
    int remaining = cache.maxBytes;
    wanted.removeWhere((TileKey key, _Job job) {
      final int bytes = job.width * job.height * 4;
      if (bytes > remaining) return true;
      remaining -= bytes;
      return false;
    });
    cache.pinned = wanted.keys.toSet();
    _failed.retainAll(cache.pinned);
    for (final MapEntry<TileKey, _Job> entry in _active.entries.toList()) {
      if (!wanted.containsKey(entry.key)) _cancel(entry.value);
    }
    wanted.keys.forEach(cache.touch);
    cache.trim();
    _queue = <_Job>[
      for (final _Job job in wanted.values)
        if (!cache.contains(job.key) && !_active.containsKey(job.key) && !_failed.contains(job.key))
          job,
    ];
    _pump();
    if (settled) _dropStaleScales(viewport);
  }

  double _previewScale(int page, double target) =>
      math.min(target, previewSize / math.max(1, _pageSizes[page].longestSide));

  void _addPreview(Map<TileKey, _Job> wanted, ViewportModel viewport, int page) {
    final double scale = _previewScale(page, targetScale(viewport, page));
    final TileKey key = TileKey.preview(page: page, scale: scale, dark: _dark);
    final ui.Size size = _pageSizes[page] * scale;
    wanted.putIfAbsent(
      key,
      () => _Job(key, x: 0, y: 0, width: _pixels(size.width), height: _pixels(size.height)),
    );
  }

  void _addTiles(Map<TileKey, _Job> wanted, ViewportModel viewport, int page, ui.Rect area) {
    final double scale = targetScale(viewport, page);
    if (_previewScale(page, scale) == scale) return;
    final ui.Rect pageRect = viewport.pageRect(page);
    final ui.Rect shown = pageRect.intersect(area);
    if (shown.width <= 0 || shown.height <= 0) return;
    final int pageWidth = _pixels(_pageSizes[page].width * scale);
    final int pageHeight = _pixels(_pageSizes[page].height * scale);
    // Avoid interpreting a whole page again for a narrow strip at the right.
    final int tileWidth = pageWidth <= tileSize + tileSize ~/ 8 ? pageWidth : tileSize;
    final int tileHeight = math.min(tileSize, tileSize * tileSize ~/ tileWidth);
    int columnAt(double position) => (position * _devicePixelRatio / tileWidth).floor();
    int rowAt(double position) => (position * _devicePixelRatio / tileHeight).floor();
    final int lastColumn = math.min(
      columnAt(shown.right - pageRect.left),
      (pageWidth - 1) ~/ tileWidth,
    );
    final int lastRow = math.min(
      rowAt(shown.bottom - pageRect.top),
      (pageHeight - 1) ~/ tileHeight,
    );
    for (int row = rowAt(shown.top - pageRect.top); row <= lastRow; row++) {
      for (int column = columnAt(shown.left - pageRect.left); column <= lastColumn; column++) {
        final TileKey key = TileKey(
          page: page,
          scale: scale,
          dark: _dark,
          column: column,
          row: row,
        );
        wanted.putIfAbsent(
          key,
          () => _Job(
            key,
            x: column * tileWidth,
            y: row * tileHeight,
            width: math.min(tileWidth, pageWidth - column * tileWidth),
            height: math.min(tileHeight, pageHeight - row * tileHeight),
          ),
        );
      }
    }
  }

  static int _pixels(double value) => math.max(1, (value - 0.001).ceil());

  /// Once the sharp tiles are there, the ones of an earlier zoom only cost
  /// memory.
  void _dropStaleScales(ViewportModel viewport) {
    if (!isIdle) return;
    cache.removeWhere((TileKey key) {
      final double target = targetScale(viewport, key.page);
      return key.scale != (key.isPreview ? _previewScale(key.page, target) : target);
    });
  }

  void _pump() {
    // Each document has one render worker. Keep the next request here until
    // that worker is free so a jump can still replace it during a slow render.
    if (_rendering != null || _active.length >= maxConcurrent || _queue.isEmpty) return;
    final _Job job = _queue.removeAt(0);
    _active[job.key] = _rendering = job;
    unawaited(_run(job));
  }

  Future<Uint8List?> _render(_Job job) async {
    try {
      final PdfRenderTask task = job.task = _document!.render(
        PdfRenderRequest(
          pageIndex: job.key.page,
          scale: job.key.scale,
          x: job.x,
          y: job.y,
          width: job.width,
          height: job.height,
          dark: job.key.dark,
        ),
      );
      return await task.pixels;
    } finally {
      if (_rendering == job) {
        _rendering = null;
        _pump();
      }
    }
  }

  Future<void> _run(_Job job) async {
    try {
      final Uint8List? pixels = await _render(job);
      if (pixels != null && !job.cancelled) {
        final ui.Image image = await decodePixels(pixels, job.width, job.height);
        if (job.cancelled) {
          image.dispose();
        } else {
          final double scale = job.key.scale;
          cache.put(
            Tile(
              job.key,
              image,
              ui.Rect.fromLTWH(job.x / scale, job.y / scale, job.width / scale, job.height / scale),
            ),
          );
        }
      }
    } on Exception catch (error) {
      if (!job.cancelled) {
        _failed.add(job.key);
        if (_reportedPages.add(job.key.page)) onPageError(job.key.page, error);
      }
    }
    // A cancelled job already gave up its place.
    if (job.cancelled) return;
    _active.remove(job.key);
    _pump();
    notifyListeners();
  }

  void _cancel(_Job job) {
    job.cancelled = true;
    _active.remove(job.key);
    job.task?.cancel();
  }

  /// Drops every image and pending render, and forgets failures.
  void reset() {
    _queue = <_Job>[];
    _rendering = null;
    _active.values.toList().forEach(_cancel);
    _failed.clear();
    _reportedPages.clear();
    cache.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    reset();
    _document = null;
    super.dispose();
  }
}

class _Job {
  _Job(this.key, {required this.x, required this.y, required this.width, required this.height});

  final TileKey key;
  final int x;
  final int y;
  final int width;
  final int height;
  PdfRenderTask? task;
  bool cancelled = false;
}
