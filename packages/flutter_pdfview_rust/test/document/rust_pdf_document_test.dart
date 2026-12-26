import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/flutter_pdfview_rust.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/document_session.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewer_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../viewer/fake_engine.dart';

Matcher _failsWith(PdfDocumentError error, [String message = '']) => throwsA(
  isA<PdfDocumentException>()
      .having((PdfDocumentException e) => e.error, 'error', error)
      .having((PdfDocumentException e) => '${e.message}', 'message', contains(message)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const PdfPageRenderParams region = PdfPageRenderParams(
    pageIndex: 1,
    scale: 2,
    x: 3,
    y: 4,
    width: 5,
    height: 6,
  );

  late FakeEngine engine;
  late FlutterPdfViewRust platform;

  void useEngine(FakeEngine value) {
    engine = value;
    platform = FlutterPdfViewRust(services: ViewerServices(createEngine: () => engine));
  }

  Future<PdfPlatformDocument> open({String? password}) =>
      platform.openDocument(PdfDocumentParams(pdfData: Uint8List(1), password: password));

  setUp(() => useEngine(FakeEngine()));

  test('opens a document and draws a region', () async {
    expect(await platform.isDocumentSupported(), isTrue);
    final PdfPlatformDocument document = await open();
    expect(document.pageSizes, engine.pageSizes);
    expect(await document.render(region).pixels, hasLength(5 * 6 * 4));
    final PdfRenderRequest request = engine.document.tasks.single.request;
    expect((request.pageIndex, request.scale), (1, 2));
    expect((request.x, request.y, request.width, request.height), (3, 4, 5, 6));
  });

  test('draws each color mode as the viewer shows it', () async {
    final PdfPlatformDocument document = await open();
    for (final (PdfColorMode mode, bool dark, Color? tint) in <(PdfColorMode, bool, Color?)>[
      (PdfColorMode.light, false, null),
      (PdfColorMode.dark, true, null),
      (PdfColorMode.sepia, false, kPdfSepiaPaper),
    ]) {
      document.render(
        PdfPageRenderParams(pageIndex: 0, scale: 1, width: 1, height: 1, colorMode: mode),
      );
      final PdfRenderRequest request = engine.document.tasks.last.request;
      expect((request.dark, request.tint), (dark, tint), reason: mode.name);
    }
  });

  test('says why a document does not open', () async {
    for (final (PdfEngineError error, PdfDocumentError expected)
        in <(PdfEngineError, PdfDocumentError)>[
          (PdfEngineError.invalid, PdfDocumentError.invalid),
          (PdfEngineError.unsupportedEncryption, PdfDocumentError.unsupported),
          (PdfEngineError.unavailable, PdfDocumentError.internal),
          (PdfEngineError.internal, PdfDocumentError.internal),
        ]) {
      useEngine(FakeEngine(openError: PdfEngineException(error)));
      await expectLater(open(), _failsWith(expected, 'cannot create document'));
    }

    useEngine(FakeEngine(password: 'right'));
    await expectLater(open(), _failsWith(PdfDocumentError.passwordMissing));
    await expectLater(open(password: ''), _failsWith(PdfDocumentError.passwordMissing));
    await expectLater(open(password: 'wrong'), _failsWith(PdfDocumentError.passwordIncorrect));
    expect((await open(password: 'right')).pageSizes, hasLength(5));

    useEngine(FakeEngine(pageSizes: const <Size>[]));
    await expectLater(open(), _failsWith(PdfDocumentError.invalid, 'no pages'));
    expect(engine.document.closed, isTrue);
  });

  test('says why a source cannot be read', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (_) async => null);
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    await expectLater(
      platform.openDocument(const PdfDocumentParams(assetPath: 'missing.pdf')),
      _failsWith(PdfDocumentError.notFound, 'Asset not found'),
    );
    await expectLater(
      platform.openDocument(const PdfDocumentParams(filePath: '/none.pdf')),
      _failsWith(PdfDocumentError.notFound),
    );
    await expectLater(
      platform.openDocument(PdfDocumentParams(pdfData: Uint8List(0))),
      _failsWith(PdfDocumentError.invalid, 'empty'),
    );
  });

  test('rejects invalid regions before the engine allocates pixels', () async {
    final PdfPlatformDocument document = await open();
    engine.renderGate = Completer<void>();
    for (final PdfPageRenderParams params in const <PdfPageRenderParams>[
      PdfPageRenderParams(pageIndex: 0, scale: 1, width: 4096, height: 4097),
      PdfPageRenderParams(pageIndex: 0, scale: 1, width: 8193, height: 1),
      PdfPageRenderParams(pageIndex: 0, scale: 1, width: 1, height: 1, x: 0x100000000),
      PdfPageRenderParams(
        pageIndex: 0,
        scale: 1,
        width: 1,
        height: 1,
        colorMode: PdfColorMode.system,
      ),
    ]) {
      final PdfPlatformRender render = document.render(params);
      expect(engine.document.tasks, isEmpty);
      await expectLater(render.pixels, _failsWith(PdfDocumentError.invalidArgument));
    }
    await document.close();
  });

  test('the viewer still distinguishes attempts by the password supplied', () async {
    engine.openError = const PdfEngineException(PdfEngineError.passwordMissing);
    final List<PDFPasswordFailure?> failures = <PDFPasswordFailure?>[];
    final DocumentSession session = DocumentSession(
      params: PdfViewCreationParams(pdfData: Uint8List(1), settings: PdfViewSettings()),
      createEngine: () => engine,
      onOpened: (_) => fail('Unexpected open'),
      onFailed: (String message, PDFPasswordFailure? failure) {
        expect(message, 'Password required or incorrect password.');
        failures.add(failure);
      },
    );
    addTearDown(session.close);
    await session.open('');
    await session.open('wrong');
    expect(failures, <PDFPasswordFailure>[
      PDFPasswordFailure.missing,
      PDFPasswordFailure.incorrect,
    ]);
  });

  test('a page that cannot be drawn fails', () async {
    engine.brokenPages.add(1);
    final PdfPlatformDocument document = await open();
    await expectLater(
      document.render(region).pixels,
      _failsWith(PdfDocumentError.internal, 'broken page'),
    );
  });

  test('a cancelled render ends at once', () async {
    engine.renderGate = Completer<void>();
    final PdfPlatformDocument document = await open();
    final PdfPlatformRender render = document.render(region);
    render.cancel();
    expect(await render.pixels, isNull);
    expect(engine.document.tasks.single.cancelled, isTrue);
    engine.renderGate!.complete();
  });

  test('closing cancels renders, and later ones fail', () async {
    engine.renderGate = Completer<void>();
    final PdfPlatformDocument document = await open();
    final PdfPlatformRender render = document.render(region);
    await document.close();
    await document.close();
    expect(await render.pixels, isNull);
    expect(engine.document.closed, isTrue);
    await expectLater(document.render(region).pixels, _failsWith(PdfDocumentError.invalidArgument));
    engine.renderGate!.complete();
  });

  test('reads the text of a page, or says why not', () async {
    useEngine(FakeEngine(texts: <int, String>{1: 'Hello'}));
    final PdfPlatformDocument document = await open();
    final PdfTextPlatformDocument texts = document as PdfTextPlatformDocument;
    final PdfTextPage page = await texts.pageText(1);
    expect(page.text, 'Hello');
    expect(page.wordAt(charCenter(2)), (start: 0, end: 5));
    await document.close();
    await expectLater(texts.pageText(1), _failsWith(PdfDocumentError.invalidArgument, 'closed'));
  });
}
