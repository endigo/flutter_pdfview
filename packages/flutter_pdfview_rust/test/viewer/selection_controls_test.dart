import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/viewer/selection_controls.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

void main() {
  final Finder handles = find.descendant(
    of: find.byType(SelectionControls),
    matching: find.byWidgetPredicate(
      (Widget widget) => widget is CustomPaint && widget.painter != null,
    ),
  );

  Future<ViewerTester> pump(WidgetTester tester, {PdfViewSettings? settings}) async {
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(texts: <int, String>{0: 'Hello brave world\nsecond line', 1: 'Next page'}),
    );
    await viewer.pump(settings: settings);
    return viewer;
  }

  Future<void> longPress(WidgetTester tester, Offset position) async {
    final TestGesture finger = await tester.startGesture(position);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
  }

  Future<void> rightClick(WidgetTester tester, Offset position) async {
    await tester.tapAt(position, kind: ui.PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
  }

  List<String> recordClipboard(WidgetTester tester) {
    final List<String> copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map<Object?, Object?>)['text']! as String);
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    return copied;
  }

  group('touch', () {
    testWidgets('a long press shows handles and a menu that copies', (WidgetTester tester) async {
      final List<String> copied = recordClipboard(tester);
      final ViewerTester viewer = await pump(tester);
      expect(handles, findsNothing);
      await longPress(tester, charCenter(8));
      expect(handles, findsNWidgets(2));
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(copied, <String>['brave']);
      expect(handles, findsNothing);
      expect(find.text('Copy'), findsNothing);
      expect(await viewer.controller!.getSelectedText(), isNull);
    });

    testWidgets('select all keeps the handles', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(tester);
      await longPress(tester, charCenter(8));
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(await viewer.controller!.getSelectedText(), contains('Next page'));
      expect(handles, findsOneWidget, reason: 'the other end is on the last page');
    });

    testWidgets('the handles change the selection', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(tester);
      await longPress(tester, charCenter(8));

      final TestGesture end = await tester.startGesture(tester.getCenter(handles.last));
      await tester.pump();
      expect(find.text('Copy'), findsNothing, reason: 'the menu would be in the way');
      await end.moveBy(const Offset(6 * charWidth, 0));
      await tester.pump();
      expect(await viewer.controller!.getSelectedText(), 'brave world');
      await end.up();
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);

      final TestGesture start = await tester.startGesture(tester.getCenter(handles.first));
      await start.moveBy(const Offset(-6 * charWidth, 0));
      await start.up();
      await tester.pumpAndSettle();
      expect(await viewer.controller!.getSelectedText(), 'Hello brave world');
      expect(await viewer.position(), Offset.zero);
    });

    testWidgets('a handle can pass the other, but never selects nothing', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = await pump(tester);
      await longPress(tester, charCenter(8));
      final TestGesture finger = await tester.startGesture(tester.getCenter(handles.last));
      await finger.moveBy(const Offset(-5 * charWidth, 0));
      await tester.pump();
      expect(await viewer.controller!.getSelectedText(), isNotNull);
      await finger.moveBy(const Offset(-6 * charWidth, 0));
      await tester.pump();
      expect((await viewer.controller!.getSelectedText())!.trim(), 'Hello');
      await finger.up();
      await tester.pumpAndSettle();
      expect(handles, findsNWidgets(2));
    });

    testWidgets('a tap elsewhere ends it', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(tester);
      await longPress(tester, charCenter(8));
      await tester.tapAt(const Offset(300, 500));
      await viewer.waitForDoubleTap();
      await tester.pumpAndSettle();
      expect(handles, findsNothing);
      expect(find.text('Copy'), findsNothing);
    });

    testWidgets('the menu cannot copy when copying is off', (WidgetTester tester) async {
      await pump(tester, settings: PdfViewSettings(enableCopy: false));
      await longPress(tester, charCenter(8));
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Select all'), findsOneWidget);
    });

    testWidgets('nothing appears when selecting is off', (WidgetTester tester) async {
      await pump(tester, settings: PdfViewSettings(enableTextSelection: false));
      await longPress(tester, charCenter(8));
      expect(handles, findsNothing);
      expect(find.text('Select all'), findsNothing);
    });
  });

  group('selection actions', () {
    // Short titles: in tests every letter is as wide as the font is large.
    PdfViewSettings withActions(List<String> titles, {bool enableCopy = true}) =>
        PdfViewSettings(selectionActions: titles, enableCopy: enableCopy);

    testWidgets('follow Copy and Select all, and report the selection', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = await pump(tester, settings: withActions(<String>['Mark']));
      await longPress(tester, charCenter(8));
      final List<double> lefts = <double>[
        for (final String label in <String>['Copy', 'Select all', 'Mark'])
          tester.getTopLeft(find.text(label)).dx,
      ];
      expect(lefts, orderedEquals(<double>[...lefts]..sort()));
      await tester.tap(find.text('Mark'));
      await tester.pumpAndSettle();
      expect(viewer.selectionActions, hasLength(1));
      final (int index, String title, PdfSelection selection) = viewer.selectionActions.single;
      expect((index, title), (0, 'Mark'));
      expect(selection.text, 'brave');
      expect(selection.areas.single.pageIndex, 0);
      expect(selection.areas.single.rects.single.left, closeTo(20 + 6 * charWidth, 0.01));
      expect(handles, findsNothing, reason: 'as after Copy');
    });

    testWidgets('get what was selected when chosen, and leave a newer selection', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = await pump(tester, settings: withActions(<String>['Mark']));
      await longPress(tester, charCenter(8));
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();

      final Completer<void> reading = viewer.engine.textGate = Completer<void>();
      await tester.tap(find.text('Mark'));
      await tester.pump();
      await longPress(tester, charCenter(1));
      expect(viewer.selectionActions, isEmpty);
      reading.complete();
      await tester.pumpAndSettle();

      final PdfSelection selection = viewer.selectionActions.single.$3;
      expect(selection.text, 'Hello brave world\nsecond line\nNext page\n');
      expect(selection.areas.map((PdfTextArea area) => area.pageIndex), <int>[0, 1]);
      expect(await viewer.controller!.getSelectedText(), 'Hello');
    });

    testWidgets('get nothing once selecting is turned off', (WidgetTester tester) async {
      final PdfViewSettings settings = withActions(<String>['Mark']);
      final ViewerTester viewer = await pump(tester, settings: settings);
      await longPress(tester, charCenter(8));
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      final Completer<void> reading = viewer.engine.textGate = Completer<void>();
      await tester.tap(find.text('Mark'));
      await viewer.controller!.updateSettings(<String, dynamic>{'enableTextSelection': false});
      reading.complete();
      await tester.pumpAndSettle();
      expect(viewer.selectionActions, isEmpty);
    });

    testWidgets('leave a newer selection of the same text', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(tester, settings: withActions(<String>['Mark']));
      Future<void> selectAll() async {
        await longPress(tester, charCenter(8));
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
      }

      await selectAll();
      final Completer<void> reading = viewer.engine.textGate = Completer<void>();
      await tester.tap(find.text('Mark'));
      await selectAll();
      reading.complete();
      await tester.pumpAndSettle();
      expect(viewer.selectionActions, hasLength(1));
      expect(await viewer.controller!.getSelectedText(), isNotNull);
    });

    testWidgets('still show when copying is off, without Copy', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(
        tester,
        settings: withActions(<String>['Mark', 'Def'], enableCopy: false),
      );
      await longPress(tester, charCenter(8));
      expect(find.text('Copy'), findsNothing);
      await tester.tap(find.text('Def'));
      await tester.pumpAndSettle();
      expect(viewer.selectionActions.single.$1, 1);
      expect(viewer.selectionActions.single.$3.text, 'brave');
    });

    testWidgets('change while the document is open', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(tester, settings: withActions(<String>['Old']));
      await viewer.controller!.updateSettings(
        PdfViewSettings(selectionActions: <String>['Old']).updatesMap(withActions(<String>['New'])),
      );
      await longPress(tester, charCenter(8));
      expect(find.text('Old'), findsNothing);
      expect(find.text('New'), findsOneWidget);
    });

    testWidgets('do not show without selected text', (WidgetTester tester) async {
      await pump(tester, settings: withActions(<String>['Mark']));
      await rightClick(tester, const Offset(200, 400));
      expect(find.text('Select all'), findsOneWidget);
      expect(find.text('Mark'), findsNothing);
    }, skip: kIsWeb);

    testWidgets('long titles and many actions fit a small phone', (WidgetTester tester) async {
      final List<String> titles = <String>[
        'Highlight',
        'Look up in the dictionary of the app',
        for (int i = 1; i <= 8; i++) 'Action $i',
      ];
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(texts: <int, String>{0: 'Hello brave world'}),
      );
      const Rect phone = Rect.fromLTWH(0, 0, 320, 480);
      await viewer.pump(
        settings: withActions(titles),
        wrap: (Widget viewer) => Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(size: phone.size, child: viewer),
        ),
      );
      // The pages are fitted to the width of the phone.
      await longPress(tester, charCenter(8) * (phone.width / ViewerTester.viewSize.width));
      final Finder more = find.text('\u22EF');
      expect(more, findsOneWidget);
      final Finder labels = find.descendant(
        of: find.byType(SelectionControls),
        matching: find.byType(Text),
      );
      expect(labels, findsAtLeast(2));
      for (final Element label in labels.evaluate()) {
        final Rect shown = tester.getRect(find.byElementPredicate((Element e) => e == label));
        expect(phone.contains(shown.topLeft) && phone.contains(shown.bottomRight), isTrue);
      }

      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      await tester.scrollUntilVisible(find.text('Action 8'), 40);
      await tester.tap(find.text('Action 8'));
      await tester.pumpAndSettle();
      expect(viewer.selectionActions.single.$1, titles.indexOf('Action 8'));
    });

    testWidgets('the keyboard reaches them in the right-click menu', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(
        tester,
        settings: withActions(<String>['Mark', 'Def']),
      );
      await rightClick(tester, charCenter(8));
      for (int i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(viewer.selectionActions.single.$1, 0, reason: 'Copy, Select all, then Mark');
      expect(find.text('Mark'), findsNothing);
      expect(await viewer.controller!.getSelectedText(), 'brave', reason: 'as desktops do');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect((await viewer.position()).dy, lessThan(0), reason: 'the viewer has the keyboard');
    }, skip: kIsWeb);

    testWidgets('the wheel scrolls a long right-click menu', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(
        tester,
        settings: withActions(<String>[for (int i = 0; i < 30; i++) 'Act $i']),
      );
      await rightClick(tester, charCenter(8));
      final double before = tester.getTopLeft(find.text('Act 5')).dy;
      await viewer.scroll(const Offset(0, 100), at: tester.getCenter(find.text('Act 5')));
      expect(tester.getTopLeft(find.text('Act 5')).dy, before - 100);
      expect(await viewer.position(), Offset.zero);
    }, skip: kIsWeb);

    testWidgets('the keyboard reaches them in the touch menu', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(texts: <int, String>{0: 'Hello brave world'}),
      );
      // The app's shortcuts move the focus with tab.
      await viewer.pump(
        settings: withActions(<String>['Mark']),
        wrap: (Widget viewer) => WidgetsApp(
          color: const Color(0xFF3390FF),
          builder: (BuildContext context, Widget? child) => viewer,
        ),
      );
      await longPress(tester, charCenter(8));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      for (int i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(viewer.selectionActions.single.$1, 0);
    });

    testWidgets('screen readers can press them', (WidgetTester tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      final ViewerTester viewer = await pump(tester, settings: withActions(<String>['Mark']));
      await longPress(tester, charCenter(8));
      expect(
        tester.getSemantics(find.bySemanticsLabel('Mark')),
        isSemantics(isButton: true, hasTapAction: true),
      );
      tester.semantics.tap(find.semantics.byLabel('Mark'));
      await tester.pumpAndSettle();
      expect(viewer.selectionActions.single.$3.text, 'brave');
      semantics.dispose();
    });
  });

  group('right click', () {
    testWidgets('selects the word and offers to copy it', (WidgetTester tester) async {
      final List<String> copied = recordClipboard(tester);
      final ViewerTester viewer = await pump(tester);
      await rightClick(tester, charCenter(8));
      expect(handles, findsNothing);
      await tester.tap(find.text('Copy'), kind: ui.PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(copied, <String>['brave']);
      expect(find.text('Copy'), findsNothing);
      expect(await viewer.controller!.getSelectedText(), 'brave', reason: 'as desktops do');
    }, skip: kIsWeb);

    testWidgets('the shortcut to copy works while the menu is open', (WidgetTester tester) async {
      final List<String> copied = recordClipboard(tester);
      await pump(tester);
      await rightClick(tester, charCenter(8));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(copied, <String>['brave']);
      expect(find.text('Copy'), findsNothing);
    }, skip: kIsWeb);

    testWidgets('keeps a selection it lands on', (WidgetTester tester) async {
      final ViewerTester viewer = await pump(tester);
      await viewer.mouseDrag(
        charCenter(0) - const Offset(3, 0),
        charCenter(10) + const Offset(3, 0),
      );
      await rightClick(tester, charCenter(8));
      expect(await viewer.controller!.getSelectedText(), 'Hello brave');
    }, skip: kIsWeb);

    testWidgets('the menu closes with escape, a click or the wheel', (WidgetTester tester) async {
      await pump(tester);
      final List<Future<void> Function()> ways = <Future<void> Function()>[
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.tapAt(const Offset(300, 500), kind: ui.PointerDeviceKind.mouse),
        () => tester.sendEventToBinding(
          const PointerScrollEvent(position: Offset(200, 300), scrollDelta: Offset(0, 40)),
        ),
      ];
      for (final Future<void> Function() close in ways) {
        await rightClick(tester, const Offset(200, 400));
        expect(find.text('Select all'), findsOneWidget);
        await close();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(find.text('Select all'), findsNothing);
      }
    }, skip: kIsWeb);

    testWidgets('leaves the menu to the browser', (WidgetTester tester) async {
      await pump(tester);
      await rightClick(tester, charCenter(8));
      expect(find.text('Select all'), findsNothing);
    }, skip: !kIsWeb);
  });
}
