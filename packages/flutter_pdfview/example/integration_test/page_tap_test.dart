// Taps on a page, including rotated and cropped ones.
//
// Only for the engines drawn by Flutter (web, desktop, flutter_pdfview_android_rust
// and flutter_pdfview_ios_rust): a test cannot touch the native viewers.
//
//   flutter test integration_test/page_tap_test.dart -d macos

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Which opt-in engine the example was built with; see text_layer_test.dart.
const String engine = String.fromEnvironment('PDFVIEW_ENGINE', defaultValue: 'androidx');

bool get isNative => !kIsWeb && (Platform.isAndroid || Platform.isIOS) && engine != 'rust';

/// Where the magenta square is on every page of demo-outline.pdf, and how wide
/// the page is, as shown; see scripts/make_outline_pdf.py.
const List<(Offset, double)> squares = <(Offset, double)>[
  (Offset(106, 194), 400),
  (Offset(106, 194), 400),
  (Offset(106, 194), 400),
  (Offset(406, 106), 600),
  (Offset(56, 94), 300),
  (Offset(94, 274), 460),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a tap is reported in points of the page as shown', (WidgetTester tester) async {
    const double width = 300;
    PDFViewController? controller;
    final List<(int, Offset)> taps = <(int, Offset)>[];
    bool rendered = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: 400,
            child: PDFView(
              source: const PdfSource.asset('assets/demo-outline.pdf'),
              pageAlignment: PageAlignment.top,
              swipeHorizontal: true,
              onViewCreated: (PDFViewController c) => controller = c,
              onRender: (_) => rendered = true,
              onPageTap: (int page, Offset position) => taps.add((page, position)),
            ),
          ),
        ),
      ),
    );
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!rendered) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'nothing was rendered');
      await tester.pump(const Duration(milliseconds: 50));
    }
    for (int page = 0; page < squares.length; page++) {
      await controller!.setPage(page);
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final (Offset square, double pageWidth) = squares[page];
      taps.clear();
      await tester.tapAt(square * width / pageWidth);
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final (int tapped, Offset position) = taps.single;
      expect(tapped, page);
      expect((position - square).distance, lessThan(0.5), reason: 'page $page: $position');
    }
  }, skip: isNative);
}
