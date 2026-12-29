import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

void main() {
  testWidgets('reports page, render and load in the order of iOS', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    expect(viewer.events, <String>['created', 'page 0/5', 'render 5', 'load 5']);
    expect(viewer.draws, isEmpty);
    expect(await viewer.controller!.getPageCount(), 5);
    expect(await viewer.controller!.getCurrentPageSize(), const Size(400, 600));
  });

  testWidgets('starts the default page before the next frame and draws it once', (
    WidgetTester tester,
  ) async {
    final FakeEngine engine = FakeEngine()
      ..openGate = Completer<void>()
      ..renderGate = Completer<void>();
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    await viewer.pump(settings: PdfViewSettings(defaultPage: 2));
    engine.openGate!.complete();
    await tester.idle();
    expect(viewer.events, <String>['created']);
    final FakeRenderTask first = engine.document.tasks.single;
    expect(first.request.pageIndex, 2);
    expect((first.request.width, first.request.height), (400, 600));

    await tester.pump();
    expect(viewer.events, <String>['created', 'page 2/5', 'render 5', 'load 5']);
    engine.renderGate!.complete();
    await tester.pumpAndSettle();
    expect(engine.document.tasks, <FakeRenderTask>[first]);
    expect(first.cancelled, isFalse);
  });

  testWidgets('reports a fast page failure after the loading callbacks', (
    WidgetTester tester,
  ) async {
    final FakeEngine engine = FakeEngine()
      ..openGate = Completer<void>()
      ..brokenPages.add(0);
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    await viewer.pump();
    engine.openGate!.complete();
    await tester.idle();
    expect(viewer.events, <String>['created']);
    await tester.pumpAndSettle();
    expect(viewer.events.take(4), <String>['created', 'page 0/5', 'render 5', 'load 5']);
    expect(viewer.events.last, startsWith('pageError 0'));
  });

  testWidgets('a page restored in onRender does not wait for the first page', (
    WidgetTester tester,
  ) async {
    final FakeEngine engine = FakeEngine()
      ..openGate = Completer<void>()
      ..renderGate = Completer<void>();
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    viewer.onRender = () => unawaited(viewer.controller!.setPage(2));
    await viewer.pump();
    engine.openGate!.complete();
    await tester.idle();
    await tester.pump();
    await tester.pump();
    final List<FakeRenderTask> tasks = engine.document.tasks;
    expect(tasks.map((FakeRenderTask task) => task.request.pageIndex), <int>[0, 2]);
    expect(tasks.first.cancelled, isTrue);
    engine.renderGate!.complete();
    await tester.pumpAndSettle();
    expect(viewer.decoder.alive, 1);
  });

  testWidgets('reloading in onLoadComplete opens an unreadable document again', (
    WidgetTester tester,
  ) async {
    final FakeEngine engine = FakeEngine()
      ..openGate = Completer<void>()
      ..brokenPages.add(0)
      ..brokenPageError = PdfEngineError.unreadable;
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    viewer.onLoadComplete = () {
      if (engine.brokenPages.remove(0)) unawaited(viewer.controller!.reload());
    };
    await viewer.pump();
    engine.openGate!.complete();
    await tester.pumpAndSettle();
    expect(engine.documents, hasLength(2));
    expect(viewer.events.where((String event) => event.contains('rror')), isEmpty);
  });

  testWidgets('reloading in onRender reports the load of the new document only', (
    WidgetTester tester,
  ) async {
    final FakeEngine engine = FakeEngine()
      ..openGate = Completer<void>()
      ..brokenPages.add(0)
      ..brokenPageError = PdfEngineError.unreadable;
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    viewer.onRender = () {
      if (engine.brokenPages.remove(0)) unawaited(viewer.controller!.reload());
    };
    await viewer.pump();
    engine.openGate!.complete();
    await tester.pumpAndSettle();
    expect(engine.documents, hasLength(2));
    expect(viewer.events.where((String event) => event.startsWith('load')), <String>['load 5']);
  });

  testWidgets('draws again when a font arrives', (WidgetTester tester) async {
    addTearDown(PdfFonts.reset);
    final Completer<Uint8List> font = Completer<Uint8List>();
    PdfFonts.register(PdfFont(() => font.future, scripts: <PdfScript>{PdfScript.thai}));
    final FakeEngine engine = FakeEngine()..missingFonts = PdfScript.thai.bit;
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    await viewer.pump();
    expect(viewer.events, <String>['created', 'page 0/5', 'render 5', 'load 5']);
    final int drawn = engine.document.tasks.length;
    expect(drawn, greaterThan(0));

    font.complete(Uint8List(4));
    await tester.pumpAndSettle();
    expect(engine.document.missingFonts, 0);
    expect(engine.document.tasks.length, greaterThan(drawn));
    expect(viewer.events, hasLength(4));
  });

  testWidgets('opens on the default page', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(defaultPage: 3));
    expect(viewer.events, contains('page 3/5'));
    expect(await viewer.position(), const Offset(0, -3 * 608));
  });

  testWidgets('a default page out of range means the last page', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(defaultPage: 99));
    expect(await viewer.page(), 4);
  });

  testWidgets('a page set before the document is open is shown then', (WidgetTester tester) async {
    final FakeEngine engine = FakeEngine()..openGate = Completer<void>();
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    await viewer.pump();
    expect(await viewer.controller!.getPageCount(), isNull);
    expect(await viewer.controller!.getCurrentPage(), isNull);
    expect(await viewer.controller!.setPage(2), isTrue);
    expect(await viewer.controller!.setScale(2), isTrue);
    expect(await viewer.controller!.setPosition(Offset.zero), isFalse);
    engine.openGate!.complete();
    await tester.pumpAndSettle();
    expect(await viewer.page(), 2);
    expect(await viewer.scale(), 2);
  });

  testWidgets('waits for a size before it reports anything', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    Widget sized(double size) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(width: size, height: size, child: viewer.build()),
      ),
    );
    await tester.pumpWidget(sized(0));
    await tester.pumpAndSettle();
    expect(viewer.events, <String>['created']);
    expect(viewer.engine.document.tasks, isEmpty);
    await tester.pumpWidget(sized(300));
    await tester.pumpAndSettle();
    expect(viewer.events, <String>['created', 'page 0/5', 'render 5', 'load 5']);
  });

  for (final (PdfEngineError error, String message) in <(PdfEngineError, String)>[
    (PdfEngineError.invalid, 'not in PDF format or corrupted'),
    (PdfEngineError.unsupportedEncryption, 'encryption'),
    (PdfEngineError.unavailable, 'could not be loaded'),
    (PdfEngineError.internal, 'failed'),
  ]) {
    testWidgets('reports ${error.name}', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(openError: PdfEngineException(error)),
      );
      await viewer.pump();
      expect(viewer.events, hasLength(2));
      expect(viewer.events.last, allOf(startsWith('error '), contains(message)));
      expect(await viewer.controller!.reload(), isFalse);
      viewer.engine.openError = null;
      expect(await viewer.controller!.reload(), isTrue);
      await tester.pumpAndSettle();
      expect(viewer.events, contains('load 5'));
    });
  }

  testWidgets('reports documents and sources without content', (WidgetTester tester) async {
    final ViewerTester empty = ViewerTester(tester, engine: FakeEngine(pageSizes: const <Size>[]));
    await empty.pump();
    expect(empty.events.last, 'error PDF has no pages.');
    expect(empty.engine.document.closed, isTrue);

    await tester.pumpWidget(const SizedBox());
    final ViewerTester noData = ViewerTester(tester);
    await noData.pump(
      params: PdfViewCreationParams(pdfData: Uint8List(0), settings: PdfViewSettings()),
    );
    expect(noData.events.last, contains('pdfData is empty'));
  });

  testWidgets('opens assets', (WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
      ByteData? message,
    ) async {
      final String key = utf8.decode(message!.buffer.asUint8List());
      return key == 'assets/a.pdf' ? ByteData(3) : null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', null),
    );
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(
      params: PdfViewCreationParams(assetPath: 'assets/a.pdf', settings: PdfViewSettings()),
    );
    expect(viewer.events.last, 'load 5');

    await tester.pumpWidget(const SizedBox());
    final ViewerTester missing = ViewerTester(tester);
    await missing.pump(
      params: PdfViewCreationParams(assetPath: 'missing.pdf', settings: PdfViewSettings()),
    );
    expect(missing.events.last, contains('Asset not found: missing.pdf'));
  });

  testWidgets('an engine that does not load is an error like any other', (
    WidgetTester tester,
  ) async {
    final ViewerTester viewer = ViewerTester(tester)
      ..createEngine = () => throw ArgumentError('no library');
    await viewer.pump();
    expect(viewer.events.last, contains('could not be loaded'));
    expect(viewer.events.last, contains('no library'));
  });

  testWidgets('a page that cannot be drawn is reported once', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    viewer.engine.brokenPages.add(0);
    await viewer.pump();
    await viewer.scroll(const Offset(0, 10));
    expect(viewer.events.where((String event) => event.startsWith('pageError 0')), hasLength(1));
    expect(viewer.events, isNot(contains(startsWith('error '))));
  });

  testWidgets('a file that changed while open is one error until it is reloaded', (
    WidgetTester tester,
  ) async {
    final ViewerTester viewer = ViewerTester(tester);
    List<String> errors() =>
        viewer.events.where((String event) => event.startsWith('error ')).toList();
    viewer.engine
      ..brokenPages.addAll(<int>[0, 1, 2])
      ..brokenPageError = PdfEngineError.unreadable;
    await viewer.pump();
    await viewer.scroll(const Offset(0, 700));
    expect(viewer.events, contains(startsWith('pageError 1')));
    expect(errors(), <String>['error The file changed or can no longer be read.']);

    viewer.engine.openError = const PdfEngineException(PdfEngineError.unreadable);
    expect(await viewer.controller!.reload(), isFalse);
    await tester.pumpAndSettle();
    expect(errors().last, contains('The file cannot be read'));
    expect(await viewer.controller!.getPageCount(), isNull);
    expect(await viewer.controller!.getCurrentPage(), isNull);

    viewer.engine
      ..openError = null
      ..brokenPages.clear();
    viewer.events.clear();
    expect(await viewer.controller!.reload(), isTrue);
    await tester.pumpAndSettle();
    expect(viewer.engine.documents.map((FakeDocument document) => document.closed), <bool>[
      true,
      false,
    ]);
    expect(viewer.events, contains('load 5'));
    expect(viewer.events.where((String event) => event.contains('rror ')), isEmpty);
    expect(await viewer.page(), 0);
  });

  testWidgets('a page error can reload a file that changed', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    viewer.engine
      ..brokenPages.add(0)
      ..brokenPageError = PdfEngineError.unreadable;
    viewer.onPageError = () {
      viewer.engine.brokenPages.clear();
      unawaited(viewer.controller!.reload());
    };
    await viewer.pump();
    expect(viewer.engine.documents, hasLength(2));
    expect(viewer.events.last, 'load 5');
  });

  for (final String callback in <String>['onPageChanged', 'onDraw']) {
    testWidgets('$callback can reload a file that changed', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      viewer.engine
        ..brokenPages.add(0)
        ..brokenPageError = PdfEngineError.unreadable;
      await viewer.pump();
      viewer.engine.brokenPages.clear();
      void reload() {
        viewer.onPageChanged = viewer.onDraw = null;
        unawaited(viewer.controller!.reload());
      }

      callback == 'onDraw' ? viewer.onDraw = reload : viewer.onPageChanged = reload;
      await viewer.controller!.setPage(2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(viewer.engine.documents, hasLength(2));
      expect(viewer.events.last, 'load 5');
    });
  }
}
