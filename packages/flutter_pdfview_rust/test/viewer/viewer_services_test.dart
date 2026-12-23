import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewer_services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> expectRgbaPreserved(WidgetTester tester) => tester.runAsync(() async {
    const services = ViewerServices();
    for (final red in [12, 34]) {
      final pixels = Uint8List.fromList([red, 56, 78, 255]);
      final image = await services.decodePixels(pixels, 1, 1);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        expect(data!.buffer.asUint8List(), pixels);
      } finally {
        image.dispose();
      }
    }
  });

  testWidgets('the decoder preserves RGBA on consecutive frames', (tester) async {
    await expectRgbaPreserved(tester);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('an iOS app in the background still decodes', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await expectRgbaPreserved(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
