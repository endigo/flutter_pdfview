@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/viewer/platform/platform_files_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'fake_engine.dart';
import 'viewer_tester.dart';

void main() {
  testWidgets('releases the asset after unlocking and leaves caller bytes intact', (tester) async {
    final asset = Uint8List.fromList([1, 2, 3]).toJS.toDart;
    final messenger = tester.binding.defaultBinaryMessenger;
    int loads = 0;
    messenger.setMockMessageHandler('flutter/assets', (_) async {
      loads++;
      return ByteData.sublistView(asset);
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    final viewer = ViewerTester(tester, engine: FakeEngine(password: 'secret'));
    await viewer.pump(
      params: PdfViewCreationParams(assetPath: 'locked.pdf', settings: PdfViewSettings()),
    );
    expect(await viewer.controller!.unlock('wrong'), isFalse);
    expect(asset, [1, 2, 3]);
    expect(await viewer.controller!.unlock('secret'), isTrue);
    expect(loads, 1);
    expect(asset.buffer.toJS.toDart.lengthInBytes, 0);

    final caller = Uint8List.fromList([1, 2, 3]).toJS.toDart;
    await ViewerTester(tester).pump(
      params: PdfViewCreationParams(pdfData: caller, settings: PdfViewSettings()),
    );
    expect(caller, [1, 2, 3]);
  });

  test('fetches data and blob URLs', () async {
    expect(await readDocumentFile('data:application/pdf;base64,AQID'), <int>[1, 2, 3]);
    final web.Blob blob = web.Blob(
      <JSAny>[
        Uint8List.fromList(<int>[4, 5]).toJS,
      ].toJS,
    );
    final String url = web.URL.createObjectURL(blob);
    expect(await readDocumentFile(url), <int>[4, 5]);
    web.URL.revokeObjectURL(url);
    await expectLater(
      readDocumentFile(url),
      throwsA(predicate((Object e) => '$e'.contains('Could not fetch'))),
    );
  });

  test('reports an HTTP error', () {
    final String url = web.URL('/no-such-file.pdf', web.window.location.href).href;
    expect(readDocumentFile(url), throwsA(predicate((Object e) => '$e'.contains('HTTP status'))));
  });

  testWidgets('a file path is an error in a browser', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(
      params: PdfViewCreationParams(filePath: '/tmp/a.pdf', settings: PdfViewSettings()),
    );
    expect(viewer.events.last, contains('A browser cannot open the file path /tmp/a.pdf'));
  });

  testWidgets('a screenshot has no file to go to', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    expect(await viewer.controller!.getScreenshot('/tmp/a.png'), '');
  });
}
