import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_pdfview_rust/src/viewer/viewer_services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the Android decoder preserves RGBA on consecutive frames', (tester) async {
    await tester.runAsync(() async {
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
  });
}
