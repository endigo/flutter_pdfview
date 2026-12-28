import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

void main() {
  testWidgets('a covered route releases prefetch but restores the same frame', (tester) async {
    final viewer = ViewerTester(tester);
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await viewer.pump(
      wrap: (child) => ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (_, enabled, child) => TickerMode(enabled: enabled, child: child!),
        child: child,
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(viewer.decoder.alive, 2);
    active.value = false;
    await tester.pump();
    expect(viewer.decoder.alive, 1);
    expect(viewer.decoder.images.first.debugDisposed, isFalse);
    active.value = true;
    await tester.pumpAndSettle();
    expect(viewer.engine.document.tasks, hasLength(2));
    expect(viewer.engine.document.closed, isFalse);
  });

  testWidgets('a hidden app cancels pending preparation and can prepare again', (tester) async {
    final viewer = ViewerTester(tester);
    await viewer.pump();
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(milliseconds: 250));
    expect(viewer.engine.document.tasks, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await viewer.controller!.setPage(2);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 250));
    expect(viewer.engine.document.tasks.last.request.background, isTrue);
    expect(viewer.engine.document.tasks.last.request.pageIndex, 3);
  });

  testWidgets('disposing closes the document and frees every image', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(devicePixelRatio: 2);
    expect(viewer.decoder.alive, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    expect(viewer.engine.document.closed, isTrue);
    expect(viewer.decoder.alive, 0);
  });

  testWidgets('disposing during the load closes the late document', (WidgetTester tester) async {
    final FakeEngine engine = FakeEngine()..openGate = Completer<void>();
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    await viewer.pump();
    await tester.pumpWidget(const SizedBox());
    expect(engine.documents, isEmpty);
    engine.openGate!.complete();
    await tester.pumpAndSettle();
    expect(engine.document.closed, isTrue);
    expect(viewer.events, <String>['created']);
  });

  testWidgets('disposing during a render reports nothing more', (WidgetTester tester) async {
    final FakeEngine engine = FakeEngine()..renderGate = Completer<void>();
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    await viewer.pump();
    final int reported = viewer.events.length;
    expect(engine.document.tasks, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(engine.document.tasks.every((FakeRenderTask task) => task.cancelled), isTrue);
    engine.renderGate!.complete();
    await tester.pumpAndSettle();
    expect(viewer.events, hasLength(reported));
    expect(viewer.decoder.images, isEmpty);
  });

  testWidgets('disposing while an image decodes frees it', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    final Completer<void> gate = viewer.decoder.gate = Completer<void>();
    await viewer.pump();
    await tester.pumpWidget(const SizedBox());
    gate.complete();
    await tester.pumpAndSettle();
    expect(viewer.decoder.images, isNotEmpty);
    expect(viewer.decoder.alive, 0);
  });

  testWidgets('disposing during a fling, a zoom and a search is safe', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(texts: {0: 'abc'}));
    await viewer.pump();
    final Future<Object?> search = viewer.controller!.searchText('abc');
    await tester.fling(find.byType(CustomPaint).first, const Offset(0, -200), 2000);
    await tester.pump(const Duration(milliseconds: 16));
    await viewer.controller!.setScale(2);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(await search, isA<List<Object?>>());
    expect(viewer.engine.document.closed, isTrue);
  });

  testWidgets('the controller is inert after the view is gone', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    final int reported = viewer.events.length;
    await tester.pumpWidget(const SizedBox());
    final controller = viewer.controller!;
    expect(await controller.setPage(1), isFalse);
    expect(await controller.setPosition(Offset.zero), isFalse);
    expect(await controller.setScale(2), isFalse);
    expect(await controller.setZoomLimits(1, 2, 3), isFalse);
    expect(await controller.unlock('x'), isFalse);
    expect(await controller.reload(), isFalse);
    expect(await controller.searchText('x'), isEmpty);
    expect(await controller.nextMatch(), isNull);
    expect(await controller.getSelectedText(), isNull);
    await controller.clearSearch();
    await controller.clearSelection();
    await controller.updateSettings(<String, dynamic>{'colorMode': 'dark', 'password': 'x'});
    controller.dispose();
    await tester.pumpAndSettle();
    expect(viewer.events, hasLength(reported));
  });

  testWidgets('a disposed controller stops the callbacks', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    final int reported = viewer.events.length;
    viewer.controller!
      ..dispose()
      ..updateCallbacks(viewer.callbacks);
    await viewer.scroll(const Offset(0, 2000));
    expect(viewer.events, hasLength(reported));
    expect(viewer.draws, isEmpty);
  });
}
