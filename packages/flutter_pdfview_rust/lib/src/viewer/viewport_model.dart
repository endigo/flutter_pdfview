import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'page_layout.dart';

/// A point on a page, in points from the page's top left corner.
typedef PagePoint = ({int page, Offset point});

/// A scroll offset and the zoom it belongs to.
typedef ViewportPlace = ({Offset offset, double zoom});

/// The scroll offset and zoom of a viewer, and the conversions they define.
class ViewportModel extends ChangeNotifier {
  PageLayout? _layout;
  Offset _offset = Offset.zero;
  double _zoom = 1;
  double _minZoom = 1;
  double _maxZoom = 4;
  bool _alignTop = false;

  /// Set by a jump to a page that "most visible" would not report: one that
  /// cannot reach the top of the viewport, or the second of a pair.
  int? _pinnedPage;

  /// The current arrangement, or null before a document and a size are known.
  PageLayout? get layout => _layout;

  /// The distance scrolled, in logical pixels.
  Offset get offset => _offset;

  /// The zoom relative to the fitted page.
  double get zoom => _zoom;

  /// The smallest allowed zoom.
  double get minZoom => _minZoom;

  /// The largest allowed zoom.
  double get maxZoom => _maxZoom;

  /// The size of the visible area.
  Size get size => _layout?.viewport ?? Size.zero;

  /// The size of the zoomed document.
  Size get contentSize => (_layout?.contentSize ?? Size.zero) * _zoom;

  /// The largest scroll offset.
  Offset get maxOffset => _maxOffsetAt(_zoom);

  Offset _maxOffsetAt(double zoom) {
    final Size content = (_layout?.contentSize ?? Size.zero) * zoom;
    return Offset(_overflow(content.width - size.width), _overflow(content.height - size.height));
  }

  // Rounding must not leave a fitted page scrollable by a fraction of a pixel.
  static double _overflow(double value) => value < 0.01 ? 0 : value;

  Offset _insetAt(double zoom) {
    final Size content = (_layout?.contentSize ?? Size.zero) * zoom;
    return Offset(
      math.max(0, (size.width - content.width) / 2),
      _alignTop ? 0 : math.max(0, (size.height - content.height) / 2),
    );
  }

  /// Forgets the arrangement, as before a document is open.
  void clearLayout() {
    _layout = null;
    _pinnedPage = null;
    _offset = Offset.zero;
    notifyListeners();
  }

  /// Replaces the arrangement, keeping the zoom and the place in the document.
  ///
  /// Does not notify: it runs while the widget tree is being laid out.
  void setLayout(PageLayout layout, {required bool alignTop}) {
    final PageLayout? old = _layout;
    _alignTop = alignTop;
    if (old == null || old.pageCount != layout.pageCount || layout.pageCount == 0) {
      _layout = layout;
      _offset = _clamp(_offset, _zoom);
      return;
    }
    final bool rearranged =
        old.pagesPerRow != layout.pagesPerRow || old.readingDirection != layout.readingDirection;
    final int page = layout.paged || rearranged || _pinnedPage != null
        ? currentPage
        : old.pageAt(mainOffset / _zoom);
    // The reader stays on their page, also when it becomes the second of a pair.
    if (rearranged) _pinnedPage = page;
    final Rect before = pageRect(page);
    final bool wasShown = before.overlaps(Offset.zero & old.viewport);
    // Reading down a document, the top of the view stays where it is on the
    // page. Otherwise its center does.
    final Offset anchor = Offset(0.5, old.horizontal ? 0.5 : 0);
    final Offset from = anchor.scale(old.viewport.width, old.viewport.height) - before.topLeft;
    final Offset place = from.scale(1 / before.width, 1 / before.height);
    _layout = layout;
    _offset = _offsetAt(page, place, anchor, inside: rearranged);
    if (rearranged && layout.horizontal) {
      final (:double min, :double max) = layout.restRange(page, _zoom);
      _offset = _clamp(withMain(mainOffset.clamp(min, max)), _zoom);
    }
    if (wasShown && !pageRect(page).overlaps(Offset.zero & size)) {
      _offset = _offsetAt(page, place, anchor, inside: true);
    }
  }

  /// The scroll offset that brings `place` on [page], as a fraction of its size,
  /// to `anchor`, a fraction of the viewport. With [inside], as close to that as
  /// leaves a good part of the page in view.
  Offset _offsetAt(int page, Offset place, Offset anchor, {required bool inside}) {
    final PageLayout layout = _layout!;
    final Rect rect =
        (layout.pageRect(page).topLeft * _zoom) & (layout.pageRect(page).size * _zoom);
    double x = place.dx;
    double y = place.dy;
    if (inside) {
      x = x.clamp(0, 1);
      // From the top of the view, half a page or half a view must remain.
      y = y.clamp(0, anchor.dy > 0 ? 1 : 1 - math.min(1, size.height / rect.height) / 2);
    }
    Offset offset =
        rect.topLeft +
        Offset(x * rect.width, y * rect.height) -
        anchor.scale(size.width, size.height) +
        _insetAt(_zoom);
    if (layout.paged) {
      final (:double min, :double max) = layout.restRange(page, _zoom);
      offset = _fromAxes(_mainOf(offset).clamp(min, max), _crossOfOffset(offset));
    }
    return _clamp(offset, _zoom);
  }

  double _mainOf(Offset value) => horizontal ? value.dx : value.dy;

  double _crossOfOffset(Offset value) => horizontal ? value.dy : value.dx;

  Offset _fromAxes(double main, double cross) =>
      horizontal ? Offset(main, cross) : Offset(cross, main);

  Offset _clamp(Offset offset, double zoom) {
    final Offset max = _maxOffsetAt(zoom);
    return Offset(offset.dx.clamp(0, max.dx), offset.dy.clamp(0, max.dy));
  }

  /// Whether pages follow each other horizontally.
  bool get horizontal => _layout?.horizontal ?? false;

  /// The main-axis component of the scroll offset.
  double get mainOffset => _mainOf(_offset);

  /// The scroll offset nearest to [target] that is inside the document.
  Offset clampOffset(Offset target) => _clamp(target, _zoom);

  /// The current scroll offset with its main-axis component replaced.
  Offset withMain(double target) => _fromAxes(target, _crossOfOffset(_offset));

  /// Scrolls to [target]. [page] names the page a jump was aimed at; pass false
  /// for [arrived] while it is still on its way there, and false for [notify]
  /// while the widget tree is being laid out.
  void scrollTo(Offset target, {int? page, bool arrived = true, bool notify = true}) {
    final Offset from = _offset;
    final int? pinned = _pinnedPage;
    _offset = _clamp(target, _zoom);
    _pinnedPage = arrived && page != null ? page : _ifShown(page) ?? _ifShown(pinned);
    if (notify && (_offset != from || _pinnedPage != pinned)) notifyListeners();
  }

  /// [page] while its pair is the one the reader is on, null otherwise.
  int? _ifShown(int? page) {
    final PageLayout? layout = _layout;
    if (page == null || layout == null || layout.pagesPerRow == 1) return null;
    return layout.rowOf(page).first == _mostVisiblePage ? page : null;
  }

  /// Sets the allowed zoom range and brings the current zoom into it.
  void setZoomLimits(double min, double max) {
    _minZoom = min;
    _maxZoom = max;
    zoomTo(_zoom, size.center(Offset.zero));
  }

  /// Where the viewer is.
  ViewportPlace get place => (offset: _offset, zoom: _zoom);

  /// A copy that is where [zoomTo] leads.
  ViewportModel zoomed(double target, Offset focal) => ViewportModel()
    .._layout = _layout
    .._offset = _offset
    .._zoom = _zoom
    .._minZoom = _minZoom
    .._maxZoom = _maxZoom
    .._alignTop = _alignTop
    .._pinnedPage = _pinnedPage
    ..zoomTo(target, focal);

  /// Zooms to [target], keeping the point that was at [focal] in [from] there.
  ///
  /// The steps of an animation all pass the place it began at. Limits on the way
  /// then do not change where it ends.
  void zoomTo(double target, Offset focal, {ViewportPlace? from}) {
    final double zoom = target.clamp(_minZoom, _maxZoom);
    if (zoom == _zoom) return;
    final PageLayout? layout = _layout;
    if (layout == null) {
      // Applied to the document once it opens.
      _zoom = zoom;
      notifyListeners();
      return;
    }
    final int page = currentPage;
    final ViewportPlace start = from ?? place;
    final Offset content = (focal + start.offset - _insetAt(start.zoom)) / start.zoom;
    Offset offset = content * zoom - focal + _insetAt(zoom);
    if (layout.paged) {
      // Zooming out must not slide a neighboring page into view.
      final (:double min, :double max) = layout.restRange(page, zoom);
      offset = _fromAxes(_mainOf(offset).clamp(min, max), _crossOfOffset(offset));
    }
    _zoom = zoom;
    _offset = _clamp(offset, zoom);
    notifyListeners();
  }

  /// Shows the start of [page] at [zoom].
  ///
  /// Pass false for [notify] while the widget tree is being laid out.
  void reset({required int page, double zoom = 1, bool notify = true}) {
    _zoom = zoom.clamp(_minZoom, _maxZoom);
    _offset = Offset.zero;
    if ((_layout?.pageCount ?? 0) > 0) {
      _offset = pageOffset(page);
      _pinnedPage = page;
    }
    if (notify) notifyListeners();
  }

  /// The page the reader is on.
  int get currentPage {
    final PageLayout? layout = _layout;
    if (layout == null || layout.pageCount == 0) return 0;
    final int? pinned = _pinnedPage;
    if (pinned != null && pinned < layout.pageCount) return pinned;
    return _mostVisiblePage;
  }

  int get _mostVisiblePage {
    final (double from, double to) = _visibleMain(0);
    return _layout!.mostVisiblePage(from, to);
  }

  /// The way the document runs on the main axis: 1, or -1 from right to left.
  int get readingDirection => _layout?.readingDirection ?? 1;

  (double, double) _visibleMain(double margin) {
    final double start = mainOffset - _mainOf(_insetAt(_zoom));
    final double length = horizontal ? size.width : size.height;
    return ((start - margin) / _zoom, (start + length + margin) / _zoom);
  }

  /// The pages within [margin] logical pixels of the visible area.
  ({int first, int last}) visiblePages([double margin = 0]) {
    final (double from, double to) = _visibleMain(margin);
    return _layout!.pagesBetween(from, to);
  }

  /// The area of [page] in the viewport's coordinates.
  Rect pageRect(int page) {
    final Rect rect = _layout!.pageRect(page);
    final Offset origin = rect.topLeft * _zoom - _offset + _insetAt(_zoom);
    return origin & (rect.size * _zoom);
  }

  /// Logical pixels per point of [page] at the current zoom.
  double pageScale(int page) => _layout!.fitScale(page) * _zoom;

  /// [rect], in points on [page], in the viewport's coordinates.
  Rect toViewport(int page, Rect rect) {
    final double scale = pageScale(page);
    return Rect.fromLTRB(
      rect.left * scale,
      rect.top * scale,
      rect.right * scale,
      rect.bottom * scale,
    ).shift(pageRect(page).topLeft);
  }

  /// Where [at] is in the viewport's coordinates, in view or not.
  Offset pointInViewport(PagePoint at) => pageRect(at.page).topLeft + at.point * pageScale(at.page);

  /// The page under [position], or null between pages.
  PagePoint? hitTest(Offset position) {
    final PagePoint? nearest = nearestPage(position);
    return nearest != null && pageRect(nearest.page).contains(position) ? nearest : null;
  }

  /// The page nearest to [position], with the point on it clamped to the page.
  PagePoint? nearestPage(Offset position) {
    final PageLayout? layout = _layout;
    if (layout == null || layout.pageCount == 0) return null;
    final double main = (_mainOf(position) + mainOffset - _mainOf(_insetAt(_zoom))) / _zoom;
    int page = layout.pageAt(main);
    final double end = layout.rowStart(page) + layout.rowLength(page);
    final int next = layout.neighbor(page, 1);
    if (main > end && layout.rowStart(next) - main < main - end) page = next;
    final (:int first, :int last) = layout.rowOf(page);
    // Pages without a gap share an edge, which belongs to the later one.
    page =
        pageRect(last).contains(position) ||
            _distance(pageRect(last), position) < _distance(pageRect(first), position)
        ? last
        : first;
    final Rect rect = pageRect(page);
    final Offset inside = Offset(
      position.dx.clamp(rect.left, rect.right) - rect.left,
      position.dy.clamp(rect.top, rect.bottom) - rect.top,
    );
    return (page: page, point: inside / pageScale(page));
  }

  static double _distance(Rect rect, Offset position) {
    final double dx = math.max(rect.left - position.dx, position.dx - rect.right);
    final double dy = math.max(rect.top - position.dy, position.dy - rect.bottom);
    return Offset(math.max(0, dx), math.max(0, dy)).distance;
  }

  /// The scroll offset that shows the start of [page].
  Offset pageOffset(int page) {
    final PageLayout layout = _layout!;
    final ({double min, double max}) range = layout.restRange(page, _zoom);
    final double main = layout.readingDirection < 0
        ? (layout.paged
              ? range.max
              : (layout.rowStart(page) + layout.rowLength(page)) * _zoom - size.width)
        : (layout.paged ? range.min : layout.rowStart(page) * _zoom);
    final Offset start = _besideNeighbor(page, withMain(main));
    // A page that is shorter than its neighbors starts further down.
    final double top = layout.pageRect(page).top * _zoom + _insetAt(_zoom).dy;
    final double bottom = top + layout.pageRect(page).height * _zoom;
    final double above = top - start.dy;
    final double below = bottom - start.dy - size.height;
    // Whole in view, or filling it.
    final bool shown = above >= -0.01 ? below <= 0.01 : below >= -0.01;
    return _clamp(shown ? start : Offset(start.dx, top), _zoom);
  }

  /// [offset], moved sideways if [page] is the part of a zoomed pair that it
  /// leaves out.
  Offset _besideNeighbor(int page, Offset offset) {
    final PageLayout layout = _layout!;
    if (layout.pagesPerRow == 1) return offset;
    final Rect rect = layout.pageRect(page);
    final double inset = _insetAt(_zoom).dx;
    final double left = rect.left * _zoom + inset;
    final double right = rect.right * _zoom + inset - size.width;
    if (left >= offset.dx - 0.01 && right <= offset.dx + 0.01) return offset;
    double dx = layout.rtl ? right : left;
    if (layout.paged) {
      final (:double min, :double max) = layout.restRange(page, _zoom);
      dx = dx.clamp(min, max);
    }
    return Offset(dx, offset.dy);
  }

  /// The scroll offset that puts [point] on [page] at the top of the viewport.
  Offset pointOffset(int page, Offset point) {
    final PageLayout layout = _layout!;
    final Offset content = (layout.pageRect(page).topLeft + point * layout.fitScale(page)) * _zoom;
    if (!layout.horizontal) {
      return _clamp(_besideNeighbor(page, Offset(_offset.dx, content.dy)), _zoom);
    }
    final (:double min, :double max) = layout.restRange(page, _zoom);
    final double main = layout.paged ? content.dx.clamp(min, max) : pageOffset(page).dx;
    return _clamp(Offset(main, content.dy), _zoom);
  }

  /// The scroll offset that centers [rect] on [page], or the current one when
  /// it is already comfortably visible.
  Offset revealOffset(int page, Rect rect) {
    final PageLayout layout = _layout!;
    final Rect shown = toViewport(page, rect);
    final Rect comfortable = EdgeInsets.symmetric(
      horizontal: math.min(24, size.width / 8),
      vertical: math.min(24, size.height / 8),
    ).deflateRect(Offset.zero & size);
    double dx = _offset.dx;
    double dy = _offset.dy;
    if (shown.left < comfortable.left || shown.right > comfortable.right) {
      dx += shown.center.dx - size.width / 2;
    }
    if (shown.top < comfortable.top || shown.bottom > comfortable.bottom) {
      dy += shown.center.dy - size.height / 2;
    }
    Offset target = Offset(dx, dy);
    if (layout.paged) {
      final (:double min, :double max) = layout.restRange(page, _zoom);
      target = _fromAxes(_mainOf(target).clamp(min, max), _crossOfOffset(target));
    }
    return _clamp(target, _zoom);
  }

  /// Where scrolling should come to rest after a drag that began on
  /// [startPage] ended with [velocity], in offset per second on the main axis.
  ///
  /// Returns null when the document should coast freely.
  double? restTarget({required int startPage, required double velocity, required bool snap}) {
    final PageLayout? layout = _layout;
    if (layout == null || !layout.horizontal || !(layout.paged || snap)) return null;
    final double here = mainOffset;
    final double view = size.width;
    final int centered = layout.pageAt((here + view / 2) / _zoom);
    final ({double min, double max}) range = layout.restRange(centered, _zoom);
    final bool insideLargePage = here > range.min + 0.5 && here < range.max - 0.5;
    if (insideLargePage) return null;

    const double minimumFling = 300;
    if (layout.paged && velocity.abs() >= minimumFling) {
      final ({double min, double max}) start = layout.restRange(startPage, _zoom);
      int page = startPage;
      if (velocity > 0 && here > start.max - 0.5) page = layout.neighbor(startPage, 1);
      if (velocity < 0 && here < start.min + 0.5) page = layout.neighbor(startPage, -1);
      final ({double min, double max}) rest = layout.restRange(page, _zoom);
      return here.clamp(rest.min, rest.max);
    }
    // Without page flinging, a fling may cross several pages before it snaps.
    final double projected = layout.paged ? here : here + velocity * 0.3;
    final int page = layout.pageAt((projected + view / 2) / _zoom);
    final ({double min, double max}) rest = layout.restRange(page, _zoom);
    return projected.clamp(rest.min, rest.max);
  }
}
