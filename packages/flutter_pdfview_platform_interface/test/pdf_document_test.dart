import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

class _OlderPlatform extends FlutterPdfViewPlatform {}

Matcher _throwsError(PdfDocumentError error) =>
    throwsA(isA<PdfDocumentException>().having((e) => e.error, 'error', error));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<MethodCall> calls = <MethodCall>[];
  final MethodChannelFlutterPdfView platform = MethodChannelFlutterPdfView();
  const PdfPageRenderParams region = PdfPageRenderParams(
    pageIndex: 1,
    scale: 2,
    x: 3,
    y: 4,
    width: 5,
    height: 6,
    colorMode: PdfColorMode.sepia,
  );

  void mockPlatform(FutureOr<Object?> Function(MethodCall call)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      kPdfDocumentsChannel,
      handler == null
          ? null
          : (MethodCall call) async {
              calls.add(call);
              return handler(call);
            },
    );
  }

  Object? reply(MethodCall call) => switch (call.method) {
    'open' => <String, Object?>{
      'id': 7,
      'pageSizes': Float64List.fromList(<double>[595, 842, 842, 595]),
    },
    'render' => Uint8List(120),
    _ => null,
  };

  setUp(calls.clear);
  tearDown(() => mockPlatform(null));

  test('opens a document and draws a region', () async {
    mockPlatform(reply);
    final PdfPlatformDocument document = await platform.openDocument(
      const PdfDocumentParams(assetPath: 'a.pdf', password: 'secret'),
    );
    expect(document.pageSizes, const <Size>[Size(595, 842), Size(842, 595)]);
    expect(await document.render(region).pixels, hasLength(120));
    expect(calls.first.arguments, <String, Object?>{
      'filePath': null,
      'assetPath': 'a.pdf',
      'pdfData': null,
      'password': 'secret',
    });
    expect(calls.last.arguments, <String, Object?>{
      'id': 7,
      'renderId': 0,
      'pageIndex': 1,
      'scale': 2.0,
      'x': 3,
      'y': 4,
      'width': 5,
      'height': 6,
      'colorMode': 'sepia',
    });
  });

  test('an empty password is no password', () {
    expect(const PdfDocumentParams(filePath: 'a.pdf', password: '').password, isNull);
  });

  test('closing cancels renders, and later ones fail', () async {
    final Completer<Object?> never = Completer<Object?>();
    mockPlatform((MethodCall call) => call.method == 'render' ? never.future : reply(call));
    final PdfPlatformDocument document = await platform.openDocument(
      const PdfDocumentParams(filePath: 'a.pdf'),
    );
    final PdfPlatformRender render = document.render(region);
    await document.close();
    await document.close();
    expect(await render.pixels, isNull);
    await expectLater(
      document.render(region).pixels,
      _throwsError(PdfDocumentError.invalidArgument),
    );
    expect(calls.map((MethodCall call) => call.method), <String>[
      'open',
      'render',
      'cancel',
      'close',
    ]);
  });

  test('closes an open handle with unusable page sizes', () async {
    for (final List<double> sizes in <List<double>>[
      <double>[],
      <double>[1, 2, 3],
      <double>[0, 2],
      <double>[1, double.nan],
    ]) {
      calls.clear();
      mockPlatform(
        (call) => call.method == 'open'
            ? <String, Object?>{'id': 7, 'pageSizes': Float64List.fromList(sizes)}
            : null,
      );
      await expectLater(
        platform.openDocument(const PdfDocumentParams(filePath: 'a.pdf')),
        _throwsError(PdfDocumentError.invalid),
      );
      expect(calls.last.method, 'close');
      expect(calls.last.arguments, <String, Object?>{'id': 7});
    }
  });

  test('a malformed render reply completes with an error', () async {
    mockPlatform((call) => call.method == 'render' ? 'bad pixels' : reply(call));
    final PdfPlatformDocument document = await platform.openDocument(
      const PdfDocumentParams(filePath: 'a.pdf'),
    );
    await expectLater(
      document.render(region).pixels.timeout(const Duration(seconds: 2)),
      _throwsError(PdfDocumentError.internal),
    );
    await document.close();
  });

  test('reports a failed capability check as a document error', () async {
    mockPlatform((_) => throw PlatformException(code: 'other'));
    await expectLater(platform.isDocumentSupported(), _throwsError(PdfDocumentError.internal));
  });

  test('names errors, and unknown ones are internal', () async {
    String code = 'passwordIncorrect';
    mockPlatform((_) => throw PlatformException(code: code));
    const PdfDocumentParams params = PdfDocumentParams(filePath: 'a.pdf');
    await expectLater(
      platform.openDocument(params),
      _throwsError(PdfDocumentError.passwordIncorrect),
    );
    code = 'other';
    await expectLater(platform.openDocument(params), _throwsError(PdfDocumentError.internal));
  });

  test('is unsupported by an engine without the channel, and by older implementations', () async {
    for (final FlutterPdfViewPlatform each in <FlutterPdfViewPlatform>[
      platform,
      _OlderPlatform(),
    ]) {
      expect(await each.isDocumentSupported(), isFalse);
      await expectLater(
        each.openDocument(const PdfDocumentParams(filePath: 'a.pdf')),
        _throwsError(PdfDocumentError.unsupported),
      );
    }
  });
}
