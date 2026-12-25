import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/flutter_pdfview_rust.dart';
import 'package:flutter_pdfview_rust/src/viewer/rust_pdf_view_controller.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewport_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

const Rect field = Rect.fromLTWH(100, 200, 80, 30);
const Key box = Key('box');

List<PdfPageWidget> boxOnFirstPage(BuildContext context, int page) => <PdfPageWidget>[
  if (page == 0)
    const PdfPageWidget(
      rect: field,
      child: ColoredBox(key: box, color: Color(0x10000000)),
    ),
];

ViewportModel viewportOf(ViewerTester viewer) =>
    (viewer.controller! as RustPdfViewController).core.viewport;

void main() {
  test('the Rust viewer shows page widgets', () {
    expect(FlutterPdfViewRust(), isA<PdfPageWidgetsPlatform>());
  });

  testWidgets('builds only the pages on or near the screen', (WidgetTester tester) async {
    final Set<int> built = <int>{};
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(pageSizes: List<Size>.filled(50, const Size(400, 600))),
      pageWidgets: (BuildContext context, int page) {
        built.add(page);
        return const <PdfPageWidget>[];
      },
    );
    await viewer.pump();
    expect(built, <int>{0, 1});
    built.clear();
    await viewer.controller!.setPage(20);
    await tester.pumpAndSettle();
    expect(built, <int>{19, 20, 21});
  });

  testWidgets('a page widget sits on its place of the page, and grows with it', (
    WidgetTester tester,
  ) async {
    final ViewerTester viewer = ViewerTester(tester, pageWidgets: boxOnFirstPage);
    await viewer.pump();
    expect(tester.getRect(find.byKey(box)), field);
    expect(tester.getSize(find.byKey(box)), field.size);

    await viewer.controller!.setScale(2);
    await tester.pumpAndSettle();
    final Rect shown = viewportOf(viewer).toViewport(0, field);
    expect(shown.size, field.size * 2);
    expect(tester.getRect(find.byKey(box)), rectMoreOrLessEquals(shown));
    expect(tester.getSize(find.byKey(box)), field.size, reason: 'laid out in points');
  });

  testWidgets('one that does not scale is laid out at its size on the screen', (
    WidgetTester tester,
  ) async {
    final ViewerTester viewer = ViewerTester(
      tester,
      pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
        if (page == 0)
          const PdfPageWidget(
            rect: field,
            scalesWithPage: false,
            child: SizedBox(key: box),
          ),
      ],
    );
    await viewer.pump();
    await viewer.controller!.setScale(2);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(box)), field.size * 2);
    expect(
      tester.getRect(find.byKey(box)),
      rectMoreOrLessEquals(viewportOf(viewer).toViewport(0, field)),
    );
  });

  testWidgets('follows the page in the frame that moves it', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, pageWidgets: boxOnFirstPage);
    await viewer.pump();
    final TestGesture finger = await tester.startGesture(const Offset(200, 500));
    for (int step = 0; step < 5; step++) {
      await finger.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(tester.getRect(find.byKey(box)), viewportOf(viewer).toViewport(0, field));
    }
    await finger.up();
    // A fling, frame by frame.
    await tester.flingFrom(const Offset(200, 500), const Offset(0, -60), 1500);
    for (int frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byKey(box).evaluate().isEmpty) break;
      expect(tester.getRect(find.byKey(box)), viewportOf(viewer).toViewport(0, field));
    }
    await tester.pumpAndSettle();
  });

  for (final (String name, PdfViewSettings settings) in <(String, PdfViewSettings)>[
    ('pages side by side', PdfViewSettings(swipeHorizontal: true, pageFling: false)),
    ('one page at a time', PdfViewSettings(swipeHorizontal: true, pageFling: true)),
    ('right to left', PdfViewSettings(swipeHorizontal: true, rtl: true)),
    ('two pages', PdfViewSettings(pageMode: PdfPageMode.double, rtl: true)),
  ]) {
    testWidgets('sits on its page with $name', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
          PdfPageWidget(
            rect: field,
            child: SizedBox(key: ValueKey<String>('widget on $page')),
          ),
        ],
      );
      await viewer.pump(settings: settings);
      await viewer.controller!.setPage(1);
      await tester.pumpAndSettle();
      final ViewportModel viewport = viewportOf(viewer);
      final ({int first, int last}) visible = viewport.visiblePages();
      for (int page = visible.first; page <= visible.last; page++) {
        expect(
          tester.getRect(find.byKey(ValueKey<String>('widget on $page'))),
          rectMoreOrLessEquals(viewport.toViewport(page, field)),
        );
      }
    });
  }

  group('input', () {
    Future<ViewerTester> pumpWith(WidgetTester tester, Widget child) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(texts: <int, String>{0: 'Hello brave world'}),
        pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
          if (page == 0) PdfPageWidget(rect: field, child: child),
        ],
      );
      await viewer.pump();
      return viewer;
    }

    testWidgets('a tap goes to the widget, not to the viewer', (WidgetTester tester) async {
      int taps = 0;
      final ViewerTester viewer = await pumpWith(
        tester,
        GestureDetector(
          onTap: () => taps++,
          child: const ColoredBox(key: box, color: Color(0x10000000)),
        ),
      );
      await tester.tap(find.byKey(box));
      await viewer.waitForDoubleTap();
      expect(taps, 1);
      expect(viewer.events, isNot(contains('tap')));
    });

    testWidgets('a drag or a pinch that starts on it moves the document', (
      WidgetTester tester,
    ) async {
      int taps = 0;
      final ViewerTester viewer = await pumpWith(
        tester,
        GestureDetector(
          onTap: () => taps++,
          child: const ColoredBox(key: box, color: Color(0x10000000)),
        ),
      );
      final Offset start = tester.getCenter(find.byKey(box));
      final TestGesture first = await tester.startGesture(start, pointer: 1);
      final TestGesture second = await tester.startGesture(start + const Offset(10, 0), pointer: 2);
      for (int step = 0; step < 10; step++) {
        await first.moveBy(const Offset(-6, 0));
        await second.moveBy(const Offset(6, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(await viewer.scale(), greaterThan(1));

      final double before = (await viewer.position()).dy;
      await tester.timedDrag(
        find.byKey(box),
        const Offset(0, -150),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect((await viewer.position()).dy, lessThan(before - 100));
      expect(taps, 0);
    });

    testWidgets('work in a list with an eager recognizer, too', (WidgetTester tester) async {
      int taps = 0;
      final ViewerTester viewer = ViewerTester(
        tester,
        pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
          if (page == 0)
            PdfPageWidget(
              rect: field,
              child: GestureDetector(
                onTap: () => taps++,
                child: const ColoredBox(key: box, color: Color(0x10000000)),
              ),
            ),
        ],
      );
      await viewer.pump(
        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
        wrap: (Widget viewer) => ListView(
          children: <Widget>[
            SizedBox(height: 400, child: viewer),
            const SizedBox(height: 2000),
          ],
        ),
      );
      await tester.tap(find.byKey(box));
      await viewer.waitForDoubleTap();
      expect(taps, 1);
      expect(viewer.events, isNot(contains('tap')));

      await tester.timedDrag(
        find.byKey(box),
        const Offset(0, -150),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect((await viewer.position()).dy, lessThan(-100));
      expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels, 0);
      expect(taps, 1);
    });

    testWidgets('a list around the viewer takes no finger of a pinch', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
          if (page == 0)
            const PdfPageWidget(
              rect: Rect.fromLTWH(20, 20, 360, 360),
              child: ColoredBox(key: box, color: Color(0x10000000)),
            ),
        ],
      );
      await viewer.pump(
        wrap: (Widget viewer) => ListView(
          children: <Widget>[
            SizedBox(height: 400, child: viewer),
            const SizedBox(height: 2000),
          ],
        ),
      );
      final Offset center = tester.getCenter(find.byKey(box));
      final TestGesture first = await tester.startGesture(center - const Offset(0, 20), pointer: 1);
      final TestGesture second = await tester.startGesture(
        center + const Offset(0, 20),
        pointer: 2,
      );
      for (int step = 0; step < 10; step++) {
        // The list adds up both fingers, so opposite moves would cancel out.
        await second.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(await viewer.scale(), greaterThan(2));
      expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels, 0);
    });

    testWidgets('a pinch across the list belongs to the widget that handles it', (
      WidgetTester tester,
    ) async {
      double scale = 1;
      final ViewerTester viewer = ViewerTester(
        tester,
        pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
          if (page == 0)
            PdfPageWidget(
              rect: const Rect.fromLTWH(20, 20, 360, 360),
              child: GestureDetector(
                onScaleUpdate: (ScaleUpdateDetails details) => scale = details.scale,
                child: const ColoredBox(key: box, color: Color(0x10000000)),
              ),
            ),
        ],
      );
      await viewer.pump(
        wrap: (Widget viewer) => ListView(
          children: <Widget>[
            SizedBox(height: 400, child: viewer),
            const SizedBox(height: 2000),
          ],
        ),
      );
      final Offset center = tester.getCenter(find.byKey(box));
      final TestGesture first = await tester.startGesture(center - const Offset(20, 0), pointer: 1);
      final TestGesture second = await tester.startGesture(
        center + const Offset(20, 0),
        pointer: 2,
      );
      for (int step = 0; step < 10; step++) {
        await second.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(scale, greaterThan(1.5));
      expect(await viewer.scale(), 1);
    });

    testWidgets('a pinch the widget handles is its own', (WidgetTester tester) async {
      double scale = 1;
      final ViewerTester viewer = await pumpWith(
        tester,
        GestureDetector(
          onScaleUpdate: (ScaleUpdateDetails details) => scale = details.scale,
          child: const ColoredBox(key: box, color: Color(0x10000000)),
        ),
      );
      final Offset center = tester.getCenter(find.byKey(box));
      final TestGesture first = await tester.startGesture(center - const Offset(5, 0), pointer: 1);
      final TestGesture second = await tester.startGesture(center + const Offset(5, 0), pointer: 2);
      for (int step = 0; step < 10; step++) {
        await first.moveBy(const Offset(-6, 0));
        await second.moveBy(const Offset(6, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(scale, greaterThan(2));
      expect(await viewer.scale(), 1);
    });

    testWidgets('a drag the widget handles is its own', (WidgetTester tester) async {
      double dragged = 0;
      final ViewerTester viewer = await pumpWith(
        tester,
        GestureDetector(
          onVerticalDragUpdate: (DragUpdateDetails details) => dragged += details.delta.dy,
          child: const ColoredBox(key: box, color: Color(0x10000000)),
        ),
      );
      await tester.timedDrag(
        find.byKey(box),
        const Offset(0, -100),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect(dragged, lessThan(-50));
      expect(await viewer.position(), Offset.zero);
    });

    testWidgets('a long press on it selects no text', (WidgetTester tester) async {
      final ViewerTester viewer = await pumpWith(
        tester,
        const ColoredBox(key: box, color: Color(0x10000000)),
      );
      final TestGesture finger = await tester.startGesture(tester.getCenter(find.byKey(box)));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await finger.up();
      await tester.pumpAndSettle();
      expect(await viewer.controller!.getSelectedText(), isNull);
    });

    testWidgets('a mouse drag that starts on it does not select text', (WidgetTester tester) async {
      final ViewerTester viewer = await pumpWith(
        tester,
        const ColoredBox(key: box, color: Color(0x10000000)),
      );
      final Offset start = tester.getCenter(find.byKey(box));
      await viewer.mouseDrag(start, charCenter(0));
      expect(await viewer.controller!.getSelectedText(), isNull);
    });

    testWidgets('takes text and the keyboard, which the viewer leaves alone', (
      WidgetTester tester,
    ) async {
      final TextEditingController text = TextEditingController();
      final FocusNode focus = FocusNode();
      addTearDown(text.dispose);
      addTearDown(focus.dispose);
      final ViewerTester viewer = await pumpWith(
        tester,
        EditableText(
          controller: text,
          focusNode: focus,
          style: const TextStyle(fontSize: 12),
          cursorColor: const Color(0xFF000000),
          backgroundCursorColor: const Color(0xFF808080),
        ),
      );
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await tester.enterText(find.byType(EditableText), 'Ada');
      expect(text.text, 'Ada');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(await viewer.position(), Offset.zero);
    });

    testWidgets('its state survives zooming and a small scroll', (WidgetTester tester) async {
      final ViewerTester viewer = await pumpWith(tester, const _Counter(key: box));
      await tester.tap(find.byKey(box));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
      await viewer.controller!.setScale(2.5);
      await tester.pumpAndSettle();
      await viewer.controller!.setPosition(const Offset(0, -300));
      await tester.pumpAndSettle();
      await viewer.controller!.setScale(1);
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);
    });
  });

  for (final (String name, PdfViewSettings settings) in <(String, PdfViewSettings)>[
    ('pages below each other', PdfViewSettings()),
    ('one page at a time', PdfViewSettings(swipeHorizontal: true, fitPolicy: FitPolicy.WIDTH)),
    ('two pages', PdfViewSettings(pageMode: PdfPageMode.double)),
  ]) {
    for (final double zoom in <double>[1, 2.5]) {
      testWidgets('a text field stays above the keyboard with $name at zoom $zoom', (
        WidgetTester tester,
      ) async {
        const Rect lowField = Rect.fromLTWH(150, 550, 80, 30);
        const double keyboard = 300;
        final TextEditingController text = TextEditingController();
        final FocusNode focus = FocusNode();
        addTearDown(text.dispose);
        addTearDown(focus.dispose);
        final ViewerTester viewer = ViewerTester(
          tester,
          engine: FakeEngine(pageSizes: List<Size>.filled(6, const Size(400, 600))),
          pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
            if (page == 3)
              PdfPageWidget(
                rect: lowField,
                child: EditableText(
                  controller: text,
                  focusNode: focus,
                  style: const TextStyle(fontSize: 12),
                  cursorColor: const Color(0xFF000000),
                  backgroundCursorColor: const Color(0xFF808080),
                ),
              ),
          ],
        );
        await viewer.pump(
          settings: settings,
          wrap: (Widget viewer) => Builder(
            builder: (BuildContext context) =>
                Padding(padding: MediaQuery.viewInsetsOf(context), child: viewer),
          ),
        );
        await viewer.controller!.setScale(zoom);
        await viewer.controller!.setPage(3);
        final ViewportModel viewport = viewportOf(viewer);
        // As low in the view as the field gets.
        viewport.scrollTo(
          viewport.offset +
              Offset(
                viewport.toViewport(3, lowField).center.dx - 200,
                viewport.toViewport(3, lowField).bottom - 600,
              ),
        );
        await tester.pumpAndSettle();
        final Finder field = find.byType(EditableText);
        expect(tester.getRect(field).bottom, greaterThan(600 - keyboard));

        await tester.tap(field);
        await tester.pump();
        for (double height = 0; height <= keyboard; height += 50) {
          tester.view.viewInsets = FakeViewPadding(bottom: height);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isTrue);
        final Rect shown = tester.getRect(field);
        expect(shown.top, greaterThanOrEqualTo(0));
        expect(shown.bottom, lessThanOrEqualTo(600 - keyboard));
        expect(shown.left, lessThan(400));
        expect(shown.right, greaterThan(0));
        expect(await viewer.scale(), zoom);
      });
    }
  }

  testWidgets('a new builder replaces the widgets', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, pageWidgets: boxOnFirstPage);
    await viewer.pump();
    viewer.controller!.updateCallbacks(
      PdfViewCallbacks(
        pageWidgetsBuilder: (BuildContext context, int page) => <PdfPageWidget>[
          if (page == 0)
            const PdfPageWidget(
              rect: Rect.fromLTWH(0, 0, 50, 20),
              child: SizedBox(key: Key('new')),
            ),
        ],
      ),
    );
    await tester.pump();
    expect(find.byKey(box), findsNothing);
    expect(tester.getRect(find.byKey(const Key('new'))), const Rect.fromLTWH(0, 0, 50, 20));
  });

  testWidgets('assistive technology reads them after the text of their page', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(
        pageSizes: List<Size>.filled(3, const Size(400, 250)),
        texts: <int, String>{0: 'First page', 1: 'Second page'},
      ),
      pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
        if (page < 2) ...<PdfPageWidget>[
          PdfPageWidget(
            rect: const Rect.fromLTWH(20, 150, 100, 30),
            child: Semantics(button: true, label: 'Lower ${page + 1}', child: const SizedBox()),
          ),
          PdfPageWidget(
            rect: const Rect.fromLTWH(20, 20, 100, 30),
            child: Semantics(button: true, label: 'Upper ${page + 1}', child: const SizedBox()),
          ),
        ],
      ],
    );
    await viewer.pump();
    expect(
      tester.semantics.simulatedAccessibilityTraversal(),
      containsAllInOrder(<Matcher>[
        isSemantics(label: 'First page'),
        isSemantics(label: 'Upper 1'),
        isSemantics(label: 'Lower 1'),
        isSemantics(label: 'Second page'),
        isSemantics(label: 'Upper 2'),
        isSemantics(label: 'Lower 2'),
      ]),
    );
    handle.dispose();
  });

  testWidgets('pages without widgets cost nothing in a fast scroll through 1000 pages', (
    WidgetTester tester,
  ) async {
    const int pageCount = 1000;
    Future<(Duration, int)> scrollThrough(PdfPageWidgetsBuilder? builder) async {
      int calls = 0;
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(pageSizes: List<Size>.filled(pageCount, const Size(400, 600))),
        pageWidgets: builder == null
            ? null
            : (BuildContext context, int page) {
                calls++;
                return builder(context, page);
              },
      );
      await viewer.pump(
        wrap: (Widget viewer) => KeyedSubtree(key: UniqueKey(), child: viewer),
      );
      final Stopwatch watch = Stopwatch()..start();
      // Two pages a frame: 7000 points a second.
      for (double y = 0; y < (pageCount - 1) * 608; y += 2 * 608) {
        await viewer.controller!.setPosition(Offset(0, -y));
        await tester.pump(const Duration(milliseconds: 16));
      }
      watch.stop();
      expect(await viewer.page(), greaterThan(pageCount - 3));
      return (watch.elapsed, calls);
    }

    final (Duration without, _) = await scrollThrough(null);
    final (Duration empty, int calls) = await scrollThrough(
      (BuildContext context, int page) => const <PdfPageWidget>[],
    );
    final (Duration withOne, _) = await scrollThrough(
      (BuildContext context, int page) => <PdfPageWidget>[
        if (page == 500)
          const PdfPageWidget(
            rect: field,
            child: ColoredBox(key: box, color: Color(0x10000000)),
          ),
      ],
    );
    debugPrint(
      'Scrolling through $pageCount pages: ${without.inMilliseconds} ms without a builder, '
      '${empty.inMilliseconds} ms with one that returns nothing ($calls calls), '
      '${withOne.inMilliseconds} ms with a widget on one page.',
    );
    // Each frame builds the five pages around the screen once, no more.
    expect(calls, lessThanOrEqualTo(pageCount ~/ 2 * 5 + 5));
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => _count++),
    child: Text('$_count', style: const TextStyle(fontSize: 10)),
  );
}
