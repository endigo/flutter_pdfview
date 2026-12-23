import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

const List<LogicalKeyboardKey> control = <LogicalKeyboardKey>[LogicalKeyboardKey.controlLeft];
const List<LogicalKeyboardKey> meta = <LogicalKeyboardKey>[LogicalKeyboardKey.metaLeft];

void main() {
  testWidgets('leaves the focus to a field that opens later', (WidgetTester tester) async {
    final FocusNode field = FocusNode();
    addTearDown(field.dispose);
    final ValueNotifier<bool> searching = ValueNotifier<bool>(false);
    addTearDown(searching.dispose);
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(
      wrap: (Widget child) => Column(
        children: <Widget>[
          ValueListenableBuilder<bool>(
            valueListenable: searching,
            builder: (_, bool open, _) => open
                ? Focus(focusNode: field, autofocus: true, child: const SizedBox(height: 40))
                : const SizedBox(height: 40),
          ),
          Expanded(child: child),
        ],
      ),
    );
    searching.value = true;
    await tester.pumpAndSettle();
    expect(field.hasPrimaryFocus, isTrue);
  });

  testWidgets('navigates a vertical document', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    await viewer.press(LogicalKeyboardKey.arrowDown);
    expect(await viewer.position(), const Offset(0, -50));
    await viewer.press(LogicalKeyboardKey.arrowUp);
    expect(await viewer.position(), Offset.zero);
    await viewer.press(LogicalKeyboardKey.pageDown);
    expect(await viewer.position(), const Offset(0, -540));
    await viewer.press(LogicalKeyboardKey.space);
    expect(await viewer.position(), const Offset(0, -1080));
    await viewer.press(
      LogicalKeyboardKey.space,
      holding: const <LogicalKeyboardKey>[LogicalKeyboardKey.shiftLeft],
    );
    await viewer.press(LogicalKeyboardKey.pageUp);
    expect(await viewer.position(), Offset.zero);
    await viewer.press(LogicalKeyboardKey.end);
    expect(await viewer.page(), 4);
    await viewer.press(LogicalKeyboardKey.home);
    expect(await viewer.position(), Offset.zero);
  });

  testWidgets('turns pages that are side by side', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(swipeHorizontal: true));
    await viewer.press(LogicalKeyboardKey.arrowRight);
    expect(await viewer.page(), 1);
    await viewer.press(LogicalKeyboardKey.pageDown);
    expect(await viewer.page(), 2);
    await viewer.press(LogicalKeyboardKey.arrowLeft);
    expect(await viewer.page(), 1);
    await viewer.press(LogicalKeyboardKey.end);
    expect(await viewer.page(), 4);
  });

  testWidgets('zooms with ctrl, or cmd on macOS', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    await viewer.press(LogicalKeyboardKey.equal, holding: control);
    expect(await viewer.scale(), closeTo(1.25, 1e-9));
    await viewer.press(LogicalKeyboardKey.numpadAdd, holding: control);
    await viewer.press(LogicalKeyboardKey.minus, holding: control);
    expect(await viewer.scale(), closeTo(1.25, 1e-9));
    await viewer.press(LogicalKeyboardKey.digit0, holding: control);
    expect(await viewer.scale(), 1);
    await viewer.press(LogicalKeyboardKey.equal, holding: meta);
    expect(await viewer.scale(), 1);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await viewer.press(LogicalKeyboardKey.equal, holding: meta);
    debugDefaultTargetPlatformOverride = null;
    expect(await viewer.scale(), closeTo(1.25, 1e-9));
  });

  testWidgets('selects all and copies', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(
        pageSizes: List<Size>.filled(3, const Size(400, 600)),
        texts: <int, String>{0: 'one', 1: 'two', 2: 'three'},
      ),
    );
    final List<String> copied = viewer.recordClipboard();
    await viewer.pump();
    await viewer.press(LogicalKeyboardKey.keyC, holding: control);
    expect(copied, isEmpty);
    await viewer.press(LogicalKeyboardKey.keyA, holding: control);
    expect(viewer.events.last, 'selection one\ntwo\nthree');
    await viewer.press(LogicalKeyboardKey.keyC, holding: control);
    expect(copied, <String>['one\ntwo\nthree']);
  });

  testWidgets('select all highlights pages that scroll into view later', (
    WidgetTester tester,
  ) async {
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(
        pageSizes: List<Size>.filled(50, const Size(400, 600)),
        texts: <int, String>{for (int i = 0; i < 50; i++) i: 'page'},
      ),
    );
    await viewer.pump();
    await viewer.press(LogicalKeyboardKey.keyA, holding: control);
    await viewer.controller!.setPage(40);
    await tester.pumpAndSettle();
    expect(
      find.byType(CustomPaint).first,
      paints
        ..rect()
        ..rect(rect: const Rect.fromLTWH(20, 20, 40, 12), color: const Color(0x553390FF)),
    );
  });

  testWidgets('enableCopy: false keeps the selection off the clipboard', (
    WidgetTester tester,
  ) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(texts: {0: 'secret'}));
    final List<String> copied = viewer.recordClipboard();
    await viewer.pump(settings: PdfViewSettings(enableCopy: false));
    await viewer.press(LogicalKeyboardKey.keyA, holding: control);
    expect(await viewer.controller!.getSelectedText(), contains('secret'));
    await viewer.press(LogicalKeyboardKey.keyC, holding: control);
    expect(copied, isEmpty);
    await viewer.controller!.updateSettings(<String, dynamic>{'enableCopy': true});
    await viewer.press(LogicalKeyboardKey.keyC, holding: control);
    expect(copied, hasLength(1));
  });

  testWidgets('enableCopy: false stops a copy that waits for text', (WidgetTester tester) async {
    final FakeEngine engine = FakeEngine(
      pageSizes: List<Size>.filled(50, const Size(400, 600)),
      texts: <int, String>{for (int i = 0; i < 50; i++) i: 'secret'},
    );
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    final List<String> copied = viewer.recordClipboard();
    await viewer.pump();
    await viewer.press(LogicalKeyboardKey.keyA, holding: control);
    for (final bool allowed in <bool>[false, true]) {
      await viewer.controller!.updateSettings(<String, dynamic>{'enableCopy': true});
      engine.textGate = Completer<void>();
      await viewer.press(LogicalKeyboardKey.keyC, holding: control);
      expect(copied, isEmpty);
      await viewer.controller!.updateSettings(<String, dynamic>{'enableCopy': allowed});
      engine.textGate!.complete();
      await tester.pumpAndSettle();
      expect(copied, hasLength(allowed ? 1 : 0));
    }
  });

  testWidgets('enableSwipe: false leaves the navigation keys alone', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(enableSwipe: false));
    await viewer.press(LogicalKeyboardKey.pageDown);
    await viewer.press(LogicalKeyboardKey.end);
    expect(await viewer.position(), Offset.zero);
  });

  testWidgets('reduced motion jumps', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(disableAnimations: true);
    await viewer.focus();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    expect(await viewer.position(), const Offset(0, -540));
    await viewer.controller!.setPage(3, withAnimation: true);
    expect(await viewer.page(), 3);
    await tester.pumpAndSettle();
  });
}
