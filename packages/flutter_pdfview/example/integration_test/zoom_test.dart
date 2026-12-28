// The place in the document stays the same when the zoom changes, and when the
// view is resized, which fits the pages again.
//
//   flutter test integration_test/zoom_test.dart

import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'viewer_frames.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  PDFViewController? controller;
  bool rendered = false;
  final List<int?> reported = <int?>[];

  setUp(() {
    controller = null;
    rendered = false;
    reported.clear();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Shows a document of 36 pages of 612 × 792 points in a view of [size].
  Future<void> show(WidgetTester tester, Size size) async {
    await tester.pumpWidget(
      MaterialApp(
        home: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: size.width,
          maxWidth: size.width,
          minHeight: size.height,
          maxHeight: size.height,
          child: PDFView(
            source: const PdfSource.asset('assets/demo.pdf'),
            onViewCreated: (PDFViewController c) => controller = c,
            onRender: (_) => rendered = true,
            onPageChanged: (int? page, _) => reported.add(page),
          ),
        ),
      ),
    );
    final DateTime deadline = DateTime.now().add(viewerTimeout);
    while (!rendered || controller == null) {
      if (DateTime.now().isAfter(deadline)) fail('the document did not open');
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle(tester);
  }

  testWidgets('setScale keeps the page', (WidgetTester tester) async {
    // A fitted page is higher than the view, so that only one is in the middle.
    await show(tester, const Size(300, 300));
    await controller!.setPage(20);
    await settle(tester);
    expect(await controller!.getCurrentPage(), 20);
    reported.clear();

    final double fitted = await controller!.getScale();
    for (final double factor in <double>[2.5, 1.5, 1]) {
      await controller!.setScale(fitted * factor);
      await settle(tester);
      expect(await controller!.getScale(), closeTo(fitted * factor, fitted * 0.02));
      expect(await controller!.getCurrentPage(), 20, reason: 'at $factor, reported $reported');
    }
    expect(reported, isEmpty);
  });

  testWidgets('a resize keeps the page and fits it again', (WidgetTester tester) async {
    const Size portrait = Size(200, 260);
    const Size landscape = Size(390, 260);
    await show(tester, portrait);
    final double fitted = await controller!.getScale();
    await controller!.setPage(20);
    await settle(tester);
    reported.clear();

    for (final Size size in <Size>[landscape, portrait, landscape, portrait]) {
      await show(tester, size);
      expect(await controller!.getCurrentPage(), 20, reason: '$size, reported $reported');
      expect(reported, isEmpty, reason: 'the reader did not turn a page');
      final Offset position = await controller!.getPosition();
      expect(
        position.dx,
        closeTo(0, 1),
        reason: 'a fitted page has nothing to scroll sideways at $size',
      );
    }
    expect(await controller!.getScale(), closeTo(fitted, fitted * 0.02));
  });
}
