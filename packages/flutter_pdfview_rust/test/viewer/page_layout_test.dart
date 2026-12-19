import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_layout.dart';
import 'package:flutter_test/flutter_test.dart';

PageLayout layOut(
  List<Size> pages, {
  Size viewport = const Size(400, 600),
  FitPolicy fit = FitPolicy.WIDTH,
  bool horizontal = false,
  bool paged = false,
  PageAlignment alignment = PageAlignment.center,
  double gap = 8,
}) => PageLayout(
  pageSizes: pages,
  viewport: viewport,
  fitPolicy: fit,
  horizontal: horizontal,
  paged: paged,
  alignment: alignment,
  gap: gap,
);

void main() {
  const Size portrait = Size(200, 400);
  const Size landscape = Size(400, 200);

  test('WIDTH scales every page to the width of the viewport', () {
    final PageLayout layout = layOut(const <Size>[portrait, landscape]);
    expect(layout.pageRect(0), const Rect.fromLTWH(0, 0, 400, 800));
    expect(layout.pageRect(1), const Rect.fromLTWH(0, 808, 400, 200));
    expect(layout.contentSize, const Size(400, 1008));
  });

  test('HEIGHT scales every page to the height of the viewport', () {
    final PageLayout layout = layOut(const <Size>[portrait, landscape], fit: FitPolicy.HEIGHT);
    // The narrower page is centered beside the wider one.
    expect(layout.pageRect(0), const Rect.fromLTWH(450, 0, 300, 600));
    expect(layout.pageRect(1), const Rect.fromLTWH(0, 608, 1200, 600));
  });

  test('BOTH shows every page whole', () {
    final PageLayout layout = layOut(const <Size>[portrait, landscape], fit: FitPolicy.BOTH);
    expect(layout.pageRect(0).size, const Size(300, 600));
    expect(layout.pageRect(1).size, const Size(400, 200));
  });

  test('gaps are only between pages', () {
    final PageLayout layout = layOut(const <Size>[portrait, portrait, portrait], gap: 20);
    expect(layout.mainExtent, 3 * 800 + 2 * 20);
    expect(layout.pageStart(2), 1640);
    expect(layOut(const <Size>[portrait, portrait], gap: 0).pageStart(1), 800);
  });

  test('a paged layout gives every page a whole viewport', () {
    final PageLayout layout = layOut(
      const <Size>[portrait, landscape],
      fit: FitPolicy.BOTH,
      horizontal: true,
      paged: true,
    );
    expect(layout.pageRect(0), const Rect.fromLTWH(50, 0, 300, 600));
    expect(layout.pageRect(1), const Rect.fromLTWH(408, 200, 400, 200));
    expect(layout.restRange(0, 1), (min: 0.0, max: 0.0));
    expect(layout.restRange(1, 1), (min: 408.0, max: 408.0));
    // A zoomed page rests anywhere between its edges.
    expect(layout.restRange(1, 2), (min: 816.0, max: 1216.0));
  });

  test('top alignment puts short pages of a row at the top', () {
    final PageLayout layout = layOut(
      const <Size>[portrait, landscape],
      fit: FitPolicy.BOTH,
      horizontal: true,
      alignment: PageAlignment.top,
    );
    expect(layout.pageRect(1).top, 0);
  });

  test('finds pages the same way as a linear search', () {
    final math.Random random = math.Random(1);
    final List<Size> pages = List<Size>.generate(
      1000,
      (_) => Size(100 + random.nextDouble() * 500, 100 + random.nextDouble() * 900),
    );
    final PageLayout layout = layOut(pages);
    for (int i = 0; i < 200; i++) {
      final double from = random.nextDouble() * layout.mainExtent;
      final double to = from + 600;
      final List<int> expected = <int>[
        for (int page = 0; page < pages.length; page++)
          if (layout.pageStart(page) < to &&
              layout.pageStart(page) + layout.pageLength(page) > from)
            page,
      ];
      final (:int first, :int last) = layout.pagesBetween(from, to);
      expect(<int>[first, last], <int>[expected.first, expected.last]);
    }
  });

  test('the earlier of two equally visible pages is the current one', () {
    final PageLayout layout = layOut(const <Size>[landscape, landscape, landscape]);
    expect(layout.mostVisiblePage(0, 600), 0);
    expect(layout.mostVisiblePage(100, 500), 1);
  });

  test('degenerate pages do not break the layout', () {
    final PageLayout layout = layOut(const <Size>[Size.zero, Size(double.nan, 10), portrait]);
    expect(layout.mainExtent.isFinite, isTrue);
    expect(layout.pageRect(2).width, 400);
    expect(layOut(const <Size>[]).contentSize, Size.zero);
  });
}
