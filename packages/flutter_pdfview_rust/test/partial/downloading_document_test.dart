@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfOutlineEntry;
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/engine/engine_factory.dart';
import 'package:flutter_pdfview_rust/src/partial/downloading_document.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_renderer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../viewer/fake_engine.dart';
import 'memory_file.dart';

const String _short = '../flutter_pdfview/example/assets/demo-outline.pdf';
const String _long = '../flutter_pdfview/example/assets/demo.pdf';

const PdfRenderRequest _request = PdfRenderRequest(pageIndex: 1, scale: 1, width: 80, height: 90);

class _CacheEngine extends FakeEngine {
  _CacheEngine() : super(pageSizes: const [Size(400, 600)]);

  @override
  Future<_CacheDocument> open(Uint8List bytes, {String? password}) async {
    final doc = _CacheDocument(this);
    documents.add(doc);
    return doc;
  }
}

class _CacheDocument extends FakeDocument implements PdfRenderCache {
  _CacheDocument(super.engine);

  int trims = 0;

  @override
  Future<void> trimMemory() async => trims++;
}

void main() {
  late MemoryFile file;
  late DownloadingDocument document;

  Future<void> open({String path = _short, int page = 0}) async {
    file = MemoryFile(File(path).readAsBytesSync());
    document = await DownloadingDocument.open(file, page: page, createEngine: createPdfEngine);
    addTearDown(document.close);
  }

  Future<void> until(bool Function() condition) async {
    while (!condition()) {
      final Completer<void> change = Completer<void>();
      document.addListener(change.complete);
      await change.future.timeout(const Duration(seconds: 10));
      document.removeListener(change.complete);
    }
  }

  test('pressure reaches the extracted pages and then the complete file exactly once', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final engine = _CacheEngine();
    document = await DownloadingDocument.open(
      MemoryFile(File(_short).readAsBytesSync()),
      page: 0,
      createEngine: () => engine,
    );
    addTearDown(document.close);
    final renderer = PageRenderer(decodePixels: FakeDecoder().call, onPageError: (_, _) {});
    renderer.attach(document, document.pageSizes);
    document.request(1, 1);
    await until(() => document.isAvailable(1) && document.isAvailable(2));
    renderer.attach(document, document.pageSizes);
    binding.handleMemoryPressure();
    await pumpEventQueue();
    final parts = engine.documents.cast<_CacheDocument>().toList();
    expect(parts, hasLength(3));
    expect(parts.map((doc) => doc.trims), [1, 1, 1]);
    document.complete(_short);
    await until(() => document.whole != null);
    final whole = document.whole! as _CacheDocument;
    binding.handleMemoryPressure();
    await pumpEventQueue();
    expect(parts.map((doc) => doc.trims), [1, 1, 1]);
    expect(whole.trims, 1);
    renderer.dispose();
    renderer.attach(whole, whole.pageSizes);
    binding.handleMemoryPressure();
    await pumpEventQueue();
    expect(whole.trims, 1);
  });

  test('preparation on a partial file forwards priority and never waits for a page', () async {
    final engine = _CacheEngine();
    document = await DownloadingDocument.open(
      MemoryFile(File(_short).readAsBytesSync()),
      page: 0,
      createEngine: () => engine,
    );
    addTearDown(document.close);
    PdfRenderTask prepare(int page) => document.render(
      PdfRenderRequest(pageIndex: page, scale: 1, width: 10, height: 10, background: true),
    );
    final task = prepare(0);
    final inner = engine.document.tasks.single;
    expect(inner.request.background, isTrue);
    task.promote();
    expect(inner.promoted, isTrue);
    expect(await task.pixels, hasLength(400));
    expect(await prepare(1).pixels.timeout(const Duration(seconds: 1)), isNull);
  });

  test('opens with the page to show, or the last one', () async {
    await open(page: 2);
    expect(document.isAvailable(2), isTrue);
    expect(document.isAvailable(0), isFalse);
    final int pages = document.pageSizes.length;
    await open(page: 1000);
    expect(document.isAvailable(pages - 1), isTrue);
  });

  test('gets the pages asked for and the one after them', () async {
    await open();
    document.request(1, 1);
    await until(() => document.isAvailable(1) && document.isAvailable(2));
    expect(document.isAvailable(3), isFalse);
    expect((await document.pageText(1)).text, isNotEmpty);
    expect(await document.render(_request).pixels, hasLength(80 * 90 * 4));
  });

  test('switches to the complete file', () async {
    await open();
    document.request(1, 1);
    await until(() => document.isAvailable(1));
    final Uint8List? before = await document.render(_request).pixels;
    final Future<List<PdfOutlineEntry>> outline = document.outline();
    final int last = document.pageSizes.length - 1;
    final Future<PdfTextPage> text = document.pageText(last);

    document.complete(_short);
    await until(() => document.whole != null);
    expect(await outline, isNotEmpty);
    expect((await text).text, isNotEmpty);
    expect(await document.render(_request).pixels, before);
    expect(document.isAvailable(last), isTrue);
    final int reads = file.reads.length;
    document.request(3, 5);
    await document.pageText(4);
    expect(file.reads, hasLength(reads));
  });

  test('a page that cannot be had waits for the complete file', () async {
    await open(path: _long);
    file.error = const SocketException('gone');
    document.request(29, 30);
    final PdfRenderTask render = document.render(
      const PdfRenderRequest(pageIndex: 30, scale: 1, width: 9, height: 9),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(document.isAvailable(30), isFalse);
    document.complete(_long);
    expect(await render.pixels, hasLength(9 * 9 * 4));
  });

  test('cancelling ends a render that waits', () async {
    await open();
    final PdfRenderTask render = document.render(_request)..cancel();
    expect(await render.pixels, isNull);
  });

  test('says why the complete file does not open', () async {
    await open();
    document.complete('/no/such/file.pdf');
    await until(() => document.failure != null);
    expect(document.isAvailable(0), isTrue);
    expect((await document.pageText(0)).text, isNotEmpty);
    await expectLater(document.pageText(5), throwsA(isA<PdfEngineException>()));
    expect(await document.outline(), isEmpty);
  });

  test('closing ends what waits', () async {
    await open();
    final Future<void> text = expectLater(document.pageText(5), throwsA(isA<PdfEngineException>()));
    final Future<void> outline = expectLater(
      document.outline(),
      throwsA(isA<PdfEngineException>()),
    );
    await document.close();
    await document.close();
    document.complete(_short);
    await text;
    await outline;
  });
}
