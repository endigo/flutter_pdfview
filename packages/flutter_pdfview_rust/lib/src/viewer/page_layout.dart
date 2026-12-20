import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show FitPolicy, PageAlignment;

/// Where every page sits at zoom 1, in logical pixels.
///
/// Pages are arranged in rows of one or two. Zooming scales the whole
/// arrangement, gaps included, so it never needs a new layout. "Main" is the
/// axis the rows follow each other on, "cross" the other.
class PageLayout {
  /// Arranges [pageSizes] (in points) for a [viewport].
  ///
  /// With [paged], every row gets a slot at least as long as the viewport, so
  /// only one is visible at rest. [rightToLeft] mirrors the order of horizontal
  /// rows and of the two pages in a row.
  PageLayout({
    required List<Size> pageSizes,
    required this.viewport,
    required FitPolicy fitPolicy,
    required this.horizontal,
    required this.paged,
    required PageAlignment alignment,
    required double gap,
    int pagesPerRow = 1,
    this.rightToLeft = false,
  }) : pageCount = pageSizes.length,
       // A single page has no neighbor to leave room for.
       pagesPerRow = pageSizes.length < 2 ? 1 : pagesPerRow,
       _alignTop = alignment == PageAlignment.top {
    final int rows = _rowCount = (pageCount + this.pagesPerRow - 1) ~/ this.pagesPerRow;
    _pages = List<Size>.filled(pageCount, Size.zero);
    _fit = Float64List(rows);
    _slotStart = Float64List(rows);
    _slotLength = Float64List(rows);
    _main = Float64List(rows);
    _cross = Float64List(rows);
    final double viewMain = horizontal ? viewport.width : viewport.height;
    double position = 0;
    double widest = 0;
    for (int slot = 0; slot < rows; slot++) {
      final (:int first, :int last) = _pagesIn(slot);
      double width = 0;
      double height = 0;
      for (int page = first; page <= last; page++) {
        // A degenerate page must not turn the whole layout into NaN.
        _pages[page] = Size(_positive(pageSizes[page].width), _positive(pageSizes[page].height));
        width += _pages[page].width;
        height = math.max(height, _pages[page].height);
      }
      // A last page on its own is as large as it would be in a pair.
      final bool alone = this.pagesPerRow == 2 && first == last;
      final double between = this.pagesPerRow == 2 ? gap : 0;
      final double byWidth = math.max(1, viewport.width - between) / (alone ? width * 2 : width);
      final double byHeight = viewport.height / height;
      final double fit = switch (fitPolicy) {
        FitPolicy.WIDTH => byWidth,
        FitPolicy.HEIGHT => byHeight,
        FitPolicy.BOTH => math.min(byWidth, byHeight),
      };
      for (int page = first; page <= last; page++) {
        _pages[page] *= fit;
      }
      final double rowWidth = width * fit + (alone ? 0 : between);
      _fit[slot] = fit;
      _main[slot] = horizontal ? rowWidth : height * fit;
      _cross[slot] = horizontal ? height * fit : rowWidth;
      _slotStart[slot] = position;
      _slotLength[slot] = paged ? math.max(_main[slot], viewMain) : _main[slot];
      position += _slotLength[slot] + gap;
      widest = math.max(widest, _cross[slot]);
    }
    mainExtent = pageSizes.isEmpty ? 0 : position - gap;
    crossExtent = widest;
  }

  /// The size of the area the pages are shown in.
  final Size viewport;

  /// Whether rows follow each other horizontally.
  final bool horizontal;

  /// Whether one row is shown at a time.
  final bool paged;

  /// Whether pages run from right to left.
  final bool rightToLeft;

  /// The number of pages.
  final int pageCount;

  /// The number of pages side by side, 1 or 2.
  final int pagesPerRow;

  /// Length of all rows and gaps.
  late final double mainExtent;

  /// The largest row extent across the main axis.
  late final double crossExtent;

  final bool _alignTop;
  late final int _rowCount;
  late final List<Size> _pages;

  // By slot: the place of a row along the main axis, which is not its place in
  // the document when the rows are mirrored.
  late final Float64List _fit;
  late final Float64List _slotStart;
  late final Float64List _slotLength;
  late final Float64List _main;
  late final Float64List _cross;

  static double _positive(double value) => value.isFinite && value > 0 ? value : 1;

  /// The way the document runs on the main axis: 1, or -1 when mirrored.
  int get readingDirection => horizontal && rightToLeft ? -1 : 1;

  /// The row in [slot], or the slot of a row: mirroring is its own inverse.
  int _mirrored(int slot) => readingDirection < 0 ? _rowCount - 1 - slot : slot;

  int _slotOf(int page) => _mirrored(page ~/ pagesPerRow);

  ({int first, int last}) _pagesIn(int slot) {
    final int first = _mirrored(slot) * pagesPerRow;
    return (first: first, last: math.min(first + pagesPerRow, pageCount) - 1);
  }

  /// The pages in the row of page [index].
  ({int first, int last}) rowOf(int index) => _pagesIn(_slotOf(index));

  /// The first page of the row [rows] after the one of page [index], or before
  /// it when negative. Null when there is no such row.
  int? turn(int index, int rows) {
    final int row = index ~/ pagesPerRow + rows;
    return row < 0 || row >= _rowCount ? null : row * pagesPerRow;
  }

  /// The first page of the next row on the main axis after the one of page
  /// [index], or of the previous one when [direction] is -1. Stays at the ends.
  int neighbor(int index, int direction) => turn(index, direction * readingDirection) ?? index;

  /// The size of the arrangement.
  Size get contentSize =>
      horizontal ? Size(mainExtent, crossExtent) : Size(crossExtent, mainExtent);

  /// Logical pixels per point of page [index].
  double fitScale(int index) => _fit[_slotOf(index)];

  /// The start of the row of page [index] on the main axis.
  double rowStart(int index) => _startOf(_slotOf(index));

  double _startOf(int slot) => _slotStart[slot] + (_slotLength[slot] - _main[slot]) / 2;

  /// The length of the row of page [index] on the main axis.
  double rowLength(int index) => _main[_slotOf(index)];

  /// The area of page [index].
  Rect pageRect(int index) {
    final int slot = _slotOf(index);
    final double free = crossExtent - _cross[slot];
    final Rect row = horizontal
        ? Rect.fromLTWH(_startOf(slot), _alignTop ? 0 : free / 2, _main[slot], _cross[slot])
        : Rect.fromLTWH(free / 2, _startOf(slot), _cross[slot], _main[slot]);
    if (pagesPerRow == 1) return row;
    final Size page = _pages[index];
    // A page on its own is as wide as its row, so either side will do.
    final bool left = index.isEven != rightToLeft;
    return Offset(
          left ? row.left : row.right - page.width,
          _alignTop ? row.top : row.center.dy - page.height / 2,
        ) &
        page;
  }

  /// The last slot that starts at or before [position].
  int _slotAt(double position) {
    int low = 0;
    int high = _rowCount - 1;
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

  /// The first page of the last row whose slot starts at or before [position].
  int pageAt(double position) => _pagesIn(_slotAt(position)).first;

  /// The pages whose rows intersect the main-axis interval [from]..[to].
  ({int first, int last}) pagesBetween(double from, double to) {
    int first = _slotAt(from);
    final int last = math.max(first, _slotAt(to));
    if (first < last && _startOf(first) + _main[first] <= from) first++;
    final ({int first, int last}) a = _pagesIn(first);
    final ({int first, int last}) b = _pagesIn(last);
    return readingDirection < 0 ? (first: b.first, last: a.last) : (first: a.first, last: b.last);
  }

  /// The first page of the row that covers most of [from]..[to]; ties go to the
  /// earlier row.
  int mostVisiblePage(double from, double to) {
    final (:int first, :int last) = pagesBetween(from, to);
    int best = first;
    double bestLength = 0;
    for (int page = first; page <= last; page += pagesPerRow) {
      final double start = rowStart(page);
      final double length = math.min(start + rowLength(page), to) - math.max(start, from);
      // The tolerance keeps rounding from breaking a tie towards a later page.
      if (length > bestLength + 1e-6) {
        best = page;
        bestLength = length;
      }
    }
    return best;
  }

  /// The main-axis scroll offsets at which the row of page [index] is at rest
  /// at [zoom].
  ///
  /// A row that fits has one such offset (centered); a larger one can be
  /// scrolled between its two edges.
  ({double min, double max}) restRange(int index, double zoom) {
    final double view = horizontal ? viewport.width : viewport.height;
    final double start = rowStart(index) * zoom;
    final double length = rowLength(index) * zoom;
    if (length <= view + 0.01) {
      final double centered = start - (view - length) / 2;
      return (min: centered, max: centered);
    }
    return (min: start, max: start + length - view);
  }
}
