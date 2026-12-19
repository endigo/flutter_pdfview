import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show FitPolicy, PageAlignment;

/// Where every page sits at zoom 1, in logical pixels.
///
/// Zooming scales the whole arrangement, gaps included, so it never needs a new
/// layout. "Main" is the axis the pages follow each other on, "cross" the other.
class PageLayout {
  /// Arranges [pageSizes] (in points) for a [viewport].
  ///
  /// With [paged], every page gets a slot at least as long as the viewport, so
  /// only one is visible at rest.
  PageLayout({
    required List<Size> pageSizes,
    required this.viewport,
    required FitPolicy fitPolicy,
    required this.horizontal,
    required this.paged,
    required PageAlignment alignment,
    required double gap,
  }) : _alignTop = alignment == PageAlignment.top,
       _fit = Float64List(pageSizes.length),
       _slotStart = Float64List(pageSizes.length),
       _slotLength = Float64List(pageSizes.length),
       _main = Float64List(pageSizes.length),
       _cross = Float64List(pageSizes.length) {
    final double viewMain = horizontal ? viewport.width : viewport.height;
    double position = 0;
    double widest = 0;
    for (int i = 0; i < pageSizes.length; i++) {
      // A degenerate page must not turn the whole layout into NaN.
      final double width = _positive(pageSizes[i].width);
      final double height = _positive(pageSizes[i].height);
      final double byWidth = viewport.width / width;
      final double byHeight = viewport.height / height;
      final double fit = switch (fitPolicy) {
        FitPolicy.WIDTH => byWidth,
        FitPolicy.HEIGHT => byHeight,
        FitPolicy.BOTH => math.min(byWidth, byHeight),
      };
      _fit[i] = fit;
      _main[i] = (horizontal ? width : height) * fit;
      _cross[i] = (horizontal ? height : width) * fit;
      _slotStart[i] = position;
      _slotLength[i] = paged ? math.max(_main[i], viewMain) : _main[i];
      position += _slotLength[i] + gap;
      widest = math.max(widest, _cross[i]);
    }
    mainExtent = pageSizes.isEmpty ? 0 : position - gap;
    crossExtent = widest;
  }

  /// The size of the area the pages are shown in.
  final Size viewport;

  /// Whether pages follow each other from left to right.
  final bool horizontal;

  /// Whether one page is shown at a time.
  final bool paged;

  /// Length of all pages and gaps.
  late final double mainExtent;

  /// The largest page extent across the main axis.
  late final double crossExtent;

  final bool _alignTop;
  final Float64List _fit;
  final Float64List _slotStart;
  final Float64List _slotLength;
  final Float64List _main;
  final Float64List _cross;

  static double _positive(double value) => value.isFinite && value > 0 ? value : 1;

  /// The number of pages.
  int get pageCount => _fit.length;

  /// The size of the arrangement.
  Size get contentSize =>
      horizontal ? Size(mainExtent, crossExtent) : Size(crossExtent, mainExtent);

  /// Logical pixels per point of page [index].
  double fitScale(int index) => _fit[index];

  /// The start of page [index] on the main axis.
  double pageStart(int index) => _slotStart[index] + (_slotLength[index] - _main[index]) / 2;

  /// The length of page [index] on the main axis.
  double pageLength(int index) => _main[index];

  /// The area of page [index].
  Rect pageRect(int index) {
    final double start = pageStart(index);
    final double free = crossExtent - _cross[index];
    return horizontal
        ? Rect.fromLTWH(start, _alignTop ? 0 : free / 2, _main[index], _cross[index])
        : Rect.fromLTWH(free / 2, start, _cross[index], _main[index]);
  }

  /// The last page whose slot starts at or before [position].
  int pageAt(double position) {
    int low = 0;
    int high = pageCount - 1;
    while (low < high) {
      final int middle = (low + high + 1) >> 1;
      if (_slotStart[middle] <= position) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The pages that intersect the main-axis interval [from]..[to].
  ({int first, int last}) pagesBetween(double from, double to) {
    int first = pageAt(from);
    final int last = math.max(first, pageAt(to));
    if (first < last && pageStart(first) + _main[first] <= from) first++;
    return (first: first, last: last);
  }

  /// The page that covers most of [from]..[to]; ties go to the earlier page.
  int mostVisiblePage(double from, double to) {
    final (:int first, :int last) = pagesBetween(from, to);
    int best = first;
    double bestLength = 0;
    for (int i = first; i <= last; i++) {
      final double start = pageStart(i);
      final double length = math.min(start + _main[i], to) - math.max(start, from);
      // The tolerance keeps rounding from breaking a tie towards a later page.
      if (length > bestLength + 1e-6) {
        best = i;
        bestLength = length;
      }
    }
    return best;
  }

  /// The main-axis scroll offsets at which page [index] is at rest at [zoom].
  ///
  /// A page that fits has one such offset (centered); a larger one can be
  /// scrolled between its two edges.
  ({double min, double max}) restRange(int index, double zoom) {
    final double view = horizontal ? viewport.width : viewport.height;
    final double start = pageStart(index) * zoom;
    final double length = _main[index] * zoom;
    if (length <= view + 0.01) {
      final double centered = start - (view - length) / 2;
      return (min: centered, max: centered);
    }
    return (min: start, max: start + length - view);
  }
}
