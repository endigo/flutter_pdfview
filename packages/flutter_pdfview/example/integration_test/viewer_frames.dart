import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter_test/flutter_test.dart';

/// How long to wait for a viewer: the first document after a simulator starts can
/// take half a minute on a busy Mac.
const Duration viewerTimeout = Duration(seconds: 60);

/// PDFKit finishes layout on the next run loop. The Flutter viewer settles
/// zoom after 150 ms. Neither is tracked by pumpAndSettle.
Future<void> settleViewer(
  WidgetTester tester, {
  bool rotating = false,
  bool afterTap = false,
}) async {
  final bool shortWait = !rotating && !kIsWeb && (Platform.isIOS || Platform.isMacOS);
  if (shortWait && afterTap) await tester.pump(kDoubleTapTimeout);
  final int frames = shortWait ? 4 : 20;
  for (int i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
