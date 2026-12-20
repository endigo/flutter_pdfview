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
  int pagesPerRow = 1,
  bool rightToLeft = false,
}) => PageLayout(
  pageSizes: pages,
  viewport: viewport,
  fitPolicy: fit,
  horizontal: horizontal,
  paged: paged,
  alignment: alignment,
  gap: gap,
  pagesPerRow: pagesPerRow,
  rightToLeft: rightToLeft,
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
    expect(layout.rowStart(2), 1640);
    expect(layOut(const <Size>[portrait, portrait], gap: 0).rowStart(1), 800);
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
          if (layout.rowStart(page) < to && layout.rowStart(page) + layout.rowLength(page) > from)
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

  group('two pages per row', () {
    const Size wide = Size(800, 600);
    final List<Size> five = List<Size>.filled(5, portrait);

    test('fit as a pair, and the last one alone keeps that size', () {
      final PageLayout layout = layOut(five, viewport: wide, pagesPerRow: 2);
      expect(layout.pageRect(0), const Rect.fromLTWH(0, 0, 396, 792));
      expect(layout.pageRect(1), const Rect.fromLTWH(404, 0, 396, 792));
      expect(layout.pageRect(2).topLeft, const Offset(0, 800));
      expect(layout.pageRect(4), const Rect.fromLTWH(202, 1600, 396, 792));
      expect(layout.contentSize, const Size(800, 2392));
    });

    test('share one scale when their sizes differ', () {
      final PageLayout layout = layOut(
        const <Size>[portrait, landscape],
        viewport: const Size(608, 600),
        pagesPerRow: 2,
      );
      expect(layout.pageRect(0), const Rect.fromLTWH(0, 0, 200, 400));
      // The lower page is centered next to the higher one.
      expect(layout.pageRect(1), const Rect.fromLTWH(208, 100, 400, 200));
      expect(layout.fitScale(0), layout.fitScale(1));
    });

    test('HEIGHT and BOTH fit the pair', () {
      final PageLayout height = layOut(five, viewport: wide, pagesPerRow: 2, fit: FitPolicy.HEIGHT);
      expect(height.pageRect(0).size, const Size(300, 600));
      final PageLayout both = layOut(
        five,
        viewport: const Size(308, 600),
        pagesPerRow: 2,
        fit: FitPolicy.BOTH,
      );
      expect(both.pageRect(0), const Rect.fromLTWH(0, 0, 150, 300));
    });

    test('a document of one page is not shown at half size', () {
      final PageLayout layout = layOut(const <Size>[portrait], viewport: wide, pagesPerRow: 2);
      expect(layout.pageRect(0).width, 800);
    });

    test('are found and turned together', () {
      final PageLayout layout = layOut(five, viewport: wide, pagesPerRow: 2);
      expect(layout.pagesBetween(0, 600), (first: 0, last: 1));
      expect(layout.pagesBetween(700, 900), (first: 0, last: 3));
      expect(layout.pagesBetween(1600, 2000), (first: 4, last: 4));
      expect(layout.mostVisiblePage(700, 1300), 2);
      expect(layout.turn(1, 1), 2);
      expect(layout.turn(3, -1), 0);
      expect(layout.turn(4, 1), isNull);
    });
  });

  group('right to left', () {
    test('the first page is at the right end', () {
      final PageLayout layout = layOut(
        const <Size>[portrait, landscape, portrait],
        fit: FitPolicy.BOTH,
        horizontal: true,
        paged: true,
        rightToLeft: true,
      );
      expect(layout.pageRect(0), const Rect.fromLTWH(866, 0, 300, 600));
      expect(layout.restRange(0, 1), (min: 816.0, max: 816.0));
      expect(layout.restRange(2, 1), (min: 0.0, max: 0.0));
      expect(layout.pagesBetween(0, 1000), (first: 0, last: 2));
      expect(layout.pagesBetween(420, 1000), (first: 0, last: 1));
      expect(layout.neighbor(0, -1), 1);
      expect(layout.neighbor(0, 1), 0);
      expect(layout.turn(0, 1), 1);
    });

    test('ties still go to the earlier page', () {
      final PageLayout layout = layOut(
        List<Size>.filled(3, const Size(200, 600)),
        fit: FitPolicy.HEIGHT,
        horizontal: true,
        gap: 0,
        rightToLeft: true,
      );
      expect(layout.mostVisiblePage(200, 600), 0);
    });

    test('mirrors a pair, also in a vertical document', () {
      for (final bool horizontal in <bool>[false, true]) {
        final PageLayout layout = layOut(
          List<Size>.filled(4, portrait),
          viewport: const Size(800, 600),
          horizontal: horizontal,
          pagesPerRow: 2,
          rightToLeft: true,
        );
        expect(layout.pageRect(0).left - layout.pageRect(1).left, 404);
        expect(layout.pageRect(2).left - layout.pageRect(3).left, 404);
        if (!horizontal) expect(layout.pageRect(2).top, 800);
      }
    });
  });

  test('degenerate pages do not break the layout', () {
    final PageLayout layout = layOut(const <Size>[Size.zero, Size(double.nan, 10), portrait]);
    expect(layout.mainExtent.isFinite, isTrue);
    expect(layout.pageRect(2).width, 400);
    expect(layOut(const <Size>[]).contentSize, Size.zero);
  });
}
