import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

Matcher failsWith(String code, [String? message]) => throwsA(
  isA<PlatformException>()
      .having((PlatformException e) => e.code, 'code', code)
      .having((PlatformException e) => e.message, 'message', contains(message ?? '')),
);

void main() {
  testWidgets('sets pages, with and without animation', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    expect(await viewer.controller!.setPage(2), isTrue);
    expect(await viewer.page(), 2);
    await tester.pump();
    expect(viewer.events.last, 'page 2/5');
    expect(await viewer.controller!.setPage(4, withAnimation: true), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect((await viewer.position()).dy, greaterThan(-4 * 608));
    await tester.pumpAndSettle();
    expect(await viewer.page(), 4);
    expect(await viewer.controller!.setPage(5), isFalse);
    expect(await viewer.controller!.setPage(-1), isFalse);
    expect(await viewer.page(), 4);
  });

  testWidgets('jumps and settled zooms start rendering before the next frame', (tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(devicePixelRatio: 2);
    await viewer.controller!.setPage(3);
    expect(viewer.engine.document.tasks.last.request.pageIndex, 3);
    expect(viewer.events, isNot(contains('page 3/5')));
    await tester.pumpAndSettle();
    expect(viewer.events, contains('page 3/5'));
    await viewer.controller!.setScale(2.5);
    expect(viewer.engine.document.tasks.last.request.scale, 5);
    await tester.pumpAndSettle();
  });

  testWidgets('sets position and scale in the order of the calls', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    final PdfViewPlatformController controller = viewer.controller!;
    final Future<bool> first = controller.setPosition(const Offset(0, -100));
    final Future<bool> second = controller.setPosition(const Offset(0, -300));
    expect(await controller.getPosition(), const Offset(0, -300));
    expect(await first && await second, isTrue);
    final Future<bool> scale = controller.setScale(3);
    expect(await controller.getScale(), 3);
    expect(await scale, isTrue);
    await controller.setPosition(const Offset(1e6, 1e6));
    expect(await controller.getPosition(), Offset.zero);
    await tester.pumpAndSettle();
  });

  testWidgets('rejects invalid values and goes on', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    final PdfViewPlatformController controller = viewer.controller!;
    await expectLater(controller.setScale(0), failsWith('INVALID_ARGS'));
    await expectLater(controller.setScale(double.nan), failsWith('INVALID_ARGS'));
    await expectLater(
      controller.setPosition(const Offset(double.nan, 0)),
      failsWith('INVALID_ARGS'),
    );
    await expectLater(controller.setZoomLimits(0, 1, 2), failsWith('INVALID_ARGS'));
    await expectLater(controller.setZoomLimits(3, 2, 1), failsWith('INVALID_ARGS'));
    expect(await controller.setScale(2), isTrue);
    expect(await controller.setPosition(const Offset(0, -10)), isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('zoom limits clamp the zoom', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(minZoom: 0.5, maxZoom: 6));
    await viewer.controller!.setScale(100);
    expect(await viewer.scale(), 6);
    await viewer.controller!.setScale(0.1);
    expect(await viewer.scale(), 0.5);
    await viewer.controller!.setZoomLimits(1, 2, 3);
    expect(await viewer.scale(), 1);
    await tester.pumpAndSettle();
  });

  testWidgets('reload starts over without loading again', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(defaultPage: 2));
    viewer.events.clear();
    final int rendered = viewer.engine.document.tasks.length;
    expect(await viewer.controller!.reload(), isTrue);
    await tester.pumpAndSettle();
    expect(viewer.events, <String>['page 0/5']);
    expect(viewer.engine.documents, hasLength(1));
    expect(viewer.engine.document.tasks.length, greaterThan(rendered));
  });

  testWidgets('reads the outline', (WidgetTester tester) async {
    const List<PdfOutlineEntry> outline = <PdfOutlineEntry>[
      PdfOutlineEntry(title: 'One', pageIndex: 1),
    ];
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(outline: outline));
    await viewer.pump();
    final PdfOutlinePlatformController controller =
        viewer.controller! as PdfOutlinePlatformController;
    expect(await controller.isOutlineSupported(), isTrue);
    expect(await controller.getOutline(), outline);
  });

  testWidgets('has no page size before a document is open', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(password: 'x'));
    await viewer.pump();
    await expectLater(
      (viewer.controller! as PdfOutlinePlatformController).getOutline(),
      failsWith('INVALID_STATE'),
    );
    await expectLater(viewer.controller!.getCurrentPageSize(), failsWith('INVALID_STATE'));
    expect(await viewer.controller!.searchText('x'), isEmpty);
  });

  group('places on screen and page', () {
    Future<PdfCoordinatesPlatformController> pump(
      ViewerTester viewer, {
      PdfViewSettings? settings,
    }) async {
      await viewer.pump(settings: settings);
      return viewer.controller! as PdfCoordinatesPlatformController;
    }

    PdfPagePosition at(int page, double x, double y) =>
        PdfPagePosition(pageIndex: page, position: Offset(x, y));

    testWidgets('follow scrolling and zoom', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfCoordinatesPlatformController controller = await pump(viewer);
      expect(await controller.viewToPage(const Offset(30, 40)), at(0, 30, 40));
      expect(await controller.pageToView(at(0, 30, 40)), const Offset(30, 40));

      final Future<bool> moved = viewer.controller!.setPosition(const Offset(0, -500));
      expect(await controller.viewToPage(const Offset(30, 40)), at(0, 30, 540));
      expect(await moved, isTrue);
      expect(await controller.viewToPage(const Offset(30, 104)), isNull, reason: 'between pages');
      expect(await controller.viewToPage(const Offset(30, 118)), at(1, 30, 10));

      await viewer.controller!.setScale(2);
      await viewer.controller!.setPosition(const Offset(-100, -1216));
      expect(await controller.viewToPage(const Offset(20, 40)), at(1, 60, 20));
      expect(await controller.pageToView(at(1, 60, 20)), const Offset(20, 40));
      await tester.pumpAndSettle();
    });

    testWidgets('are known out of view, but not for a page that does not exist', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfCoordinatesPlatformController controller = await pump(viewer);
      expect(await controller.pageToView(at(4, 1, 2)), const Offset(1, 4 * 608 + 2));
      await viewer.controller!.setPage(4);
      expect(await controller.pageToView(at(0, 1, 2)), const Offset(1, 2 - 4 * 608));
      expect(await controller.pageToView(at(5, 0, 0)), isNull);
      expect(await controller.pageToView(at(-1, 0, 0)), isNull);
      await tester.pumpAndSettle();
    });

    testWidgets('leave out what is around a fitted page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(pageSizes: const <Size>[Size(400, 200)]),
      );
      final PdfCoordinatesPlatformController controller = await pump(viewer);
      expect(await controller.viewToPage(const Offset(10, 199)), isNull);
      expect(await controller.viewToPage(const Offset(10, 205)), at(0, 10, 5));
      expect(await controller.viewToPage(const Offset(10, 401)), isNull);
      expect(await controller.viewToPage(const Offset(-1, 205)), isNull);
    });

    testWidgets('tell the two pages of a spread apart', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfCoordinatesPlatformController controller = await pump(
        viewer,
        settings: PdfViewSettings(pageMode: PdfPageMode.double),
      );
      expect(await controller.pageToView(at(0, 100, 200)), const Offset(49, 98));
      expect(await controller.pageToView(at(3, 100, 200)), const Offset(204 + 49, 302 + 98));
      expect(await controller.viewToPage(const Offset(204 + 49, 98)), at(1, 100, 200));
      expect(await controller.viewToPage(const Offset(200, 98)), isNull, reason: 'the gap');
    });

    testWidgets('mirror a spread from right to left', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfCoordinatesPlatformController controller = await pump(
        viewer,
        settings: PdfViewSettings(pageMode: PdfPageMode.double, swipeHorizontal: true, rtl: true),
      );
      const double top = (600 - 294) / 2;
      expect(await controller.pageToView(at(0, 100, 200)), const Offset(204 + 49, top + 98));
      expect(await controller.viewToPage(const Offset(49, top + 98)), at(1, 100, 200));
      expect((await controller.pageToView(at(2, 0, 0)))!.dx, lessThan(0));
    });

    testWidgets('come back unchanged in every layout', (WidgetTester tester) async {
      const List<Size> sizes = <Size>[
        Size(400, 600),
        Size(600, 400),
        Size(300, 400),
        Size(460, 360),
        Size(1000, 200),
      ];
      for (final PdfPageMode mode in <PdfPageMode>[PdfPageMode.single, PdfPageMode.double]) {
        for (final (bool horizontal, bool fling) in <(bool, bool)>[
          (false, false),
          (true, false),
          (true, true),
        ]) {
          for (final bool rtl in <bool>[false, true]) {
            for (final FitPolicy fit in FitPolicy.values) {
              final ViewerTester viewer = ViewerTester(
                tester,
                engine: FakeEngine(pageSizes: sizes),
              );
              await tester.pumpWidget(const SizedBox());
              final PdfCoordinatesPlatformController controller = await pump(
                viewer,
                settings: PdfViewSettings(
                  pageMode: mode,
                  swipeHorizontal: horizontal,
                  pageFling: fling,
                  rtl: rtl,
                  fitPolicy: fit,
                ),
              );
              for (final double scale in <double>[1, 2.5]) {
                await viewer.controller!.setScale(scale);
                for (int page = 0; page < sizes.length; page++) {
                  await viewer.controller!.setPage(page);
                  final Offset place = sizes[page].center(const Offset(-20, 30));
                  final Offset shown = (await controller.pageToView(
                    PdfPagePosition(pageIndex: page, position: place),
                  ))!;
                  final PdfPagePosition? back = await controller.viewToPage(shown);
                  final String reason = '$mode $horizontal $fling $rtl $fit $scale $page';
                  expect(back?.pageIndex, page, reason: reason);
                  expect((back!.position - place).distance, lessThan(1e-6), reason: reason);
                }
              }
              await tester.pumpAndSettle();
            }
          }
        }
      }
    });

    testWidgets('are null before a document is open', (WidgetTester tester) async {
      final PdfCoordinatesPlatformController controller = await pump(
        ViewerTester(tester, engine: FakeEngine(password: 'x')),
      );
      expect(await controller.viewToPage(const Offset(10, 10)), isNull);
      expect(await controller.pageToView(at(0, 0, 0)), isNull);
    });
  });

  group('search', () {
    ViewerTester create(WidgetTester tester) => ViewerTester(
      tester,
      engine: FakeEngine(texts: <int, String>{0: 'Alpha beta', 2: 'alpha\nALPHA', 4: 'omega'}),
    );

    testWidgets('finds, activates and steps through matches', (WidgetTester tester) async {
      final ViewerTester viewer = create(tester);
      await viewer.pump();
      final PdfViewPlatformController controller = viewer.controller!;
      expect(await controller.isTextLayerSupported(), isTrue);
      expect(
        await (controller as PdfLayoutPlatformController).getLayoutFeatures(),
        containsAll(PdfLayoutFeature.values),
      );
      final List<PdfTextMatch> matches = await viewer.search('alpha');
      expect(
        matches.map((PdfTextMatch match) => (match.pageIndex, match.matchIndex, match.text)),
        <(int, int, String)>[(0, 0, 'Alpha'), (2, 1, 'alpha'), (2, 2, 'ALPHA')],
      );
      expect(viewer.events.last, 'search 0/3');
      expect((await controller.nextMatch())!.matchIndex, 1);
      await tester.pumpAndSettle();
      expect(viewer.events, contains('search 1/3'));
      expect(await viewer.page(), 2);
      await controller.nextMatch();
      expect((await controller.nextMatch())!.matchIndex, 0);
      expect((await controller.previousMatch())!.matchIndex, 2);
      expect((await controller.setCurrentMatch(1))!.pageIndex, 2);
      expect(await controller.setCurrentMatch(3), isNull);
      expect(await controller.setCurrentMatch(-1), isNull);
      await controller.clearSearch();
      expect(viewer.events.last, 'search -1/0');
      expect(await controller.nextMatch(), isNull);
      await tester.pumpAndSettle();
    });

    testWidgets('honours caseSensitive and reports no matches', (WidgetTester tester) async {
      final ViewerTester viewer = create(tester);
      await viewer.pump();
      expect(await viewer.search('ALPHA', caseSensitive: true), hasLength(1));
      expect(await viewer.search('nothing'), isEmpty);
      expect(viewer.events.last, 'search -1/0');
      expect(await viewer.search(''), isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('a newer search replaces a running one', (WidgetTester tester) async {
      final ViewerTester viewer = create(tester);
      await viewer.pump();
      final Future<List<PdfTextMatch>> old = viewer.controller!.searchText('alpha');
      final Future<List<PdfTextMatch>> current = viewer.controller!.searchText('omega');
      await tester.pumpAndSettle();
      expect(await old, isEmpty);
      expect(await current, hasLength(1));
      expect(viewer.events.where((String event) => event.startsWith('search')), <String>[
        'search 0/1',
      ]);
      final Future<List<PdfTextMatch>> cleared = viewer.controller!.searchText('alpha');
      await viewer.controller!.clearSearch();
      await tester.pumpAndSettle();
      expect(await cleared, isEmpty);
      expect(viewer.events.last, 'search -1/0');
    });
  });

  group('runtime settings', () {
    Future<void> update(ViewerTester viewer, PdfViewSettings from, PdfViewSettings to) async {
      await viewer.controller!.updateSettings(from.updatesMap(to));
      await viewer.tester.pumpAndSettle();
    }

    testWidgets('color mode and background change without a reload', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfViewSettings light = PdfViewSettings();
      await viewer.pump(settings: light);
      await viewer.scroll(const Offset(0, 100));
      await update(
        viewer,
        light,
        PdfViewSettings(colorMode: PdfColorMode.dark, backgroundColor: const Color(0xFF112233)),
      );
      expect(viewer.engine.documents, hasLength(1));
      expect(viewer.engine.document.tasks.last.request.dark, isTrue);
      expect(await viewer.position(), const Offset(0, -100));
      expect(find.byType(CustomPaint).first, paints..rect(color: const Color(0xFF112233)));
    });

    testWidgets('zoom limits, swipe and selection', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(texts: {0: 'abc'}));
      final PdfViewSettings before = PdfViewSettings();
      await viewer.pump(settings: before);
      await viewer.mouseDrag(const Offset(15, 26), const Offset(390, 26));
      expect(viewer.events.last, 'selection abc');
      await update(
        viewer,
        before,
        PdfViewSettings(minZoom: 2, maxZoom: 3, enableSwipe: false, enableTextSelection: false),
      );
      expect(viewer.events, contains('selection null'));
      expect(await viewer.scale(), 2);
      final Offset position = await viewer.position();
      await viewer.scroll(const Offset(0, 100));
      expect(await viewer.position(), position);
    });

    testWidgets('pageFling switches the layout on the same page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(pageSizes: List<Size>.filled(5, const Size(200, 600))),
      );
      final PdfViewSettings before = PdfViewSettings(
        swipeHorizontal: true,
        pageFling: false,
        pageSnap: false,
        fitPolicy: FitPolicy.BOTH,
        defaultPage: 2,
      );
      await viewer.pump(settings: before);
      expect(await viewer.page(), 2);
      await update(
        viewer,
        before,
        PdfViewSettings(
          swipeHorizontal: true,
          pageFling: true,
          pageSnap: false,
          fitPolicy: FitPolicy.BOTH,
          defaultPage: 2,
        ),
      );
      expect(await viewer.page(), 2);
      expect(viewer.engine.documents, hasLength(1));
    });

    testWidgets('page alignment moves a short document', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(pageSizes: const <Size>[Size(400, 200)]),
      );
      final PdfViewSettings before = PdfViewSettings();
      await viewer.pump(settings: before);
      final double centered = (await viewer.position()).dy;
      await update(viewer, before, PdfViewSettings(pageAlignment: PageAlignment.top));
      expect(viewer.engine.documents, hasLength(1));
      expect(centered, (await viewer.position()).dy);
    });
  });
}
