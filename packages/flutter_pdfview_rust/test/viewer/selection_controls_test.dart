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
