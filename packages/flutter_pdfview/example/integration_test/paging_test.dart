// Horizontal paging with real gestures, in the viewer that is a Flutter widget:
// web, desktop, and phones with flutter_pdfview_android_rust or
// flutter_pdfview_ios_rust. Flutter's test gestures do not reach the platform
// views that the other engines use.
//
//   flutter test integration_test/paging_test.dart

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'viewer_frames.dart';

/// Which opt-in engine the example was built with; see text_layer_test.dart.
const String engine = String.fromEnvironment('PDFVIEW_ENGINE', defaultValue: 'androidx');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a swipe turns one page each way', (WidgetTester tester) async {
    final List<int?> pages = <int?>[];
    bool rendered = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PDFView(
            source: const PdfSource.asset('assets/demo-text.pdf'),
            swipeHorizontal: true,
            onRender: (_) => rendered = true,
            onPageChanged: (int? page, _) => pages.add(page),
          ),
        ),
      ),
    );
    Future<void> until(bool Function() condition) async {
      final DateTime deadline = DateTime.now().add(viewerTimeout);
      while (!condition() && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(condition(), isTrue, reason: 'pages: $pages');
    }

    await until(() => rendered);
    // Most of the page, so that the result does not depend on the speed: on a
    // slow machine the finger seems to stop before it lifts.
    final Offset swipe = Offset(tester.getSize(find.byType(PDFView)).width * 0.7, 0);
    await tester.drag(find.byType(PDFView), -swipe);
    await until(() => pages.isNotEmpty && pages.last == 1);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PDFView), swipe);
    await until(() => pages.last == 0);
    expect(pages, isNot(contains(2)));
  }, skip: (Platform.isAndroid || Platform.isIOS) && engine != 'rust');
}
