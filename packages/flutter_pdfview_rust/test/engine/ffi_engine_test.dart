// Runs the real engine, which the build hook compiles for the host.
@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show
        PdfOutlineEntry,
        kPdfSepiaPaper,
        PdfDocumentError,
        PdfDocumentException,
        PdfDocumentParams,
        PdfViewCreationParams,
        PdfViewSettings,
        PdfPlatformDocument,
        PdfPageRenderParams,
        PdfScript;
import 'package:flutter_pdfview_rust/flutter_pdfview_rust.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/engine/engine_factory.dart';
import 'package:flutter_pdfview_rust/src/engine/ffi/jobs.dart' show maxDocumentMiB;
import 'package:flutter_pdfview_rust/src/viewer/document_session.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List fixture(String name) => File('../flutter_pdfview/example/assets/$name').readAsBytesSync();

Matcher failsWith(PdfEngineError error) =>
    throwsA(isA<PdfEngineException>().having((PdfEngineException e) => e.error, 'error', error));

/// The RGBA value of the pixel at ([x], [y]).
List<int> pixel(Uint8List pixels, int width, int x, int y) =>
    pixels.sublist((y * width + x) * 4, (y * width + x) * 4 + 4);

void main() {
  final PdfEngine engine = createPdfEngine();
  const PdfRenderRequest firstPage = PdfRenderRequest(
    pageIndex: 0,
    scale: 1,
    width: 400,
    height: 600,
  );

  test('upload buffers are exclusive and ordinary pixel views stay usable', () async {
    final doc = await engine.open(fixture('demo-text.pdf'));
    addTearDown(doc.close);
    final regular = doc.render(firstPage) as PdfUploadTask;
    final bytes = await regular.pixels;
    expect(regular.takePixels, throwsStateError);
    final upload = doc.render(firstPage) as PdfUploadTask;
    try {
      expect(await upload.takePixels(), bytes);
    } finally {
      upload.releasePixels();
    }
    expect(() => upload.pixels, throwsStateError);
    expect(upload.takePixels, throwsStateError);
    expect(await regular.pixels, same(bytes));
  });

  test('a memory warning releases cached work without closing the document', () async {
    final doc = await engine.open(fixture('demo-text.pdf'));
    addTearDown(doc.close);
    final first = await doc.render(firstPage).pixels;
    await (doc as PdfRenderCache).trimMemory();
    expect(await doc.render(firstPage).pixels, first);
  });

  test('password retries keep the snapshot after the original is deleted', () async {
    final Directory dir = await Directory.systemTemp.createTemp('pdfview');
    addTearDown(() => dir.delete(recursive: true));
    final File file = File('${dir.path}/protected.pdf');
    await file.writeAsBytes(fixture('demo-protected.pdf'));
    final List<String?> failures = <String?>[];
    final DocumentSession session = DocumentSession(
      params: PdfViewCreationParams(filePath: file.path, settings: PdfViewSettings()),
      createEngine: () => engine,
      onOpened: (_) {},
      onFailed: (_, failure) => failures.add(failure?.name),
    );
    addTearDown(session.close);
    expect(await session.open(null), isFalse);
    await file.delete();
    expect(await session.open('wrong'), isFalse);
    expect(failures, <String>['missing', 'incorrect']);
    expect(await session.open('hunter2'), isTrue);
    expect(await session.document!.render(firstPage).pixels, hasLength(400 * 600 * 4));
  });

  test('opens a file URI with a password and draws after truncation', () async {
    final Directory dir = await Directory.systemTemp.createTemp('pdfview');
    addTearDown(() => dir.delete(recursive: true));
    final File file = File('${dir.path}/文 #1.pdf');
    await file.writeAsBytes(fixture('demo-protected.pdf'));
    final PdfFileEngine files = engine as PdfFileEngine;
    final String uri = file.uri.toString();
    await expectLater(files.openFile(uri), failsWith(PdfEngineError.passwordMissing));
    await expectLater(
      files.openFile(uri, password: 'wrong'),
      failsWith(PdfEngineError.passwordIncorrect),
    );
    final PdfEngineDocument doc = await files.openFile(uri, password: 'hunter2');
    addTearDown(doc.close);
    await file.writeAsBytes(<int>[]);
    expect(await doc.render(firstPage).pixels, hasLength(400 * 600 * 4));
  });

  test('an oversized path reports the native limit and leaves a peer usable', () async {
    final Directory dir = await Directory.systemTemp.createTemp('pdfview');
    addTearDown(() => dir.delete(recursive: true));
    final File file = File('${dir.path}/large.pdf');
    final RandomAccessFile sparse = await file.open(mode: FileMode.write);
    try {
      await sparse.truncate((maxDocumentMiB << 20) + 1);
    } finally {
      await sparse.close();
    }
    final FlutterPdfViewRust platform = FlutterPdfViewRust();
    final PdfPlatformDocument peer = await platform.openDocument(
      PdfDocumentParams(pdfData: fixture('demo-text.pdf')),
    );
    addTearDown(peer.close);
    await expectLater(
      platform.openDocument(PdfDocumentParams(filePath: file.path)),
      throwsA(
        isA<PdfDocumentException>()
            .having((e) => e.error, 'error', PdfDocumentError.invalidArgument)
            .having((e) => e.message, 'message', contains('$maxDocumentMiB MiB')),
      ),
    );
    const PdfPageRenderParams request = PdfPageRenderParams(
      pageIndex: 1,
      scale: 1,
      width: 4,
      height: 4,
    );
    expect(await peer.render(request).pixels, hasLength(64));
  });

  test('opens every readable fixture', () async {
    const Map<String, int> pages = <String, int>{
      'coast.pdf': 5,
      'demo-landscape.pdf': 3,
      'demo-link.pdf': 10,
      'demo-outline.pdf': 6,
      'demo-rtl.pdf': 5,
      'demo-text.pdf': 3,
      'demo.pdf': 36,
    };
    for (final MapEntry<String, int>(:String key, :int value) in pages.entries) {
      final PdfEngineDocument document = await engine.open(fixture(key));
      expect(document.pageSizes, hasLength(value), reason: key);
      await document.close();
    }
  });

  test('draws known colors, and a region matches the whole page', () async {
    final PdfEngineDocument document = await engine.open(fixture('coast.pdf'));
    expect(document.pageSizes.first, const Size(400, 600));
    final Uint8List page = (await document.render(firstPage).pixels)!;
    // The sky, #ffb082, and the paper, #fff9ec.
    expect(pixel(page, 400, 5, 5), <int>[0xff, 0xb0, 0x82, 0xff]);
    expect(pixel(page, 400, 5, 595), <int>[0xff, 0xf9, 0xec, 0xff]);

    final Uint8List region = (await document
        .render(
          const PdfRenderRequest(pageIndex: 0, scale: 1, x: 100, y: 200, width: 64, height: 32),
        )
        .pixels)!;
    int different = 0;
    for (int y = 0; y < 32; y++) {
      for (int x = 0; x < 64; x++) {
        for (int c = 0; c < 4; c++) {
          final int a = region[(y * 64 + x) * 4 + c];
          final int b = page[((y + 200) * 400 + x + 100) * 4 + c];
          different += (a - b).abs() > 2 ? 1 : 0;
        }
      }
    }
    expect(different, 0);
    await document.close();
  });

  test('multiplies every pixel with a tint', () async {
    final PdfEngineDocument document = await engine.open(fixture('coast.pdf'));
    final Uint8List pixels = (await document
        .render(
          const PdfRenderRequest(
            pageIndex: 0,
            scale: 1,
            width: 400,
            height: 600,
            tint: kPdfSepiaPaper,
          ),
        )
        .pixels)!;
    // The sky and the paper of the test above, times #f4ecd8.
    expect(pixel(pixels, 400, 5, 5), <int>[0xf4, 0xa3, 0x6e, 0xff]);
    expect(pixel(pixels, 400, 5, 595), <int>[0xf4, 0xe6, 0xc8, 0xff]);
    await document.close();
  });

  test('reports why a document does not open', () async {
    await expectLater(engine.open(fixture('corrupted.pdf')), failsWith(PdfEngineError.invalid));
    await expectLater(engine.open(Uint8List(0)), failsWith(PdfEngineError.invalid));
    final Uint8List protected = fixture('demo-protected.pdf');
    await expectLater(engine.open(protected), failsWith(PdfEngineError.passwordMissing));
    await expectLater(
      engine.open(protected, password: 'wrong'),
      failsWith(PdfEngineError.passwordIncorrect),
    );
    final PdfEngineDocument document = await engine.open(protected, password: 'hunter2');
    expect(document.pageSizes, hasLength(2));
    await document.close();
  });

  test('rejects pages and regions that do not exist', () async {
    final PdfEngineDocument document = await engine.open(fixture('coast.pdf'));
    for (final PdfRenderRequest request in const <PdfRenderRequest>[
      PdfRenderRequest(pageIndex: 5, scale: 1, width: 10, height: 10),
      PdfRenderRequest(pageIndex: -1, scale: 1, width: 10, height: 10),
      PdfRenderRequest(pageIndex: 0, scale: 1, width: 0, height: 10),
      PdfRenderRequest(pageIndex: 0, scale: double.nan, width: 10, height: 10),
    ]) {
      await expectLater(document.render(request).pixels, failsWith(PdfEngineError.invalidArgument));
    }
    await expectLater(document.pageText(5), failsWith(PdfEngineError.invalidArgument));
    await document.close();
  });

  test('reads text with a box for each code unit, and links', () async {
    final PdfEngineDocument text = await engine.open(fixture('demo-text.pdf'));
    final PdfTextPage page = await text.pageText(0);
    expect(page.text.trim(), isNotEmpty);
    expect(page.boxes, hasLength(page.text.length));
    final Rect bounds = Offset.zero & text.pageSizes.first;
    for (int i = 0; i < page.text.length; i++) {
      if (page.text[i].trim().isNotEmpty) {
        expect(bounds.overlaps(page.boxes[i]), isTrue, reason: '${page.text[i]} at $i');
      }
    }
    await text.close();

    final PdfEngineDocument linked = await engine.open(fixture('demo-link.pdf'));
    final List<PdfPageLink> links = <PdfPageLink>[
      for (int i = 0; i < linked.pageSizes.length; i++) ...await linked.pageLinks(i),
    ];
    expect(links.where((PdfPageLink link) => link.uri != null), isNotEmpty);
    expect(links.where((PdfPageLink link) => link.pageIndex != null), isNotEmpty);
    await linked.close();
  });

  test('text boxes cover the ink of rotated and cropped pages', () async {
    final PdfEngineDocument document = await engine.open(fixture('demo-outline.pdf'));
    for (int index = 1; index < document.pageSizes.length; index++) {
      final PdfTextPage text = await document.pageText(index);
      final List<Rect> lines = text.rectsOf(0, text.text.length);
      expect(lines, hasLength(1), reason: 'page $index is upright');
      final Size size = document.pageSizes[index];
      final int width = size.width.round();
      final int height = size.height.round();
      final Uint8List pixels = (await document
          .render(PdfRenderRequest(pageIndex: index, scale: 1, width: width, height: height))
          .pixels)!;
      int covered = 0;
      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          if (pixels[(y * width + x) * 4] > 100) continue;
          covered++;
          final bool inside = lines.single.inflate(1).contains(Offset(x + 0.5, y + 0.5));
          expect(inside, isTrue, reason: 'ink at $x, $y on page $index');
        }
      }
      expect(covered, greaterThan(100));
    }
    await document.close();
  });

  test('reads the outline', () async {
    final PdfEngineDocument document = await engine.open(fixture('demo-outline.pdf'));
    expect(await document.outline(), const <PdfOutlineEntry>[
      PdfOutlineEntry(title: 'Cover', pageIndex: 0),
      PdfOutlineEntry(
        title: 'Trees',
        pageIndex: 1,
        target: Offset.zero,
        children: <PdfOutlineEntry>[
          PdfOutlineEntry(title: 'Oak', pageIndex: 2, target: Offset.zero),
          PdfOutlineEntry(title: 'Growth rings', pageIndex: 2, target: Offset(40, 300)),
        ],
      ),
      PdfOutlineEntry(
        title: 'Animals',
        children: <PdfOutlineEntry>[
          PdfOutlineEntry(
            title: 'Birds',
            pageIndex: 3,
            children: <PdfOutlineEntry>[
              PdfOutlineEntry(title: 'Owl', pageIndex: 4, target: Offset(50, 100)),
            ],
          ),
        ],
      ),
      PdfOutlineEntry(title: 'Index 索引', pageIndex: 5),
      PdfOutlineEntry(title: 'Website', uri: 'https://example.com/'),
    ]);
    await document.close();
    await expectLater(document.outline(), failsWith(PdfEngineError.invalidArgument));
    final PdfEngineDocument without = await engine.open(fixture('demo-text.pdf'));
    expect(await without.outline(), isEmpty);
    await without.close();
  });

  test('renders in parallel, and a cancelled render gives null', () async {
    final PdfEngineDocument document = await engine.open(fixture('demo.pdf'));
    final List<PdfRenderTask> tasks = <PdfRenderTask>[
      for (int i = 0; i < 36; i++)
        document.render(PdfRenderRequest(pageIndex: i, scale: 2, width: 1024, height: 1024)),
    ];
    tasks.last.cancel();
    final List<Uint8List?> pixels = await Future.wait(
      tasks.map((PdfRenderTask task) => task.pixels),
    );
    expect(pixels.last, isNull);
    expect(pixels.take(35).map((Uint8List? p) => p?.length), everyElement(1024 * 1024 * 4));
    await document.close();
  });

  test('closing during renders settles them, and later calls fail', () async {
    final PdfEngineDocument document = await engine.open(fixture('demo.pdf'));
    final List<Future<Uint8List?>> renders = <Future<Uint8List?>>[
      for (int i = 0; i < 20; i++)
        document.render(PdfRenderRequest(pageIndex: i, scale: 2, width: 800, height: 800)).pixels,
    ];
    final Future<void> settled = Future.wait(
      renders.map((Future<Uint8List?> f) => f.then<void>((_) {}, onError: (_) {})),
    );
    await Future.wait(<Future<void>>[document.close(), document.close()]);
    await settled;
    await expectLater(document.render(firstPage).pixels, failsWith(PdfEngineError.invalidArgument));
    await expectLater(document.pageText(0), failsWith(PdfEngineError.invalidArgument));
    await expectLater(document.pageLinks(0), failsWith(PdfEngineError.invalidArgument));
  });

  test('takes supplied fonts, and refuses what is not one', () async {
    final PdfFontDocument document =
        await engine.open(fixture('demo-protected.pdf'), password: 'hunter2') as PdfFontDocument;
    final Uint8List? before = await document.render(firstPage).pixels;
    final Uint8List squares = File('rust/tests/fixtures/squares.ttf').readAsBytesSync();
    await document.addFont(squares, PdfScript.korean.bit);
    await expectLater(
      document.addFont(squares, PdfScript.greek.bit),
      failsWith(PdfEngineError.invalid),
    );
    await expectLater(
      document.addFont(Uint8List(100), PdfScript.korean.bit),
      failsWith(PdfEngineError.invalid),
    );
    await document.refreshFonts();
    expect(document.missingFonts, 0);
    expect(await document.render(firstPage).pixels, before);
    await document.close();
    await expectLater(document.refreshFonts(), failsWith(PdfEngineError.invalidArgument));
  });
}
