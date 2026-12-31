import 'package:flutter/widgets.dart';

import 'viewer_options.dart';
import 'viewport_model.dart';
import 'viewport_motion.dart';

/// Every way of getting around a document: by page, by distance and by zoom.
class ViewportNavigator {
  /// Creates a navigator for [viewport].
  ViewportNavigator({required this.viewport, required this.motion, required this.options});

  /// Where the reader is.
  final ViewportModel viewport;

  /// Animates the moves.
  final ViewportMotion motion;

  /// The live settings.
  final ViewerOptions options;

  /// Whether the system asks for reduced motion; moves are then immediate.
  bool disableAnimations = false;

  /// The zoom a double tap goes to, when the app has set one.
  double? doubleTapZoom;

  int get _pageCount => viewport.layout?.pageCount ?? 0;

  void _moveTo(Offset target, {int? page, required bool animate, Offset? Function()? again}) {
    if (animate && !disableAnimations) {
      motion.scrollTo(target, page: page, again: again);
    } else {
      motion.stop();
      viewport.scrollTo(target, page: page);
    }
  }

  /// Animates to what [target] returns, also if the layout changes on the way.
  void _slideTo(Offset Function() target, {int? page}) =>
      _moveTo(target(), page: page, animate: true, again: target);

  /// Shows the start of [page], which must exist.
  void goToPage(int page, {bool animate = false}) => animate
      ? _slideTo(() => viewport.pageOffset(page), page: page)
      : _moveTo(viewport.pageOffset(page), page: page, animate: false);

  /// The scroll offset nearest to the current one at which [page] is at rest.
  Offset _restingOn(int page) {
    final (:double min, :double max) = viewport.layout!.restRange(page, viewport.zoom);
    return viewport.clampOffset(viewport.withMain(viewport.mainOffset.clamp(min, max)));
  }

  /// Shows [point] on [page], or its start without one.
  void goToPoint(int page, Offset? point) {
    if (page < 0 || page >= _pageCount) return;
    if (point == null) {
      goToPage(page, animate: true);
    } else {
      _slideTo(() => viewport.pointOffset(page, point), page: _inPair(page));
    }
  }

  /// Brings [rect] on [page] into view.
  void reveal(int page, Rect rect, {bool animate = true}) {
    Offset target() => viewport.revealOffset(page, rect);
    _moveTo(target(), page: _inPair(page), animate: animate, again: target);
  }

  /// [page] when two are shown, where the offset does not tell which is meant.
  int? _inPair(int page) => viewport.layout!.pagesPerRow > 1 ? page : null;

  /// Goes [rows] pages, or pairs of pages, forward or, when negative, back.
  ///
  /// Returns whether there is such a page.
  bool turnPage(int rows) {
    if (_pageCount == 0) return false;
    final int? target = viewport.layout!.turn(viewport.currentPage, rows);
    if (target == null) return false;
    goToPage(target, animate: options.animatePageChanges);
    return true;
  }

  /// Shows the page that a swipe by [travel], which ended with [velocity],
  /// turned to from the scroll offset [start], at once.
  ///
  /// Returns whether it turned one: a short or vertical swipe does not, nor does
  /// one that still had some of a zoomed page to show.
  bool swipeToPage({required Offset start, required Offset travel, required Offset velocity}) {
    if (travel.dx.abs() <= travel.dy.abs()) return false;
    final double direction = travel.dx.sign;
    if (travel.dx.abs() < 50 && velocity.dx * direction < 300) return false;
    final int from = viewport.currentPage;
    final ({double min, double max}) range = viewport.layout!.restRange(from, viewport.zoom);
    if (direction > 0 ? start.dx < range.max - 1 : start.dx > range.min + 1) return false;
    final int page = viewport.layout!.neighbor(from, direction.toInt());
    if (page == from) return false;
    _moveTo(_restingOn(page), animate: false);
    return true;
  }

  /// Goes to the start or the end of the document.
  void goToEdge({required bool end}) {
    if (_pageCount == 0) return;
    final int page = end ? viewport.layout!.rowOf(_pageCount - 1).first : 0;
    if (!end || viewport.layout!.paged) {
      goToPage(page, animate: true);
    } else {
      _slideTo(
        () => viewport.horizontal
            ? Offset(viewport.readingDirection < 0 ? 0 : viewport.maxOffset.dx, viewport.offset.dy)
            : Offset(viewport.offset.dx, viewport.maxOffset.dy),
        page: page,
      );
    }
  }

  /// Where scrolling by [delta] leads without turning a page.
  ///
  /// In a paged layout that is at most the edge of the current page.
  Offset offsetAfter(Offset delta) {
    final Offset target = viewport.clampOffset(viewport.offset + delta);
    if (!(viewport.layout?.paged ?? false)) return target;
    final (:double min, :double max) = viewport.layout!.restRange(
      viewport.currentPage,
      viewport.zoom,
    );
    return Offset(target.dx.clamp(min, max), target.dy);
  }

  /// Scrolls by [delta] without turning a page; returns whether it moved.
  bool scrollBy(Offset delta, {bool animate = false}) {
    final Offset target = offsetAfter(delta);
    if (target == viewport.offset) return false;
    _moveTo(target, animate: animate);
    return true;
  }

  /// Zooms by [factor] around [focal].
  void zoomBy(double factor, Offset focal) {
    if (!factor.isFinite || factor <= 0) return;
    motion.stop();
    viewport.zoomTo(viewport.zoom * factor, focal);
  }

  /// Zooms to [zoom] around [focal].
  void zoomTo(double zoom, Offset focal) {
    final double target = zoom.clamp(viewport.minZoom, viewport.maxZoom);
    if (disableAnimations) {
      motion.stop();
      viewport.zoomTo(target, focal);
      motion.onDestinationChanged?.call();
    } else {
      motion.zoomTo(target, focal);
    }
  }

  /// Zooms in around [focal] at the fitted zoom, and back to it otherwise.
  void toggleZoom(Offset focal) {
    final bool fitted = (viewport.zoom - 1).abs() <= 0.02;
    zoomTo(fitted ? doubleTapZoom ?? 2 : 1, focal);
  }

  /// Continues after a drag that began on [startPage] was released with
  /// [velocity], in scroll offset per second.
  void release({required int startPage, required Offset velocity}) {
    if (viewport.layout == null) return;
    final double main = viewport.horizontal ? velocity.dx : velocity.dy;
    final double? rest = viewport.restTarget(
      startPage: startPage,
      // Without a slide, `swipeToPage` has turned the page or nothing does.
      velocity: options.swipeJumps ? 0 : main,
      snap: options.pageSnap,
    );
    if (rest != null) {
      final Offset target = viewport.clampOffset(viewport.withMain(rest));
      if ((target - viewport.offset).distance > 0.5) {
        final int page = viewport.layout!.pageAt((rest + viewport.size.width / 2) / viewport.zoom);
        _moveTo(target, animate: true, again: () => _restingOn(page));
        return;
      }
    }
    Offset min = Offset.zero;
    Offset max = viewport.maxOffset;
    if (viewport.layout!.paged) {
      // Coasting inside a zoomed page stops at its edges.
      min = offsetAfter(const Offset(double.negativeInfinity, double.negativeInfinity));
      max = offsetAfter(Offset.infinite);
    }
    if (velocity.distance < 50) return;
    final bool snaps = viewport.horizontal && options.pageSnap;
    motion.coast(
      velocity,
      min: min,
      max: max,
      onEnd: snaps ? _snap : null,
      again: snaps ? () => _restingOn(viewport.currentPage) : null,
    );
  }

  /// Coasting can end between two pages.
  void _snap() {
    final double? rest = viewport.restTarget(
      startPage: viewport.currentPage,
      velocity: 0,
      snap: true,
    );
    if (rest == null) return;
    _moveTo(
      viewport.clampOffset(viewport.withMain(rest)),
      animate: true,
      again: () => _restingOn(viewport.currentPage),
    );
  }
}
