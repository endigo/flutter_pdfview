import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/document/document_fonts.dart';
import 'package:flutter_pdfview_rust/src/document/rust_pdf_document.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:flutter_test/flutter_test.dart' as flutter_test show test;

import '../viewer/fake_engine.dart';

/// A font whose loads the test completes.
class _Font {
  _Font(Set<PdfScript> scripts) {
    font = PdfFont(() {
      loads.add(Completer<Uint8List>());
      return loads.last.future;
    }, scripts: scripts);
    PdfFonts.register(font);
  }

  late final PdfFont font;
  final List<Completer<Uint8List>> loads = <Completer<Uint8List>>[];

  void arrive() => loads.last.complete(Uint8List(4));
  void fail() => loads.last.completeError(Exception('offline'));
}

/// A document whose refreshes the test ends.
class _SlowDocument extends Fake implements PdfEngineDocument, PdfFontDocument {
  final List<Completer<void>> refreshes = <Completer<void>>[];

  @override
  int get missingFonts => PdfScript.thai.bit | PdfScript.greek.bit;

  @override
  Future<void> addFont(Uint8List bytes, int scripts) async {}

  @override
  Future<void> refreshFonts() {
    refreshes.add(Completer<void>());
    return refreshes.last.future;
  }
}

const PdfPageRenderParams _page = PdfPageRenderParams(
  pageIndex: 0,
  scale: 1,
  x: 0,
  y: 0,
  width: 2,
  height: 2,
  colorMode: PdfColorMode.light,
);

void main() {
  late FakeEngine engine;
  late List<String> messages;

  setUp(() {
    engine = FakeEngine();
    messages = <String>[];
  });
  tearDown(PdfFonts.reset);

  Future<FakeDocument> open(Set<PdfScript> missing) async {
    engine.missingFonts = missing.fold(0, (int bits, PdfScript script) => bits | script.bit);
    return await engine.open(Uint8List(0)) as FakeDocument;
  }

  void test(String description, Future<void> Function() body) =>
      flutter_test.test(description, () async {
        final DebugPrintCallback print = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) => messages.add(message!);
        addTearDown(() => debugPrint = print);
        await body();
      });

  test('loads only what the document needs', () async {
    final _Font thai = _Font(<PdfScript>{PdfScript.thai});
    final _Font korean = _Font(<PdfScript>{PdfScript.korean});
    int changes = 0;
    final FakeDocument document = await open(<PdfScript>{PdfScript.thai, PdfScript.greek});
    final DocumentFonts fonts = DocumentFonts(document, onChanged: () => changes++);
    expect(thai.loads, hasLength(1));
    expect(korean.loads, isEmpty);
    expect(changes, 0);

    thai.arrive();
    await fonts.ready;
    expect(changes, 1);
    expect(document.missingFonts, PdfScript.greek.bit);
    expect(fonts.ready, isNull);
    expect(messages, isEmpty);
  });

  test('tries the next font when one fails, and each only once', () async {
    final _Font first = _Font(<PdfScript>{PdfScript.thai});
    final _Font second = _Font(<PdfScript>{PdfScript.thai, PdfScript.greek});
    int changes = 0;
    final DocumentFonts fonts = DocumentFonts(
      await open(<PdfScript>{PdfScript.thai}),
      onChanged: () => changes++,
    );
    first.fail();
    await pumpEventQueue();
    second.loads.single.complete(Uint8List(0));
    await fonts.ready;
    expect(first.loads, hasLength(1));
    expect(changes, 0);
    expect(messages, hasLength(2));
    expect(messages.first, contains('offline'));
  });

  test('a later document tries a failed font again', () async {
    final _Font thai = _Font(<PdfScript>{PdfScript.thai});
    DocumentFonts(await open(<PdfScript>{PdfScript.thai}));
    thai.fail();
    await pumpEventQueue();
    DocumentFonts(await open(<PdfScript>{PdfScript.thai}));
    expect(thai.loads, hasLength(2));
    thai.arrive();
    await pumpEventQueue();
    expect(engine.document.fontRefreshes, 1);
  });

  test('documents share a load, also when the first one closes', () async {
    final _Font thai = _Font(<PdfScript>{PdfScript.thai});
    final FakeDocument a = await open(<PdfScript>{PdfScript.thai});
    final FakeDocument b = await open(<PdfScript>{PdfScript.thai});
    final DocumentFonts first = DocumentFonts(a);
    DocumentFonts(b);
    first.close();
    await a.close();
    thai.arrive();
    await pumpEventQueue();
    expect(thai.loads, hasLength(1));
    expect(engine.addedFonts, hasLength(1));
    expect(a.fontRefreshes, 0);
    expect(b.missingFonts, 0);
    expect(messages, isEmpty);
  });

  test('fonts that arrive together are used one after the other', () async {
    final _Font thai = _Font(<PdfScript>{PdfScript.thai});
    final _Font greek = _Font(<PdfScript>{PdfScript.greek});
    int changes = 0;
    final _SlowDocument document = _SlowDocument();
    DocumentFonts(document, onChanged: () => changes++);
    thai.arrive();
    greek.arrive();
    await pumpEventQueue();
    expect(document.refreshes, hasLength(1));
    document.refreshes.first.completeError(Exception('busy'));
    await pumpEventQueue();
    expect(document.refreshes, hasLength(2));
    document.refreshes.last.complete();
    await pumpEventQueue();
    expect(changes, 1);
  });

  test('a loader that throws at once is tried again by the next document', () async {
    int loads = 0;
    PdfFonts.register(
      PdfFont(() {
        loads++;
        throw StateError('no such font');
      }, scripts: <PdfScript>{PdfScript.thai}),
    );
    for (int i = 1; i <= 2; i++) {
      DocumentFonts(await open(<PdfScript>{PdfScript.thai}));
      await pumpEventQueue();
      expect(loads, i);
    }
  });

  test('a font that is too large never reaches the engine', () async {
    final _Font thai = _Font(<PdfScript>{PdfScript.thai});
    DocumentFonts(await open(<PdfScript>{PdfScript.thai}));
    thai.loads.single.complete(Uint8List((64 << 20) + 1));
    await pumpEventQueue();
    expect(engine.addedFonts, isEmpty);
    expect(messages.single, contains('too large'));
  });

  test('a page without a viewer waits for its fonts', () async {
    final _Font thai = _Font(<PdfScript>{PdfScript.thai});
    final FakeDocument document = await open(<PdfScript>{PdfScript.thai});
    final PdfPlatformRender render = RustPdfDocument(document).render(_page);
    await pumpEventQueue();
    expect(document.tasks, isEmpty);
    thai.arrive();
    expect(await render.pixels, isNotNull);
    expect(document.fontRefreshes, 1);
  });

  test('a cancelled page never waits', () async {
    final _Font thai = _Font(<PdfScript>{PdfScript.thai});
    final FakeDocument document = await open(<PdfScript>{PdfScript.thai});
    final RustPdfDocument pages = RustPdfDocument(document);
    final PdfPlatformRender render = pages.render(_page);
    render.cancel();
    expect(await render.pixels, isNull);
    await pages.close();
    thai.arrive();
    await pumpEventQueue();
    expect(document.tasks, isEmpty);
    expect(messages, isEmpty);
  });

  testWidgets('a page without a viewer does not wait forever', (WidgetTester tester) async {
    _Font(<PdfScript>{PdfScript.thai});
    final FakeDocument document = await open(<PdfScript>{PdfScript.thai});
    unawaited(RustPdfDocument(document).render(_page).pixels);
    await tester.pump(const Duration(seconds: 9));
    expect(document.tasks, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(document.tasks, hasLength(1));
    await tester.pump(const Duration(minutes: 5));
  });
}
