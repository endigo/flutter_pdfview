import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver;

import '../engine/engine.dart';
import 'phone.dart';
import 'tile_cache.dart';
import 'viewport_model.dart';

/// Renders visible pages and prepares nearby tiles while scrolling.
class PageRenderer extends ChangeNotifier with WidgetsBindingObserver {
  /// Creates a renderer that decodes with [decodePixels] and reports each page
  /// that fails to [onPageError] once.
  PageRenderer({required this.decodePixels, required this.onPageError});

  /// The usual edge of a tile, in device pixels. Every tile makes the engine go
  /// through the whole page, so small tiles would multiply that work.
  static const int tileSize = 1024;

  static const int _maxPixels = maxConcurrent * tileSize * tileSize;
  static const int _maxEdge = 4096;
  static const int _wholePagePixels = 2 * tileSize * tileSize;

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
  static const int _workers = kIsWeb ? 1 : 2;
  final List<_Job?> _rendering = List<_Job?>.filled(_workers, null);
  int _pendingPixels = 0;
  List<_Job> _queue = <_Job>[];
  final Set<TileKey> _failed = <TileKey>{};

  /// Images that are shown only until there is a new one.
  final Set<TileKey> _stale = <TileKey>{};
  final Set<int> _reportedPages = <int>{};
  final Map<(int, double), _Grid> _grids = {};
  double? _lastOffset;
  bool _preparationEnabled = true;
  bool _prefetch = false;
  bool _jump = false;
  double _zoom = 1;
  double _devicePixelRatio = 1;
  bool _dark = false;
  bool _disposed = false;
  Timer? _idleTimer;
  _Job? _nextPage;
  // At most one preparation can be draining after a jump. It never reserves
  // the viewport's upload budget or admits another preparation until done.
  _Job? _preparing;
  static const _slowFit = Duration(milliseconds: 150);
  final Map<int, Tile> _thumbnails = {};

  bool get _observesMemory => _document is PdfRenderCache || _document is PdfGrowingDocument;

  /// Renders from [document], whose pages have [pageSizes].
  void attach(PdfEngineDocument document, List<ui.Size> pageSizes) {
    if (_disposed) return;
    _stopIdle();
    if (!identical(document, _document)) {
      if (_document != null) detach();
      _document = document;
      if (_observesMemory) WidgetsBinding.instance.addObserver(this);
    } else if (pageSizes.length < _pageSizes.length) {
      forget({for (int i = pageSizes.length; i < _pageSizes.length; i++) i});
    }
    _pageSizes = pageSizes;
  }

  /// Drops the images of [pages], which look different now.
  void forget(Set<int> pages) {
    if (pages.isEmpty) return;
    _stopIdle();
    for (final page in pages) {
      _thumbnails.remove(page)?.image.dispose();
    }
    _queue.removeWhere((job) => pages.contains(job.key.page));
    for (final _Job job in _active.values.toList()) {
      if (pages.contains(job.key.page)) _cancel(job);
    }
    _grids.removeWhere(((int, double) id, _) => pages.contains(id.$1));
    cache.removeWhere((TileKey key) => pages.contains(key.page));
  }

  /// Renders everything again. The images there are stay until then.
  void redraw() {
    _clearThumbnails();
    _stopIdle();
    _queue = <_Job>[];
    _active.values.toList().forEach(_cancel);
    _failed.clear();
    _reportedPages.clear();
    _stale.addAll(cache.keys);
  }

  /// Stops rendering until the next [attach].
  void detach() {
    if (_observesMemory) WidgetsBinding.instance.removeObserver(this);
    _document = null;
    reset();
  }

  /// A covered viewer keeps its current frame but needs no speculative draws.
  set preparationEnabled(bool enabled) {
    if (_preparationEnabled == enabled) return;
    _preparationEnabled = enabled;
    if (!enabled) didHaveMemoryPressure();
  }

  PdfEngineDocument? get _renderDocument {
    final document = _document;
    return document is PdfGrowingDocument ? document.whole ?? document : document;
  }

  @override
  void didHaveMemoryPressure() {
    _clearThumbnails();
    _stopIdle();
    for (final job in _active.values) {
      job.timer?.cancel();
      job.slow = false;
    }
    _queue.removeWhere((job) => !job.visible);
    if (_preparing case final job? when !job.cancelled) _cancel(job);
    cache.removeWhere((key) => !cache.pinned.contains(key));
    if (_renderDocument case final PdfRenderCache target) {
      // Closing a worker can race a memory warning.
      target.trimMemory().ignore();
    }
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
  ///
  /// During an animated zoom, [viewport] is where it leads. What [leaving] shows
  /// is then still on screen and kept.
  void update({
    required ViewportModel viewport,
    ViewportModel? leaving,
    required double devicePixelRatio,
    required bool dark,
    required bool settled,
    bool opening = false,
  }) {
    if (_document == null || viewport.layout == null || _disposed) return;
    _stopIdle();
    if (_renderDocument case final PdfViewActivity activity) activity.deferIdleWork();
    if (dark != _dark) {
      _clearThumbnails();
      _dark = dark;
      cache.removeWhere((TileKey key) => key.dark != dark);
    }
    final double offset = viewport.mainOffset;
    final double extent = viewport.horizontal ? viewport.size.width : viewport.size.height;
    if (!_preparationEnabled || !settled || viewport.zoom != _zoom) {
      _prefetch = _jump = false;
    } else if (_lastOffset != null && offset != _lastOffset) {
      // After a jump either worker's next scan can evict the current page.
      // Resume prefetch when the viewport starts scrolling again.
      _jump = (offset - _lastOffset!).abs() >= extent;
      _prefetch = !_jump;
    }
    _lastOffset = offset;
    if (settled) {
      _zoom = viewport.zoom;
      _devicePixelRatio = devicePixelRatio;
    }
    final double viewBytes =
        viewport.size.width * viewport.size.height * devicePixelRatio * devicePixelRatio * 4;
    cache.maxBytes = isPhone
        ? (viewBytes * 3).round().clamp(32 << 20, 512 << 20)
        : (viewBytes * 5).round().clamp(64 << 20, 512 << 20);

    final ui.Rect view = ui.Offset.zero & viewport.size;
    final double margin = extent / 2;
    final ui.Rect near = viewport.horizontal
        ? ui.Rect.fromLTRB(view.left - margin, view.top, view.right + margin, view.bottom)
        : ui.Rect.fromLTRB(view.left, view.top - margin, view.right, view.bottom + margin);
    final Map<TileKey, _Job> wanted = <TileKey, _Job>{};
    final int current = viewport.currentPage;
    for (final (ui.Rect area, double extra) in <(ui.Rect, double)>[(view, 0), (near, margin)]) {
      if (extra > 0 && !_prefetch) break;
      final (:int first, :int last) = viewport.visiblePages(extra);
      void addPage(int page) {
        final ui.Rect rect = viewport.pageRect(page);
        final ui.Rect shown = rect.intersect(area);
        if (shown.isEmpty) return;
        final double scale = targetScale(viewport, page);
        final ui.Size size = _pageSizes[page] * scale;
        final int width = _pixels(size.width);
        final int height = _pixels(size.height);
        final bool whole =
            width <= _maxEdge && height <= _maxEdge && width * height <= _wholePagePixels;
        if (!settled || !whole) {
          _addPreview(wanted, page, scale, reuseOnly: settled);
        }
        if (!settled) return;
        if (whole) {
          final _Job fitted = _pageImage(page, scale);
          wanted.putIfAbsent(fitted.key, () => fitted).fitted = true;
          if (_failed.contains(fitted.key) && fitted.pixels > 1) {
            final _Job fallback = _fallback(fitted);
            wanted.putIfAbsent(fallback.key, () => fallback);
          }
        } else {
          _addTiles(wanted, page, scale, shown.shift(-rect.topLeft), width, height);
        }
      }

      if (current >= first && current <= last) addPage(current);
      for (int page = first; page <= last; page++) {
        if (page != current) addPage(page);
      }
      if (extra == 0) {
        for (final _Job job in wanted.values) {
          job.visible = true;
        }
      }
    }

    if (_jump && !kIsWeb && settled) {
      _fillGap(wanted, viewport, current);
    }

    // Requests are in display priority order. Pinned images cannot be evicted.
    int remaining = cache.maxBytes;
    wanted.removeWhere((TileKey key, _Job job) {
      if (_failed.contains(key)) return false;
      final int bytes = job.pixels * 4;
      if (bytes > remaining) return true;
      remaining -= bytes;
      return false;
    });
    cache.pinned = {
      for (final job in wanted.values)
        if (job.visible) job.key,
    };
    _failed.retainAll(cache.pinned);
    bool missing(TileKey key) => !cache.contains(key) || _stale.contains(key);
    final needsWorker = cache.pinned.any(
      (key) => missing(key) && !_active.containsKey(key) && !_failed.contains(key),
    );
    for (final job in _active.values.toList()) {
      final next = wanted[job.key];
      if (next == null || (!next.visible && needsWorker) || !_available(job.key.page)) {
        _cancel(job);
        continue;
      }
      if (job == _preparing && next.visible) {
        _preparing = null;
        _pendingPixels += job.pixels;
        job.task?.promote();
      }
      job.visible = next.visible;
      job.fitted = next.fitted;
      _watchFit(job);
    }
    if (leaving?.visiblePages() case (:final int first, :final int last)) {
      for (int page = first; page <= last; page++) {
        cache.pinned.addAll(cache.tilesOf(page).map((Tile tile) => tile.key));
      }
    }
    wanted.keys.forEach(cache.touch);
    // Fitted pages need less history than a pan. Keep the entire prefetch area
    // even when tiles straddling its edges exceed two screens.
    final wantedBytes = cache.maxBytes - remaining;
    cache.trim(
      targetBytes: settled && _zoom == 1
          ? (viewBytes * 2).round().clamp(wantedBytes, cache.maxBytes)
          : null,
    );
    _stale.removeWhere((TileKey key) => !cache.contains(key));
    _grids.removeWhere((id, _) {
      final (page, scale) = id;
      bool matches(TileKey key) => key.page == page && !key.isPreview && key.scale == scale;
      return !wanted.keys.any(matches) && !cache.tilesOf(page).any((tile) => matches(tile.key));
    });
    _queue = <_Job>[
      for (final _Job job in wanted.values)
        if (missing(job.key) &&
            !_active.containsKey(job.key) &&
            !_failed.contains(job.key) &&
            _available(job.key.page))
          job,
    ];
    for (final _Job job in _queue) {
      job.opening = opening;
    }
    // Request the current page last so its scan can stay decoded for zoom.
    // Native workers still draw adjacent pages concurrently.
    if (settled &&
        !_prefetch &&
        !opening &&
        _queue.length == 2 &&
        _queue.first.key.page == current &&
        _queue.last.key.page != current &&
        _queue.every((job) => job.key.isPreview)) {
      _queue = _queue.reversed.toList();
    }
    if (_preparationEnabled && settled && _zoom == 1 && !_prefetch) {
      final int next = viewport.visiblePages().last + 1;
      if (next < _pageSizes.length && _available(next)) {
        final job = _pageImage(next, targetScale(viewport, next));
        if (job.width <= _maxEdge &&
            job.height <= _maxEdge &&
            job.pixels <= _wholePagePixels &&
            !wanted.containsKey(job.key) &&
            !_failed.contains(job.key)) {
          _nextPage = job..fitted = true;
        }
      }
    }
    _pump();
    if (settled) _dropStaleScales(viewport);
    _whenIdle();
  }

  bool _available(int page) {
    final document = _document;
    return document != null && (document is! PdfGrowingDocument || document.isAvailable(page));
  }

  void _stopIdle() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _nextPage = null;
  }

  // Wait for both rendering and uploading. One page per pause is enough.
  void _whenIdle() {
    final _Job? job = _nextPage;
    if (job == null || !isIdle || _pendingPixels != 0 || _preparing != null) return;
    _nextPage = null;
    _idleTimer = Timer(const Duration(milliseconds: 200), () {
      _idleTimer = null;
      if (!isIdle ||
          _pendingPixels != 0 ||
          !_available(job.key.page) ||
          cache.contains(job.key) ||
          job.pixels * 4 > cache.maxBytes - cache.bytes) {
        return;
      }
      _queue.add(job);
      _pump();
    });
  }

  // A short jump can leave one missing page between two cached stretches.
  // Complete that stretch only if it fits without displacing another tile.
  void _fillGap(Map<TileKey, _Job> wanted, ViewportModel viewport, int current) {
    if (wanted.isEmpty || wanted.values.any((job) => !job.fitted || !cache.contains(job.key))) {
      return;
    }
    final (:first, :last) = viewport.visiblePages();
    for (final (page, beyond) in [(first - 1, first - 2), (last + 1, last + 2)]) {
      if (beyond < 0 || beyond >= _pageSizes.length || page % _workers == current % _workers) {
        continue;
      }
      if (!cache.contains(_pageImage(beyond, targetScale(viewport, beyond)).key)) continue;
      final job = _pageImage(page, targetScale(viewport, page));
      if (job.width <= _maxEdge &&
          job.height <= _maxEdge &&
          job.pixels <= _wholePagePixels &&
          job.pixels * 4 <= cache.maxBytes - cache.bytes &&
          !cache.contains(job.key)) {
        wanted[job.key] = job..fitted = true;
        return;
      }
    }
  }

  double _previewScale(int page, double target) =>
      math.min(target, previewSize / math.max(1, _pageSizes[page].longestSide));

  void _addPreview(Map<TileKey, _Job> wanted, int page, double target, {required bool reuseOnly}) {
    // A fitted page already in memory can stand in for a low resolution preview.
    final Tile? cached = cache.tilesOf(page).where((tile) => tile.key.isPreview).firstOrNull;
    final TileKey? pending = _active.keys
        .where((key) => key.page == page && key.dark == _dark && key.isPreview)
        .firstOrNull;
    if (reuseOnly && cached == null && pending == null) return;
    final preview = _pageImage(
      page,
      cached?.key.scale ?? pending?.scale ?? _previewScale(page, target),
    );
    wanted.putIfAbsent(preview.key, () => preview);
  }

  _Job _fallback(_Job job) =>
      _pageImage(job.key.page, _previewScale(job.key.page, job.key.scale / 2));

  _Job _pageImage(int page, double scale) {
    final TileKey key = TileKey.preview(page: page, scale: scale, dark: _dark);
    final ui.Size size = _pageSizes[page] * scale;
    return _Job(key, x: 0, y: 0, width: _pixels(size.width), height: _pixels(size.height));
  }

  void _addTiles(
    Map<TileKey, _Job> wanted,
    int page,
    double scale,
    ui.Rect shown,
    int pageWidth,
    int pageHeight,
  ) {
    final ui.Rect pixels = ui.Rect.fromLTRB(
      shown.left * _devicePixelRatio,
      shown.top * _devicePixelRatio,
      shown.right * _devicePixelRatio,
      shown.bottom * _devicePixelRatio,
    );
    // Keep the same grid as the user pans, even if a tile is still in flight.
    final id = (page, scale);
    final _Grid grid = _grids[id] ??= _Grid.cover(pixels, pageWidth, pageHeight);
    final rows = grid.rows.intersect(pixels.top, pixels.bottom, pageHeight, split: isPhone);
    final columns = grid.columns.intersect(pixels.left, pixels.right, pageWidth);
    for (final (int y, int height) in rows) {
      for (final (int x, int width) in columns) {
        final TileKey key = TileKey(page: page, scale: scale, dark: _dark, column: x, row: y);
        wanted.putIfAbsent(key, () => _Job(key, x: x, y: y, width: width, height: height));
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
      if (cache.pinned.contains(key)) return false;
      return key.scale != target &&
          !(key.isPreview && key.scale == _previewScale(key.page, target));
    });
  }

  void _pump() {
    // Keep work here until its native worker is free so jumps can replace it.
    while (_active.length < maxConcurrent && _queue.isNotEmpty) {
      final int index = _queue.indexWhere((job) => _rendering[job.worker] == null);
      if (index < 0) return;
      final _Job job = _queue[index];
      if (!job.visible && (index != 0 || _pendingPixels != 0 || _preparing != null)) return;
      if (_pendingPixels + job.pixels > _maxPixels) return;
      _queue.removeAt(index);
      if (!_available(job.key.page)) continue;
      if (job.visible) {
        _pendingPixels += job.pixels;
      } else {
        _preparing = job;
      }
      _active[job.key] = _rendering[job.worker] = job;
      unawaited(_run(job));
    }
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
          background: !job.visible,
        ),
      );
      return await (task is PdfUploadTask ? task.takePixels() : task.pixels);
    } finally {
      if (_rendering[job.worker] == job) {
        _rendering[job.worker] = null;
        _pump();
      }
    }
  }

  void _clearThumbnails() {
    for (final tile in _thumbnails.values) {
      tile.image.dispose();
    }
    _thumbnails.clear();
  }

  // Never ask the engine to render twice for a fit. Retain a small copy
  // only after a slow draw and show it only during another slow draw.
  void _remember(_Job job, ui.Image image) {
    final int page = job.key.page;
    if (_thumbnails.containsKey(page) || image.width != job.width || image.height != job.height) {
      return;
    }
    final factor = 192 / math.max(job.width, job.height);
    if (factor >= 1) return;
    final recorder = ui.PictureRecorder();
    ui.Picture? picture;
    ui.Image? small;
    try {
      final region = ui.Offset.zero & _pageSizes[page];
      final key = TileKey.preview(page: page, scale: job.key.scale * factor, dark: job.key.dark);
      ui.Canvas(recorder)
        ..scale(factor)
        ..drawImage(image, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.low);
      picture = recorder.endRecording();
      small = picture.toImageSync(_pixels(job.width * factor), _pixels(job.height * factor));
      if (_thumbnails.length >= 3) _thumbnails.remove(_thumbnails.keys.first)!.image.dispose();
      _thumbnails[page] = Tile(key, small, region);
      small = null;
    } on Object {
      // Thumbnail creation is optional, even on backends that throw UnsupportedError.
      return;
    } finally {
      small?.dispose();
      picture?.dispose();
      if (recorder.isRecording) recorder.endRecording().dispose();
    }
  }

  void _watchFit(_Job job) {
    if (!_preparationEnabled || !job.fitted || !job.visible) {
      job.timer?.cancel();
      job.timer = null;
      return;
    }
    if (job.timer != null) return;
    job.timer = Timer(_slowFit, () {
      if (!job.visible || !job.fitted) return;
      job.slow = true;
      final tile = _thumbnails[job.key.page];
      if (tile == null ||
          cache.tilesOf(job.key.page).isNotEmpty ||
          tile.key.scale >= job.key.scale ||
          tile.bytes > cache.maxBytes - cache.bytes) {
        return;
      }
      final preview = Tile(tile.key, tile.image.clone(), tile.region);
      job.temporary = preview;
      cache.put(preview);
      notifyListeners();
    });
  }

  Future<void> _run(_Job job) async {
    _watchFit(job);
    ui.Image? pending;
    try {
      final Uint8List? pixels = await _render(job);
      if (pixels == null || job.cancelled) return;
      final image = pending = await decodePixels(pixels, job.width, job.height);
      if (job.cancelled) return;
      final double scale = job.key.scale;
      final region = ui.Rect.fromLTWH(
        job.x / scale,
        job.y / scale,
        job.width / scale,
        job.height / scale,
      );
      _stale.remove(job.key);
      cache.put(Tile(job.key, image, region));
      pending = null;
      if (job.slow && cache.contains(job.key)) _remember(job, image);
    } on Exception catch (error) {
      // Retry an off-screen failure when the page is actually requested.
      if (!job.cancelled && job != _preparing) {
        _failed.add(job.key);
        cache.removeWhere((TileKey key) => key.page == job.key.page && _stale.contains(key));
        if (job.fitted && job.pixels > 1) {
          final fallback = _fallback(job)..visible = job.visible;
          if (cache.pinned.add(fallback.key) && !cache.contains(fallback.key)) {
            if (job.visible) {
              _queue.insert(0, fallback);
            } else {
              _queue.add(fallback);
            }
          }
        }
        if (_reportedPages.add(job.key.page)) onPageError(job.key.page, error);
      }
    } finally {
      if (job.task case final PdfUploadTask task) task.releasePixels();
      job.timer?.cancel();
      pending?.dispose();
      if (job.temporary case final Tile tile) cache.removeIfUnpinned(tile);
      // Cancelling an upload cannot release its pixels until the decoder returns.
      final prepared = job == _preparing;
      if (prepared) {
        _preparing = null;
      } else {
        _pendingPixels -= job.pixels;
      }
      if (!job.cancelled) _active.remove(job.key);
      _pump();
      _whenIdle();
      if (!job.cancelled && !prepared) notifyListeners();
    }
  }

  void _cancel(_Job job) {
    job.cancelled = true;
    job.timer?.cancel();
    _active.remove(job.key);
    // The other native worker can take over. An app often restores its page as soon as
    // the document is open, which must not wait for the first page.
    if ((job == _preparing || job.opening) && _rendering[job.worker] == job) {
      _rendering[job.worker] = null;
    }
    job.task?.cancel();
  }

  /// Drops every image and pending render, and forgets failures.
  void reset() {
    _clearThumbnails();
    _stopIdle();
    _queue = <_Job>[];
    _rendering.fillRange(0, _workers, null);
    _active.values.toList().forEach(_cancel);
    _grids.clear();
    _lastOffset = null;
    _prefetch = _jump = false;
    _failed.clear();
    _stale.clear();
    _reportedPages.clear();
    cache.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    detach();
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
  int get worker {
    final int band = isPhone ? y ~/ PageRenderer.tileSize : 0;
    return (key.page + band) % PageRenderer._workers;
  }

  int get pixels => width * height;
  PdfRenderTask? task;
  Timer? timer;
  Tile? temporary;
  bool slow = false;
  bool fitted = false;
  bool visible = false;
  bool cancelled = false;

  /// Whether it was requested when the document opened.
  bool opening = false;
}

class _Grid {
  const _Grid(this.columns, this.rows);

  factory _Grid.cover(ui.Rect pixels, int width, int height) {
    // Align image sampling with the original 1024 px tiles.
    final columns = _Axis.cover(pixels.left, pixels.right, width, 256);
    final rows = _Axis.cover(pixels.top, pixels.bottom, height, 16);
    if (columns.step <= PageRenderer._maxEdge &&
        rows.step <= PageRenderer._maxEdge &&
        columns.step * rows.step <= PageRenderer._maxPixels) {
      return _Grid(columns, rows);
    }
    const axis = _Axis(0, PageRenderer.tileSize);
    return const _Grid(axis, axis);
  }

  final _Axis columns;
  final _Axis rows;
}

class _Axis {
  const _Axis(this.origin, this.step);

  factory _Axis.cover(double start, double end, int length, int alignment) {
    final int origin = start ~/ alignment * alignment;
    final int extent = ((end - origin) / alignment).ceil() * alignment;
    return _Axis(origin, math.min(length, math.max(PageRenderer.tileSize, extent)));
  }

  final int origin;
  final int step;

  Iterable<(int, int)> intersect(double start, double end, int length, {bool split = false}) sync* {
    // Outside the initial view, a pan needs only a strip along its edge.
    const int strip = PageRenderer.tileSize;
    final int first = origin + ((start - origin) / strip).floor() * strip;
    for (int at = first; at < origin && at < end; at += strip) {
      final int left = math.max(0, at);
      yield (left, at + strip - left);
    }
    final int limit = math.min(origin + step, length);
    // Two tall bands can render and upload independently. Keep their boundary
    // fixed when panning so the same key always describes the same pixels.
    if (split && limit - origin >= 2 * strip) {
      final int middle = origin + strip;
      if (start < middle && end > origin) yield (origin, strip);
      if (start < limit && end > middle) yield (middle, limit - middle);
    } else if (start < limit && end > origin) {
      yield (origin, limit - origin);
    }
    final int after = limit + math.max(0, (start - limit) ~/ strip) * strip;
    for (int at = after; at < end && at < length; at += strip) {
      yield (at, math.min(strip, length - at));
    }
  }
}
