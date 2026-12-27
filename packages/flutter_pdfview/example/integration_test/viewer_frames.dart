import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// PDFKit finishes layout on the next run loop. The Flutter viewer settles
/// zoom after 150 ms. Neither is tracked by pumpAndSettle.
Future<void> settleViewer(WidgetTester tester, {bool rotating = false}) async {
  final int frames = !rotating && (Platform.isIOS || Platform.isMacOS) ? 4 : 20;
  for (int i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
