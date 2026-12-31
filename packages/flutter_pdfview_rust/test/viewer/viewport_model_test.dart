import 'dart:ui';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_layout.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewport_model.dart';
import 'package:flutter_test/flutter_test.dart';

ViewportModel model({
  int pages = 5,
  Size page = const Size(400, 600),
  List<Size>? pageSizes,
  Size viewport = const Size(400, 600),
  bool horizontal = false,
  bool paged = false,
  PageAlignment alignment = PageAlignment.center,
  int pagesPerRow = 1,
  bool rtl = false,
  double gap = 8,
}) => ViewportModel()
  ..setLayout(
    layoutOf(
      pageSizes: pageSizes ?? List<Size>.filled(pages, page),
      viewport: viewport,
      horizontal: horizontal,
      paged: paged,
      alignment: alignment,
      pagesPerRow: pagesPerRow,
      rtl: rtl,
      gap: gap,
    ),
    alignTop: alignment == PageAlignment.top,
  );

PageLayout layoutOf({
  List<Size>? pageSizes,
  Size viewport = const Size(400, 600),
  FitPolicy fitPolicy = FitPolicy.WIDTH,
  bool horizontal = false,
  bool paged = false,
  PageAlignment alignment = PageAlignment.center,
  int pagesPerRow = 1,
  bool rtl = false,
  double gap = 8,
}) => PageLayout(
  pageSizes: pageSizes ?? List<Size>.filled(5, const Size(400, 600)),
  viewport: viewport,
  fitPolicy: fitPolicy,
  horizontal: horizontal,
  paged: paged,
  alignment: alignment,
  gap: gap,
  pagesPerRow: pagesPerRow,
  rtl: rtl,
);

void main() {
  test('a short document sits in the middle or at the top', () {
    expect(
      model(pages: 1, page: const Size(400, 200)).pageRect(0),
      const Rect.fromLTWH(0, 200, 400, 200),
    );
    expect(
      model(pages: 1, page: const Size(400, 200), alignment: PageAlignment.top).pageRect(0),
      const Rect.fromLTWH(0, 0, 400, 200),
    );
  });

  test('zooming keeps the point under the pointer in place', () {
    final ViewportModel viewport = model()..scrollTo(const Offset(0, 700));
    const Offset focal = Offset(120, 250);
    final PagePoint before = viewport.hitTest(focal)!;
    viewport.zoomTo(2.5, focal);
    final PagePoint after = viewport.hitTest(focal)!;
    expect(after.page, before.page);
    expect((after.point - before.point).distance, lessThan(1e-6));
  });

  test('zooming in steps ends where one step does', () {
    const Offset belowTheMiddle = Offset(200, 320);
    final ViewportModel viewport = model(pages: 1, page: const Size(400, 200));
    final ViewportModel destination = viewport.zoomed(4, belowTheMiddle);
    final ViewportPlace from = viewport.place;
    for (final double zoom in <double>[1.5, 2, 3, 4]) {
      viewport.zoomTo(zoom, belowTheMiddle, from: from);
    }
    expect(viewport.place, destination.place);
  });

  test('zoom and scroll offset stay within their limits', () {
    final ViewportModel viewport = model()..zoomTo(100, Offset.zero);
    expect(viewport.zoom, 4);
    viewport.scrollTo(const Offset(1e9, 1e9));
    expect(viewport.offset, viewport.maxOffset);
    viewport.zoomTo(0.1, Offset.zero);
    expect(viewport.zoom, 1);
    expect(viewport.offset.dx, 0);
    viewport.setZoomLimits(2, 3);
    expect(viewport.zoom, 2);
  });

  test('hit testing converts to points on the page', () {
    final ViewportModel viewport = model(page: const Size(200, 300));
    expect(viewport.hitTest(const Offset(100, 50)), (page: 0, point: const Offset(50, 25)));
    viewport.scrollTo(const Offset(0, 608));
    expect(viewport.hitTest(const Offset(100, 50)), (page: 1, point: const Offset(50, 25)));
    viewport.scrollTo(const Offset(0, 304));
    // Between the pages nothing is hit, but the nearest page is known.
    expect(viewport.hitTest(const Offset(100, 300)), isNull);
    expect(viewport.nearestPage(const Offset(100, 297))!.page, 0);
    expect(viewport.nearestPage(const Offset(100, 303))!.page, 1);
  });

  test('a page rect and a hit test are inverse at any zoom', () {
    final ViewportModel viewport = model()
      ..scrollTo(const Offset(0, 900))
      ..zoomTo(1.7, const Offset(30, 40));
    const Rect onPage = Rect.fromLTWH(50, 60, 10, 10);
    final int page = viewport.currentPage;
    final Offset shown = viewport.toViewport(page, onPage).center;
    expect((viewport.nearestPage(shown)!.point - onPage.center).distance, lessThan(1e-6));
  });

  test('resizing keeps the place and the zoom', () {
    final ViewportModel viewport = model()
      ..zoomTo(2, Offset.zero)
      ..scrollTo(const Offset(0, 2 * (608 + 300)));
    final double start = viewport.nearestPage(Offset.zero)!.point.dy;
    viewport.setLayout(
      PageLayout(
        pageSizes: List<Size>.filled(5, const Size(400, 600)),
        viewport: const Size(800, 500),
        fitPolicy: FitPolicy.WIDTH,
        horizontal: false,
        paged: false,
        alignment: PageAlignment.center,
        gap: 8,
      ),
      alignTop: false,
    );
    expect(viewport.zoom, 2);
    expect(viewport.nearestPage(Offset.zero)!.page, 1);
    expect(viewport.nearestPage(Offset.zero)!.point.dy, closeTo(start, 1e-6));
  });

  test('a jump to a page that cannot reach the top still makes it current', () {
    final ViewportModel viewport = model(pages: 4, page: const Size(400, 200))
      ..scrollTo(const Offset(0, 1e9));
    expect(viewport.currentPage, 2);
    viewport.scrollTo(viewport.pageOffset(3), page: 3);
    expect(viewport.currentPage, 3);
    viewport.scrollTo(viewport.offset - const Offset(0, 10));
    expect(viewport.currentPage, 2);
  });

  test('reveal moves only when needed', () {
    final ViewportModel viewport = model();
    expect(viewport.revealOffset(0, const Rect.fromLTWH(100, 300, 50, 10)), Offset.zero);
    final Offset target = viewport.revealOffset(2, const Rect.fromLTWH(100, 300, 50, 10));
    viewport.scrollTo(target);
    expect(viewport.toViewport(2, const Rect.fromLTWH(100, 300, 50, 10)).center.dy, 300);
  });

  group('two pages', () {
    // Each page is 400 x 600 here, and each row 808 wide.
    ViewportModel pairs({bool horizontal = false, bool rtl = false, double gap = 8}) => model(
      viewport: const Size(808, 600),
      horizontal: horizontal,
      paged: horizontal,
      pagesPerRow: 2,
      rtl: rtl,
      gap: gap,
    );

    test('a hit test finds the page on its side', () {
      final ViewportModel viewport = pairs();
      expect(viewport.hitTest(const Offset(100, 50)), (page: 0, point: const Offset(100, 50)));
      expect(viewport.hitTest(const Offset(508, 50)), (page: 1, point: const Offset(100, 50)));
      expect(viewport.hitTest(const Offset(404, 50)), isNull);
      expect(viewport.nearestPage(const Offset(407, 50))!.page, 1);
      expect(pairs(rtl: true).hitTest(const Offset(100, 50)), (
        page: 1,
        point: const Offset(100, 50),
      ));
    });

    test('the edge that pages without a gap share belongs to one of them', () {
      for (final ViewportModel viewport in <ViewportModel>[
        pairs(gap: 0),
        pairs(gap: 0, rtl: true),
        pairs(gap: 0, horizontal: true),
        model(gap: 0),
      ]) {
        for (int page = 0; page < 4; page++) {
          final PagePoint corner = (page: page, point: Offset.zero);
          expect(viewport.hitTest(viewport.pointInViewport(corner)), corner);
        }
      }
    });

    test('the second page stays current until the reader leaves the pair', () {
      final ViewportModel viewport = pairs();
      viewport.scrollTo(viewport.pageOffset(3), page: 3);
      expect(viewport.offset, const Offset(0, 608));
      expect(viewport.currentPage, 3);
      viewport.scrollTo(const Offset(0, 650));
      expect(viewport.currentPage, 3);
      viewport.zoomTo(2, Offset.zero);
      expect(viewport.currentPage, 3);
      viewport
        ..zoomTo(1, Offset.zero)
        ..scrollTo(Offset.zero);
      expect(viewport.currentPage, 0);
      viewport.scrollTo(const Offset(0, 608));
      expect(viewport.currentPage, 2);
    });

    test('a page is current as soon as a jump to it shows its pair', () {
      final ViewportModel viewport = pairs();
      final List<int> seen = <int>[viewport.currentPage];
      for (double y = 0; y <= 608; y += 76) {
        viewport.scrollTo(Offset(0, y), page: 3, arrived: y == 608);
        if (viewport.currentPage != seen.last) seen.add(viewport.currentPage);
      }
      expect(seen, <int>[0, 3]);
    });

    test('a jump to the second page of a zoomed pair shows it', () {
      for (final bool horizontal in <bool>[false, true]) {
        final ViewportModel viewport = pairs(horizontal: horizontal)..zoomTo(2, Offset.zero);
        viewport.scrollTo(viewport.pageOffset(1), page: 1);
        expect(viewport.pageRect(1).left, closeTo(8, 1e-6), reason: 'horizontal: $horizontal');
        viewport.scrollTo(viewport.pageOffset(0), page: 0);
        expect(viewport.pageRect(0).left, closeTo(0, 1e-6));
      }
    });

    test('changing the number of pages keeps the current one', () {
      final ViewportModel viewport = model(viewport: const Size(808, 600))
        ..scrollTo(const Offset(0, 3 * 1220));
      expect(viewport.currentPage, 3);
      PageLayout layout(int pagesPerRow) => PageLayout(
        pageSizes: List<Size>.filled(5, const Size(400, 600)),
        viewport: const Size(808, 600),
        fitPolicy: FitPolicy.WIDTH,
        horizontal: false,
        paged: false,
        alignment: PageAlignment.center,
        gap: 8,
        pagesPerRow: pagesPerRow,
      );
      viewport.setLayout(layout(2), alignTop: false);
      expect(viewport.currentPage, 3);
      expect(viewport.offset.dy, closeTo(608, 1e-6));
      viewport.setLayout(layout(1), alignTop: false);
      expect(viewport.currentPage, 3);
      expect(viewport.offset.dy, closeTo(3 * 1220, 1e-6));
    });
  });

  group('a new layout', () {
    test('leaves the page a jump could not bring to the top in view', () {
      final ViewportModel viewport = model(pagesPerRow: 2);
      viewport.scrollTo(viewport.pageOffset(4), page: 4);
      expect(viewport.offset.dy, 298);
      viewport.setLayout(layoutOf(), alignTop: false);
      expect(viewport.currentPage, 4);
      expect(viewport.pageRect(4).top, 0);

      final ViewportModel short = model(page: const Size(400, 200));
      short.scrollTo(short.pageOffset(4), page: 4);
      short.setLayout(
        layoutOf(
          pageSizes: List<Size>.filled(5, const Size(400, 200)),
          viewport: const Size(400, 300),
        ),
        alignTop: false,
      );
      expect(short.currentPage, 4);
      expect(short.pageRect(4).bottom, 300);
    });

    test('shows at least half a view of a page that was nearly over', () {
      final ViewportModel viewport = model()
        ..zoomTo(2, Offset.zero)
        ..scrollTo(const Offset(0, 1216 + 1200 - 310));
      expect(viewport.currentPage, 1);
      viewport.setLayout(layoutOf(pagesPerRow: 2), alignTop: false);
      expect(viewport.currentPage, 1);
      expect(viewport.pageRect(1).bottom, closeTo(294, 1e-6));
    });

    test('keeps what is in the middle of a zoomed page when the order is mirrored', () {
      for (final bool horizontal in <bool>[false, true]) {
        final ViewportModel viewport = model(
          pagesPerRow: 2,
          horizontal: horizontal,
          paged: horizontal,
        )..zoomTo(2, Offset.zero);
        viewport.scrollTo(viewport.pageOffset(0), page: 0);
        final PagePoint before = viewport.hitTest(const Offset(200, 10))!;
        viewport.setLayout(
          layoutOf(pagesPerRow: 2, horizontal: horizontal, paged: horizontal, rtl: true),
          alignTop: false,
        );
        final PagePoint after = viewport.hitTest(const Offset(200, 10))!;
        expect(after.page, 0, reason: 'horizontal: $horizontal');
        expect((after.point - before.point).distance, lessThan(20));
      }
    });

    test('shows the current page of a zoomed pair alone', () {
      final ViewportModel viewport = model(pagesPerRow: 2)..zoomTo(2, Offset.zero);
      viewport.scrollTo(viewport.pageOffset(1), page: 1);
      viewport.setLayout(layoutOf(), alignTop: false);
      expect(viewport.currentPage, 1);
      expect(viewport.hitTest(const Offset(200, 10))!.page, 1);
    });
  });

  test('a jump to the shorter page of a pair brings it into view', () {
    // Page 1 sits halfway down page 0, 700 to 1100 pixels from the top.
    final ViewportModel viewport = model(
      pageSizes: const <Size>[Size(400, 1800), Size(400, 400), Size(400, 600)],
      viewport: const Size(808, 600),
      pagesPerRow: 2,
    );
    viewport.scrollTo(viewport.pageOffset(1), page: 1);
    expect(viewport.pageRect(1).top, 0);
    expect(viewport.currentPage, 1);
    viewport.scrollTo(viewport.pageOffset(0), page: 0);
    expect(viewport.offset, Offset.zero);

    final ViewportModel paged = model(
      pageSizes: const <Size>[Size(400, 1800), Size(400, 400)],
      viewport: const Size(808, 600),
      horizontal: true,
      paged: true,
      pagesPerRow: 2,
    );
    paged.scrollTo(paged.pageOffset(1), page: 1);
    expect(paged.pageRect(1).top, 0);
    // The tall page fills the view already.
    paged.scrollTo(paged.pageOffset(0), page: 0);
    expect(paged.offset.dy, 700);
  });

  group('right to left', () {
    test('starts at the right end and turns to the left', () {
      final ViewportModel viewport = model(horizontal: true, paged: true, rtl: true);
      viewport.scrollTo(viewport.pageOffset(0), page: 0);
      expect(viewport.offset.dx, 4 * 408);
      viewport.scrollTo(const Offset(4 * 408 - 60, 0));
      double? rest(double velocity) =>
          viewport.restTarget(startPage: 0, velocity: velocity, snap: true);
      expect(rest(-2000), 3 * 408);
      expect(rest(2000), 4 * 408);
      expect(rest(0), 4 * 408);
    });

    test('a zoomed page starts at its right edge', () {
      final ViewportModel viewport = model(horizontal: true, paged: true, rtl: true)
        ..zoomTo(2, Offset.zero);
      viewport.scrollTo(viewport.pageOffset(1), page: 1);
      expect(viewport.pageRect(1).right, closeTo(400, 1e-6));
    });
  });

  group('rest position', () {
    test('vertical documents coast freely', () {
      expect(model().restTarget(startPage: 0, velocity: 2000, snap: true), isNull);
    });

    test('a fling turns one page, a slow drag returns or completes', () {
      final ViewportModel viewport = model(horizontal: true, paged: true)
        ..scrollTo(const Offset(60, 0));
      double? rest(double velocity) =>
          viewport.restTarget(startPage: 0, velocity: velocity, snap: true);
      expect(rest(2000), 408);
      expect(rest(-2000), 0);
      expect(rest(0), 0);
      viewport.scrollTo(const Offset(260, 0));
      expect(rest(0), 408);
    });

    test('a zoomed page is scrolled to its edge before the next one', () {
      final ViewportModel viewport = model(horizontal: true, paged: true)
        ..zoomTo(2, Offset.zero)
        ..scrollTo(const Offset(100, 0));
      expect(viewport.restTarget(startPage: 0, velocity: 2000, snap: true), isNull);
      viewport.scrollTo(const Offset(420, 0));
      expect(viewport.restTarget(startPage: 0, velocity: 2000, snap: true), 816);
    });

    test('snapping without flinging may pass several pages', () {
      final ViewportModel viewport = model(horizontal: true);
      expect(viewport.restTarget(startPage: 0, velocity: 3000, snap: true), 816);
      expect(viewport.restTarget(startPage: 0, velocity: 3000, snap: false), isNull);
    });
  });
}
