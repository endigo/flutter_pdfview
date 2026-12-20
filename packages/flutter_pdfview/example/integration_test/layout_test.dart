// How pages are laid out: fitting after a resize.
//
//   flutter test integration_test/layout_test.dart

import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Five pages of 400 × 600 points.
const PdfSource _story = PdfSource.asset('assets/coast.pdf');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Pumps until [condition] holds; the native viewers report in real time.
  Future<void> until(
    WidgetTester tester,
    Future<bool> Function() condition, {
    String Function()? reason,
  }) async {
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!await condition()) {
      if (DateTime.now().isAfter(deadline)) fail(reason?.call() ?? 'timed out');
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Widget host(Size size, Widget child) => MaterialApp(
    home: Align(
      alignment: Alignment.topLeft,
      child: SizedBox.fromSize(size: size, child: child),
    ),
  );

  testWidgets('a fitted page still fits after the view grows', (WidgetTester tester) async {
    Future<double> scaleOf(Key key, List<Size> sizes) async {
      PDFViewController? controller;
      bool rendered = false;
      for (final Size size in sizes) {
        await tester.pumpWidget(
          host(
            size,
            PDFView(
              key: key,
              source: _story,
              onViewCreated: (PDFViewController c) => controller = c,
              onRender: (_) => rendered = true,
            ),
          ),
        );
        await until(tester, () async => rendered && controller != null);
        // Let the native layout settle.
        for (int i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      return controller!.getScale();
    }

    const Size small = Size(260, 420);
    const Size large = Size(340, 420);
    final double fresh = await scaleOf(const ValueKey<String>('fresh'), <Size>[large]);
    final double grown = await scaleOf(const ValueKey<String>('grown'), <Size>[small, large]);
    expect(grown, closeTo(fresh, fresh * 0.005));
    final double shrunk = await scaleOf(const ValueKey<String>('shrunk'), <Size>[large, small]);
    final double freshSmall = await scaleOf(const ValueKey<String>('fresh small'), <Size>[small]);
    expect(shrunk, closeTo(freshSmall, freshSmall * 0.005));
  });
}
