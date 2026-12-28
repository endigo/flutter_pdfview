// Reads the outline of a document with the real viewer.
//
//   flutter test integration_test/outline_test.dart

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'viewer_frames.dart';

/// Which Android engine the example was built with; see text_layer_test.dart.
const String androidEngine = String.fromEnvironment('PDFVIEW_ENGINE', defaultValue: 'androidx');

bool get isAndroid => !kIsWeb && Platform.isAndroid;

/// The outline of demo-outline.pdf; see scripts/make_outline_pdf.py.
const List<PdfOutlineEntry> expected = <PdfOutlineEntry>[
  PdfOutlineEntry(title: 'Cover', pageIndex: 0),
  PdfOutlineEntry(
    title: 'Trees',
    pageIndex: 1,
    target: Offset.zero,
    children: <PdfOutlineEntry>[
      PdfOutlineEntry(title: 'Oak', pageIndex: 2, target: Offset.zero),
      PdfOutlineEntry(title: 'Growth rings', pageIndex: 2, target: Offset(40, 300)),
    ],
  ),
  PdfOutlineEntry(
    title: 'Animals',
    children: <PdfOutlineEntry>[
      PdfOutlineEntry(
        title: 'Birds',
        pageIndex: 3,
        children: <PdfOutlineEntry>[
          PdfOutlineEntry(title: 'Owl', pageIndex: 4, target: Offset(50, 100)),
        ],
      ),
    ],
  ),
  PdfOutlineEntry(title: 'Index 索引', pageIndex: 5),
  PdfOutlineEntry(title: 'Website', uri: 'https://example.com/'),
];

/// AndroidPdfViewer tells neither places on a page nor web addresses.
List<PdfOutlineEntry> pagesOnly(List<PdfOutlineEntry> entries) => <PdfOutlineEntry>[
  for (final PdfOutlineEntry entry in entries)
    PdfOutlineEntry(
      title: entry.title,
      pageIndex: entry.pageIndex,
      children: pagesOnly(entry.children),
    ),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<PDFViewController> open(WidgetTester tester, String asset) async {
    PDFViewController? controller;
    bool rendered = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PDFView(
          key: ValueKey<String>(asset),
          source: PdfSource.asset(asset),
          onViewCreated: (PDFViewController c) => controller = c,
          onRender: (_) => rendered = true,
        ),
      ),
    );
    final DateTime deadline = DateTime.now().add(viewerTimeout);
    while (!rendered || controller == null) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'nothing was rendered');
      await tester.pump(const Duration(milliseconds: 50));
    }
    return controller!;
  }

  testWidgets('capabilities reflect the installed engine and device', (WidgetTester tester) async {
    final PDFViewController controller = await open(tester, 'assets/demo-outline.pdf');
    final PdfCapabilities caps = await controller.getCapabilities();
    expect(caps.supportsSearch, await controller.isTextLayerSupported());
    expect(caps.supportsSelection, caps.supportsSearch);
    expect(caps.supportsOutline, await controller.isOutlineSupported());
    expect(caps.supportsHorizontalPaging, !isAndroid || androidEngine != 'androidx');
    expect(caps.supportsDoublePage, !isAndroid || androidEngine != 'pdfium');
    expect(caps.supportsRtl, !isAndroid || androidEngine == 'rust');
  });

  testWidgets('getOutline returns the tree', (WidgetTester tester) async {
    final PDFViewController controller = await open(tester, 'assets/demo-outline.pdf');
    if (isAndroid && androidEngine == 'androidx') {
      expect(await controller.isOutlineSupported(), isFalse);
      await expectLater(controller.getOutline(), throwsUnsupportedError);
      return;
    }
    expect(await controller.isOutlineSupported(), isTrue);
    expect(
      await controller.getOutline(),
      isAndroid && androidEngine == 'pdfium' ? pagesOnly(expected) : expected,
    );
  });

  testWidgets('a document without an outline has an empty one', (WidgetTester tester) async {
    final PDFViewController controller = await open(tester, 'assets/demo-text.pdf');
    expect(await controller.getOutline(), isEmpty);
  }, skip: isAndroid && androidEngine == 'androidx');
}
