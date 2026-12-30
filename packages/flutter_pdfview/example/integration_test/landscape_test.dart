// Pages on a phone that is turned on its side.
//
//   flutter test integration_test/landscape_test.dart -d <iPhone simulator>

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'colored_pages.dart';
import 'viewer_frames.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pages use the whole width of a phone in landscape', (WidgetTester tester) async {
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
    ]);
    // An iPad may stay as it is, and has no safe area at the sides.
    await settleViewer(tester, rotating: true);
    final Uint8List data = coloredPages(List<Size>.filled(4, const Size(400, 600)));
    for (final PdfPageMode pageMode in <PdfPageMode>[PdfPageMode.single, PdfPageMode.double]) {
      PDFViewController? controller;
      bool rendered = false;
      await tester.pumpWidget(
        MaterialApp(
          home: PDFView(
            key: ValueKey<PdfPageMode>(pageMode),
            pdfData: data,
            swipeHorizontal: true,
            pageMode: pageMode,
            onViewCreated: (PDFViewController c) => controller = c,
            onRender: (_) => rendered = true,
          ),
        ),
      );
      await until(tester, () async => rendered && controller != null);
      await settleViewer(tester);
      for (final int page in <int>[0, 2]) {
        await controller!.setPage(page);
        await settleViewer(tester);
        final Size size = tester.getSize(find.byType(PDFView));
        final List<({double left, double right})> shown = await pagesShown(controller!, size);
        final String reason = '$pageMode, page $page of $size: $shown';
        expect(shown, hasLength(pageMode == PdfPageMode.single ? 1 : 2), reason: reason);
        expect(shown.first.left, lessThan(10), reason: reason);
        expect(shown.last.right, greaterThan(size.width - 10), reason: reason);
      }
    }
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
    await settleViewer(tester, rotating: true);
  }, skip: !Platform.isIOS);
}
