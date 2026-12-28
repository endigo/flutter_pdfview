// Draws pages without a viewer, with the real engine, and checks the pixels.
//
//   flutter test integration_test/pdf_document_test.dart -d macos

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'viewer_frames.dart';

/// See password_test.dart.
const bool canOpenWithPassword = bool.fromEnvironment(
  'PDFVIEW_EXPECT_PASSWORD_OPEN',
  defaultValue: true,
);

const Color sky = Color(0xFFFFB082);
const Color paper = Color(0xFFFFF9EC);
const Color magenta = Color(0xFFFF00FF);
const Color white = Color(0xFFFFFFFF);

/// Where the magenta square of 12 points is on some pages of demo-outline.pdf, as
/// shown: a plain, a rotated, a cropped, and a rotated and cropped page. See
/// scripts/make_outline_pdf.py.
const Map<int, Offset> squares = <int, Offset>{
  0: Offset(106, 194),
  3: Offset(406, 106),
  4: Offset(56, 94),
  5: Offset(94, 274),
};

/// Compares a color with some room for how engines round and convert it.
Matcher closeToColor(Color expected) => predicate<Color>(
  (Color color) =>
      (color.r - expected.r).abs() < 0.04 &&
      (color.g - expected.g).abs() < 0.04 &&
      (color.b - expected.b).abs() < 0.04 &&
      color.a == 1,
  'close to $expected',
);

/// An image whose pixels can be read.
class Drawing {
  Drawing(this.width, this.height, this._pixels);

  static Future<Drawing> of(PdfPageRender render) async {
    final ui.Image image = (await render.image)!;
    final ByteData pixels = (await image.toByteData())!;
    final Drawing drawing = Drawing(image.width, image.height, pixels);
    image.dispose();
    return drawing;
  }

  final int width;
  final int height;
  final ByteData _pixels;

  Color at(int x, int y) {
    final int rgba = _pixels.getUint32((y * width + x) * 4);
    return Color((rgba >> 8) | ((rgba & 0xFF) << 24));
  }
}

Matcher failsWith(PdfDocumentError error) => throwsA(
  isA<PdfDocumentException>().having((PdfDocumentException e) => e.error, 'error', error),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  void testDocument(String description, WidgetTesterCallback body, {bool skip = false}) {
    testWidgets(description, (WidgetTester tester) async {
      if (!await PdfDocument.isSupported()) {
        markTestSkipped('This engine draws pages only in a viewer.');
        return;
      }
      await body(tester);
    }, skip: skip);
  }

  Future<PdfDocument> open(String name, {String? password}) async {
    final PdfDocument document = await PdfDocument.open(
      PdfSource.asset('assets/$name'),
      password: password,
    );
    addTearDown(document.close);
    return document;
  }

  testDocument('draws a page at the size asked for', (WidgetTester tester) async {
    final PdfDocument document = await open('coast.pdf');
    expect(document.pageCount, 5);
    expect(document.pageSize(0), const Size(400, 600));

    final Drawing half = await Drawing.of(document.render(0, width: 200));
    expect((half.width, half.height), (200, 300));
    expect(half.at(3, 3), closeToColor(sky));
    expect(half.at(3, 296), closeToColor(paper));

    final Drawing fitted = await Drawing.of(document.render(0, width: 5000, height: 900));
    expect((fitted.width, fitted.height), (600, 900));
    expect(fitted.at(8, 8), closeToColor(sky));
    expect(fitted.at(8, 890), closeToColor(paper));
  });

  testDocument('draws a crop, also of rotated and cropped pages', (WidgetTester tester) async {
    final PdfDocument document = await open('demo-outline.pdf');
    expect(document.pageSize(0), const Size(400, 600));
    expect(document.pageSize(3), const Size(600, 400));
    expect(document.pageSize(4), const Size(300, 400));
    expect(document.pageSize(5), const Size(460, 360));
    for (final MapEntry<int, Offset>(key: int page, value: Offset center) in squares.entries) {
      final Drawing inside = await Drawing.of(
        document.render(
          page,
          width: 40,
          crop: Rect.fromCenter(center: center, width: 8, height: 8),
        ),
      );
      expect((inside.width, inside.height), (40, 40));
      for (final (int x, int y) in <(int, int)>[(1, 1), (38, 1), (20, 20), (1, 38), (38, 38)]) {
        expect(inside.at(x, y), closeToColor(magenta), reason: 'page $page at ($x, $y)');
      }
      final Drawing around = await Drawing.of(
        document.render(page, crop: Rect.fromCenter(center: center, width: 20, height: 20)),
      );
      expect((around.width, around.height), (20, 20));
      expect(around.at(10, 10), closeToColor(magenta), reason: 'page $page');
      expect(around.at(1, 1), closeToColor(white), reason: 'page $page');
      expect(around.at(18, 18), closeToColor(white), reason: 'page $page');
    }
  });

  testDocument('has the color of the paper beyond the page', (WidgetTester tester) async {
    final PdfDocument document = await open('demo-text.pdf');
    const Rect corner = Rect.fromLTWH(-10, -10, 20, 20);
    for (final (PdfColorMode mode, Color expected) in <(PdfColorMode, Color)>[
      (PdfColorMode.light, white),
      (PdfColorMode.dark, const Color(0xFF000000)),
      (PdfColorMode.sepia, const Color(0xFFF4ECD8)),
    ]) {
      final Drawing drawing = await Drawing.of(document.render(0, crop: corner, colorMode: mode));
      expect(drawing.at(2, 2), closeToColor(expected), reason: '${mode.name}, beyond the page');
      expect(drawing.at(17, 17), closeToColor(expected), reason: '${mode.name}, on the page');
    }
  });

  testDocument('opens a protected document with its password only', (WidgetTester tester) async {
    await expectLater(open('demo-protected.pdf'), failsWith(PdfDocumentError.passwordMissing));
    await expectLater(
      open('demo-protected.pdf', password: ''),
      failsWith(PdfDocumentError.passwordMissing),
    );
    await expectLater(
      open('demo-protected.pdf', password: 'wrong'),
      failsWith(PdfDocumentError.passwordIncorrect),
    );
    final PdfDocument document = await open('demo-protected.pdf', password: 'hunter2');
    expect(document.pageCount, 2);
    final Drawing page = await Drawing.of(document.render(1, width: 100));
    expect(page.at(1, 1), closeToColor(white));
  }, skip: !canOpenWithPassword);

  testDocument('says what is wrong with a document', (WidgetTester tester) async {
    await expectLater(open('corrupted.pdf'), failsWith(PdfDocumentError.invalid));
    await expectLater(open('not-there.pdf'), failsWith(PdfDocumentError.notFound));
  });

  testDocument('opens bytes, which stay usable', (WidgetTester tester) async {
    final ByteData asset = await DefaultAssetBundle.of(
      tester.element(find.byType(View)),
    ).load('assets/coast.pdf');
    final PdfSource source = PdfSource.bytes(asset.buffer.asUint8List());
    for (int i = 0; i < 2; i++) {
      final PdfDocument document = await PdfDocument.open(source);
      expect(document.pageCount, 5);
      await document.close();
    }
  });

  testDocument('closing during renders ends them, and later ones fail', (
    WidgetTester tester,
  ) async {
    for (final Duration delay in const <Duration>[
      Duration.zero,
      Duration(milliseconds: 5),
      Duration(milliseconds: 50),
    ]) {
      final PdfDocument document = await open('demo.pdf');
      final List<PdfPageRender> renders = <PdfPageRender>[
        for (int page = 0; page < document.pageCount; page++) document.render(page, width: 1000),
      ];
      await Future<void>.delayed(delay);
      await document.close();
      final List<ui.Image?> images = await Future.wait(
        renders.map((PdfPageRender render) => render.image),
      ).timeout(const Duration(seconds: 10));
      for (final ui.Image? image in images) {
        image?.dispose();
      }
      await expectLater(document.render(0).image, failsWith(PdfDocumentError.invalidArgument));
    }
  });

  testDocument('a cancelled render has no image', (WidgetTester tester) async {
    final PdfDocument document = await open('demo.pdf');
    final PdfPageRender render = document.render(0, width: 1000)..cancel();
    expect(await render.image, isNull);
  });

  testDocument('a thumbnail shows the page', (WidgetTester tester) async {
    final PdfDocument document = await open('coast.pdf');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(width: 100, child: PdfPageThumbnail(document: document, pageIndex: 0)),
        ),
      ),
    );
    final DateTime deadline = DateTime.now().add(viewerTimeout);
    while (find.byType(RawImage).evaluate().isEmpty) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'nothing was drawn');
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getSize(find.byType(RawImage)), const Size(100, 150));
    expect(
      tester.widget<RawImage>(find.byType(RawImage)).image!.width,
      (100 * tester.view.devicePixelRatio).round(),
    );
  });
}
