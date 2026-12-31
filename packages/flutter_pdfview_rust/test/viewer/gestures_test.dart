import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

const Offset center = Offset(200, 300);

PdfViewSettings paged({bool pageSnap = true}) =>
    PdfViewSettings(swipeHorizontal: true, pageFling: true, pageSnap: pageSnap);

void main() {
  group('touch', () {
    testWidgets('dragging scrolls and reports position and page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await tester.timedDragFrom(center, const Offset(0, -250), const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final Offset position = await viewer.position();
      expect(position.dy, lessThan(-200));
      expect(viewer.draws.last, (position.dx, position.dy, 1.0));
      await tester.timedDragFrom(center, const Offset(0, -250), const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(viewer.events.last, 'page 1/5');
    });

    testWidgets('a fling coasts on, and a touch stops it without a tap', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await tester.flingFrom(center, const Offset(0, -100), 2000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final double early = (await viewer.position()).dy;
      await tester.pump(const Duration(milliseconds: 100));
      final double later = (await viewer.position()).dy;
      expect(later, lessThan(early));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      await viewer.waitForDoubleTap();
      expect((await viewer.position()).dy, later);
      expect(viewer.events, isNot(contains('tap')));
    });

    testWidgets('a touch that stops a fling is no tap when another follows elsewhere', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await tester.flingFrom(center, const Offset(0, -100), 2000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(center + const Offset(0, 150));
      await viewer.waitForDoubleTap();
      expect(viewer.events.where((String event) => event == 'tap'), hasLength(1));
    });

    testWidgets('pinching zooms around the fingers', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      final TestGesture one = await tester.startGesture(center - const Offset(30, 0), pointer: 1);
      final TestGesture two = await tester.startGesture(center + const Offset(30, 0), pointer: 2);
      for (int i = 0; i < 10; i++) {
        await one.moveBy(const Offset(-6, 0));
        await two.moveBy(const Offset(6, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final double target = await viewer.scale();
      bool requested() => viewer.engine.document.tasks.any((task) => task.request.scale == target);
      expect(requested(), isFalse);
      await one.up();
      await two.up();
      await tester.pump();
      expect(requested(), isTrue);
      await tester.pumpAndSettle();
      final double scale = await viewer.scale();
      expect(scale, inInclusiveRange(2, 3.5));
      final Offset position = await viewer.position();
      expect(position.dx, closeTo(200 - 200 * scale, 25));
    });

    testWidgets('a double tap zooms in and out, and is not a tap', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      Future<void> doubleTap() async {
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        await viewer.waitForDoubleTap();
      }

      await doubleTap();
      expect(await viewer.scale(), 2);
      await doubleTap();
      expect(await viewer.scale(), 1);
      expect(viewer.events, isNot(contains('tap')));
      await viewer.controller!.setZoomLimits(1, 3, 4);
      await doubleTap();
      expect(await viewer.scale(), 3);
    });

    testWidgets('a double tap draws the page it leads to at once', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      final List<FakeRenderTask> tasks = viewer.engine.document.tasks;
      Future<List<PdfRenderRequest>> requestedAtSecondTap() async {
        tasks.clear();
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(center);
        return [for (final FakeRenderTask task in tasks) task.request];
      }

      final List<PdfRenderRequest> zoomedIn = await requestedAtSecondTap();
      expect(zoomedIn, isNotEmpty);
      expect(zoomedIn.map((PdfRenderRequest request) => request.scale), everyElement(2));
      await tester.pumpAndSettle();
      await viewer.waitForDoubleTap();
      expect(await viewer.scale(), 2);
      expect(tasks.where((FakeRenderTask task) => task.cancelled), isEmpty);
      expect(tasks, hasLength(zoomedIn.length), reason: 'nothing else is left to draw');

      final List<PdfRenderRequest> zoomedOut = await requestedAtSecondTap();
      expect(zoomedOut.map((PdfRenderRequest request) => request.scale), everyElement(1));
      await tester.pumpAndSettle();
      expect(await viewer.scale(), 1);
    });

    testWidgets('a double tap keeps the pages on screen until it arrives', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await viewer.scroll(const Offset(0, 300));
      final int shown = viewer.decoder.alive;
      expect(shown, greaterThanOrEqualTo(2));
      const Offset onSecondPage = Offset(200, 580);
      await tester.tapAt(onSecondPage);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(onSecondPage);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(viewer.decoder.images.take(2).map((image) => image.debugDisposed), [false, false]);
      await tester.pumpAndSettle();
      await viewer.waitForDoubleTap();
    });

    testWidgets('a double tap does not zoom without enableDoubleTap', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfViewSettings off = PdfViewSettings(enableDoubleTap: false);
      await viewer.pump(settings: off);
      Future<void> doubleTap() async {
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        await viewer.waitForDoubleTap();
      }

      await doubleTap();
      expect(await viewer.scale(), 1);
      expect(viewer.events.where((String event) => event == 'tap'), hasLength(2));
      await viewer.controller!.updateSettings(off.updatesMap(PdfViewSettings()));
      await doubleTap();
      expect(await viewer.scale(), 2);
    });

    testWidgets('a tap waits for a second one only if that would zoom', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await tester.tapAt(center);
      expect(viewer.pageTaps, isEmpty);
      await viewer.waitForDoubleTap();
      expect(viewer.pageTaps, hasLength(1));

      await viewer.controller!.updateSettings(
        PdfViewSettings().updatesMap(PdfViewSettings(enableDoubleTap: false)),
      );
      await tester.tapAt(center);
      expect(viewer.pageTaps, hasLength(2));
      await viewer.waitForDoubleTap();
      expect(viewer.pageTaps, hasLength(2));
    });

    testWidgets('no tap is lost when double taps are turned off between two', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await tester.tapAt(center);
      await viewer.controller!.updateSettings(
        PdfViewSettings().updatesMap(PdfViewSettings(enableDoubleTap: false)),
      );
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(center);
      expect(viewer.pageTaps, hasLength(2));
    });

    testWidgets('a tap is reported once', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await tester.tapAt(center);
      await viewer.waitForDoubleTap();
      expect(viewer.events.where((String event) => event == 'tap'), hasLength(1));
    });

    testWidgets('a tap on a page tells where on it', (WidgetTester tester) async {
      // Page 1 is half as wide, so it is shown twice as large.
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(pageSizes: const <Size>[Size(400, 600), Size(200, 300), Size(400, 600)]),
      );
      Future<void> expectTap(Offset at, (int, Offset)? expected) async {
        viewer.events.clear();
        viewer.pageTaps.clear();
        await tester.tapAt(at);
        await viewer.waitForDoubleTap();
        expect(viewer.events, contains('tap'));
        if (expected == null) {
          expect(viewer.pageTaps, isEmpty);
          return;
        }
        final (int page, Offset point) = viewer.pageTaps.single;
        expect(page, expected.$1);
        expect((point - expected.$2).distance, lessThan(0.01), reason: '$point');
      }

      await viewer.pump();
      await expectTap(const Offset(50, 80), (0, const Offset(50, 80)));
      await viewer.controller!.setPage(1);
      await tester.pumpAndSettle();
      await expectTap(const Offset(50, 80), (1, const Offset(25, 40)));
      await viewer.controller!.setPage(0);
      await viewer.controller!.setScale(2);
      await viewer.controller!.setPosition(const Offset(-100, -300));
      await tester.pumpAndSettle();
      await expectTap(const Offset(50, 80), (0, const Offset(75, 190)));

      // Pairs: 400 and 200 points wide at one scale, page 0 on the right.
      await tester.pumpWidget(const SizedBox());
      await viewer.pump(
        settings: PdfViewSettings(
          pageMode: PdfPageMode.double,
          rtl: true,
          swipeHorizontal: true,
          spacing: 0,
          autoSpacing: false,
        ),
      );
      final double scale = await viewer.scale() * 400 / 600;
      final double top = 300 - 300 * scale;
      await expectTap(Offset(400 - 390 * scale, top + 20 * scale), (0, const Offset(10, 20)));
      await expectTap(Offset(200 * scale - 10, 300), (1, Offset(200 - 10 / scale, 150)));
      await expectTap(const Offset(200, 20), null);
    });

    testWidgets('a long press selects a word and extends it', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(texts: {0: 'Hello brave world'}),
      );
      await viewer.pump();
      final TestGesture finger = await tester.startGesture(charCenter(2));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await tester.pump();
      expect(viewer.events.last, 'selection Hello');
      await finger.moveTo(charCenter(10) + const Offset(3, 0));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      expect(await viewer.controller!.getSelectedText(), 'Hello brave');
    });
  });

  group('paged', () {
    testWidgets('a fling turns exactly one page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: paged());
      await tester.flingFrom(center, const Offset(-200, 0), 5000);
      await tester.pumpAndSettle();
      expect(await viewer.page(), 1);
      expect(await viewer.position(), const Offset(-408, 0));
      await tester.flingFrom(center, const Offset(200, 0), 5000);
      await tester.pumpAndSettle();
      expect(await viewer.position(), Offset.zero);
    });

    testWidgets('a short drag returns to the page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: paged());
      await tester.timedDragFrom(center, const Offset(-120, 0), const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(await viewer.position(), Offset.zero);
    });

    testWidgets('a wheel turns one page per swipe', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: paged());
      for (int i = 0; i < 10; i++) {
        await tester.sendEventToBinding(
          const PointerScrollEvent(position: center, scrollDelta: Offset(0, 30)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();
      expect(await viewer.page(), 1);
      await viewer.scroll(const Offset(0, -100));
      expect(await viewer.page(), 0);
    });
  });

  group('without animatePageChanges', () {
    PdfViewSettings jumping({bool rtl = false}) => PdfViewSettings(
      swipeHorizontal: true,
      pageFling: false,
      animatePageChanges: false,
      rtl: rtl,
    );

    testWidgets('a swipe shows the next page at its end, in one step', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: jumping());
      final TestGesture finger = await tester.startGesture(center);
      for (int i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(-15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(await viewer.position(), Offset.zero);
      viewer.draws.clear();
      await finger.up();
      expect(await viewer.position(), const Offset(-408, 0));
      await tester.pumpAndSettle();
      expect(viewer.draws.map((d) => d.$1).toSet(), <double>{-408});
      expect(viewer.events.last, 'page 1/5');
    });

    testWidgets('a short or vertical drag stays on the page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: jumping());
      await tester.timedDragFrom(center, const Offset(-45, 0), const Duration(seconds: 2));
      await tester.timedDragFrom(center, const Offset(-60, 100), const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(await viewer.page(), 0);
    });

    testWidgets('a zoomed page is panned, and turns at its edge', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: jumping());
      await viewer.controller!.setScale(2);
      await viewer.controller!.setPosition(Offset.zero);
      await tester.timedDragFrom(center, const Offset(-150, 0), const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(await viewer.page(), 0);
      expect((await viewer.position()).dx, lessThan(-100));
      await tester.flingFrom(center, const Offset(-190, 0), 2000);
      await tester.pumpAndSettle();
      expect(await viewer.page(), 0);
      expect((await viewer.position()).dx, -400);
      await tester.flingFrom(center, const Offset(-190, 0), 2000);
      await tester.pumpAndSettle();
      expect(await viewer.page(), 1);
      expect((await viewer.position()).dx, -816);
      expect(await viewer.scale(), 2);
    });

    testWidgets('follows rtl, the keyboard and the wheel', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: jumping(rtl: true));
      await tester.flingFrom(center, const Offset(100, 0), 1000);
      await tester.pump();
      expect(await viewer.page(), 1);
      await viewer.press(LogicalKeyboardKey.arrowLeft);
      expect(await viewer.page(), 2);
      for (int i = 0; i < 10; i++) {
        await tester.sendEventToBinding(
          const PointerScrollEvent(position: center, scrollDelta: Offset(0, 30)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(await viewer.page(), 3);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('can be turned on and off on the same page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: paged());
      await viewer.controller!.setPage(2);
      await viewer.controller!.updateSettings(<String, dynamic>{'animatePageChanges': false});
      await tester.pumpAndSettle();
      expect(await viewer.page(), 2);
      await tester.flingFrom(center, const Offset(-100, 0), 1000);
      await tester.pump();
      expect(await viewer.position(), const Offset(-3 * 408, 0));
    });
  });

  group('wheel', () {
    testWidgets('scrolls, and zooms at the pointer with ctrl', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await viewer.scroll(const Offset(0, 100));
      expect(await viewer.position(), const Offset(0, -100));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await viewer.scroll(const Offset(0, -100), at: const Offset(0, 100));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      final double scale = await viewer.scale();
      expect(scale, greaterThan(1.5));
      final Offset position = await viewer.position();
      expect(position.dx, 0);
      expect(position.dy, closeTo(100 - 200 * scale, 1e-6));
    });

    testWidgets('shift scrolls sideways when zoomed', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await viewer.controller!.setScale(2);
      final Offset before = await viewer.position();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await viewer.scroll(const Offset(0, 50));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(await viewer.position(), before - const Offset(50, 0));
    });

    testWidgets('a browser pinch zooms', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await tester.sendEventToBinding(const PointerScaleEvent(position: center, scale: 1.5));
      await tester.pumpAndSettle();
      expect(await viewer.scale(), 1.5);
    });
  });

  testWidgets('a trackpad scrolls and pinches', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    final TestGesture pad = await tester.createGesture(kind: ui.PointerDeviceKind.trackpad);
    await pad.panZoomStart(center);
    await tester.pump();
    for (int i = 1; i <= 10; i++) {
      await pad.panZoomUpdate(center, pan: Offset(0, -20.0 * i));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect((await viewer.position()).dy, lessThan(-150));

    await pad.panZoomStart(center);
    for (int i = 1; i <= 10; i++) {
      await pad.panZoomUpdate(center, scale: 1 + i * 0.1);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pad.panZoomEnd();
    await tester.pump(const Duration(milliseconds: 100));
    bool sharp() => viewer.engine.document.tasks.any((task) => task.request.scale > 1.9);
    expect(sharp(), isFalse);
    await tester.pump(const Duration(milliseconds: 51));
    expect(sharp(), isTrue);
    await tester.pumpAndSettle();
    expect(await viewer.scale(), closeTo(2, 1e-6));
  });

  group('mouse', () {
    final FakeEngine engine = FakeEngine(
      texts: <int, String>{0: 'Hello brave world\nsecond line', 1: 'Next page'},
      links: <int, List<PdfPageLink>>{
        0: const <PdfPageLink>[
          PdfPageLink(rect: Rect.fromLTWH(20, 200, 100, 20), uri: 'https://example.com/a'),
        ],
      },
    );

    testWidgets('dragging selects text across lines', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester, engine: engine);
      await viewer.pump();
      await viewer.mouseDrag(
        charCenter(6) - const Offset(3, 0),
        charCenter(5, line: 1) + const Offset(3, 0),
      );
      expect(viewer.events.last, 'selection brave world\nsecond');
      expect(await viewer.position(), Offset.zero);
      await tester.tapAt(const Offset(300, 500), kind: ui.PointerDeviceKind.mouse);
      await viewer.waitForDoubleTap();
      expect(viewer.events, containsAllInOrder(<String>['selection null', 'tap']));
      expect(await viewer.controller!.getSelectedText(), isNull);
    });

    testWidgets('a drag past the edge scrolls and selects the next page', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester, engine: engine);
      await viewer.pump();
      final TestGesture mouse = await tester.startGesture(
        charCenter(0, line: 1) - const Offset(3, 0),
        kind: ui.PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(const Offset(390, 400));
      await tester.pump();
      await mouse.moveTo(const Offset(390, 640));
      for (int i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await mouse.up();
      await tester.pumpAndSettle();
      expect((await viewer.position()).dy, lessThan(-100));
      expect(await viewer.controller!.getSelectedText(), startsWith('second line\nNext page'));
    });

    testWidgets('a click waits for a second one only on text', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester, engine: engine);
      await viewer.pump();
      final TestGesture mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: charCenter(8));
      await tester.pumpAndSettle();
      await mouse.removePointer();

      await tester.tapAt(const Offset(200, 500), kind: ui.PointerDeviceKind.mouse);
      expect(viewer.pageTaps, hasLength(1));
      await tester.tapAt(charCenter(8), kind: ui.PointerDeviceKind.mouse);
      expect(viewer.pageTaps, hasLength(1));
      await viewer.waitForDoubleTap();
      expect(viewer.pageTaps, hasLength(2));
    });

    testWidgets('a double click selects a word', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester, engine: engine);
      await viewer.pump();
      await tester.tapAt(charCenter(8), kind: ui.PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(charCenter(8), kind: ui.PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await viewer.waitForDoubleTap();
      expect(viewer.events.last, 'selection brave');
      expect(await viewer.scale(), 1);
    });

    testWidgets('dragging pans when text cannot be selected', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester, engine: engine);
      await viewer.pump(settings: PdfViewSettings(enableTextSelection: false));
      await viewer.mouseDrag(const Offset(200, 400), const Offset(200, 200));
      expect((await viewer.position()).dy, lessThan(-150));
      expect(await viewer.controller!.getSelectedText(), isNull);
    });

    testWidgets('the scroll indicator can be dragged', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester, engine: engine);
      await viewer.pump(settings: PdfViewSettings(showScrollIndicators: true));
      await viewer.mouseDrag(const Offset(396, 20), const Offset(396, 320));
      expect((await viewer.position()).dy, lessThan(-1000));
      expect(await viewer.controller!.getSelectedText(), isNull);
    });

    testWidgets('the cursor shows links and text', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester, engine: engine);
      await viewer.pump();
      final TestGesture mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(300, 500));
      addTearDown(mouse.removePointer);
      Future<MouseCursor?> cursorAt(Offset position) async {
        await mouse.moveTo(position);
        await tester.pumpAndSettle();
        await mouse.moveBy(const Offset(1, 0));
        await tester.pumpAndSettle();
        return RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
      }

      expect(await cursorAt(const Offset(300, 500)), SystemMouseCursors.basic);
      expect(await cursorAt(charCenter(1)), SystemMouseCursors.text);
      expect(await cursorAt(const Offset(50, 210)), SystemMouseCursors.click);
    });
  });

  group('links', () {
    const PdfPageLink web = PdfPageLink(
      rect: Rect.fromLTWH(0, 0, 100, 50),
      uri: 'https://example.com/a',
    );
    const PdfPageLink mail = PdfPageLink(
      rect: Rect.fromLTWH(0, 100, 100, 50),
      uri: 'mailto:a@example.com',
    );
    const PdfPageLink internal = PdfPageLink(
      rect: Rect.fromLTWH(0, 200, 100, 50),
      pageIndex: 3,
      target: Offset(0, 100),
    );
    ViewerTester create(WidgetTester tester) => ViewerTester(
      tester,
      engine: FakeEngine(
        links: <int, List<PdfPageLink>>{
          0: const <PdfPageLink>[web, mail, internal],
        },
      ),
    );

    testWidgets('only web links open, all external ones are reported', (WidgetTester tester) async {
      final ViewerTester viewer = create(tester);
      await viewer.pump();
      await tester.tapAt(web.rect.center);
      await viewer.waitForDoubleTap();
      await tester.tapAt(mail.rect.center);
      await viewer.waitForDoubleTap();
      expect(viewer.opened, <Uri>[Uri.parse(web.uri!)]);
      expect(viewer.events, containsAllInOrder(<String>['link ${web.uri}', 'link ${mail.uri}']));
    });

    testWidgets('preventLinkNavigation only reports', (WidgetTester tester) async {
      final ViewerTester viewer = create(tester);
      await viewer.pump(settings: PdfViewSettings(preventLinkNavigation: true));
      await tester.tapAt(web.rect.center);
      await viewer.waitForDoubleTap();
      expect(viewer.opened, isEmpty);
      expect(viewer.events, contains('link ${web.uri}'));
    });

    testWidgets('internal links scroll to their target', (WidgetTester tester) async {
      final ViewerTester viewer = create(tester);
      await viewer.pump();
      await tester.tapAt(internal.rect.center);
      await tester.pumpAndSettle();
      await viewer.waitForDoubleTap();
      expect(await viewer.position(), const Offset(0, -(3 * 608.0 + 100)));
      expect(viewer.events.where((String event) => event.startsWith('link')), isEmpty);
    });
  });

  group('inside a scrollable', () {
    Widget list(Widget viewer) => ListView(
      children: <Widget>[
        SizedBox(height: 400, child: viewer),
        const SizedBox(height: 2000),
      ],
    );
    double scrolled(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

    testWidgets('the scrollable gets drags by default', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(wrap: list);
      await tester.timedDragFrom(
        const Offset(200, 300),
        const Offset(0, -200),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      expect(scrolled(tester), greaterThan(100));
      expect(await viewer.position(), Offset.zero);
    });

    testWidgets('an eager recognizer gives them to the viewer', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(
        wrap: list,
        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
      );
      await tester.timedDragFrom(
        const Offset(200, 300),
        const Offset(0, -200),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      expect(scrolled(tester), 0);
      expect((await viewer.position()).dy, lessThan(-100));
      // Taps still work when the recognizer wins at once.
      await tester.tapAt(const Offset(200, 200));
      await viewer.waitForDoubleTap();
      expect(viewer.events.last, 'tap');
    });

    testWidgets('the wheel moves on to the scrollable at the end', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(pageSizes: const <Size>[Size(400, 600)]),
      );
      await viewer.pump(wrap: list);
      await viewer.scroll(const Offset(0, 500), at: const Offset(200, 200));
      expect(await viewer.position(), const Offset(0, -200));
      expect(scrolled(tester), 0);
      await viewer.scroll(const Offset(0, 50), at: const Offset(200, 200));
      expect(scrolled(tester), 50);
    });
  });

  testWidgets('enableSwipe: false blocks scrolling but not zooming', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(enableSwipe: false));
    await tester.timedDragFrom(center, const Offset(0, -200), const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await viewer.scroll(const Offset(0, 100));
    expect(await viewer.position(), Offset.zero);
    await tester.sendEventToBinding(const PointerScaleEvent(position: center, scale: 2));
    await tester.pumpAndSettle();
    expect(await viewer.scale(), 2);
    expect(await viewer.controller!.setPage(2), isTrue);
    await tester.pumpAndSettle();
    expect(await viewer.page(), 2);
  });
}
