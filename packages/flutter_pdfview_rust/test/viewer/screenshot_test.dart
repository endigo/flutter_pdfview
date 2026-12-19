@TestOn('vm')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

Matcher failsWith(String code, [String? message]) => throwsA(
  isA<PlatformException>()
      .having((PlatformException e) => e.code, 'code', code)
      .having((PlatformException e) => e.message, 'message', contains(message ?? '')),
);

void main() {
  testWidgets('takes a screenshot at the device pixel ratio', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(devicePixelRatio: 2);
    await viewer.controller!.setPosition(const Offset(0, -300));
    await tester.pumpAndSettle();
    final int alive = viewer.decoder.alive;
    viewer.decoder.realSize = true;
    final Directory directory = Directory.systemTemp.createTempSync('pdfview_test');
    addTearDown(() => directory.deleteSync(recursive: true));
    await tester.runAsync(() async {
      final String path = await viewer.controller!.getScreenshot('${directory.path}/new/a.png');
      expect(File(path).isAbsolute, isTrue);
      final ui.Codec codec = await ui.instantiateImageCodec(File(path).readAsBytesSync());
      final ui.Image image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (800, 1200));
      final ByteData pixels = (await image.toByteData())!;
      // The fake pages are green, the gap between them is white.
      expect(pixels.getUint32(4 * (800 * 100 + 400)), 0x00FF00FF);
      expect(pixels.getUint32(4 * (800 * 608 + 400)), 0xFFFFFFFF);
      image.dispose();
      codec.dispose();
      await expectLater(viewer.controller!.getScreenshot(''), failsWith('FAIL', 'required'));
      await expectLater(viewer.controller!.getScreenshot('a.png'), failsWith('FAIL', 'directory'));
    });
    expect(viewer.decoder.alive, alive);
  });

  testWidgets('cannot take one before a document is open', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(password: 'x'));
    await viewer.pump();
    await expectLater(
      viewer.controller!.getScreenshot('/tmp/x.png'),
      failsWith('FAIL', 'not laid out'),
    );
  });
}
