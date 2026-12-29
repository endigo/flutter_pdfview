// How pages are laid out and colored: fitting after a resize, two pages side by
// side, right to left, page changes without a slide, and sepia.
//
//   flutter test integration_test/layout_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import 'viewer_frames.dart';

/// Which opt-in engine the example was built with; see text_layer_test.dart.
const String engine = String.fromEnvironment('PDFVIEW_ENGINE', defaultValue: 'androidx');

final bool isPdfKit = Platform.isIOS && engine != 'rust';

/// "Version 26.5 (Build …)" → 26.
final int _iosVersion = int.parse(
  RegExp(r'\d+').firstMatch(Platform.operatingSystemVersion)!.group(0)!,
);

/// Five pages of 400 × 600 points.
const PdfSource _story = PdfSource.asset('assets/coast.pdf');

/// A document with a page of each of [sizes], in points: red, blue, red, …
Uint8List _coloredPages(List<Size> sizes) {
  final StringBuffer pdf = StringBuffer('%PDF-1.4\n');
  final List<int> offsets = <int>[];
  void object(String body) {
    offsets.add(pdf.length);
    pdf.write('${offsets.length} 0 obj\n$body\nendobj\n');
  }

  object('<</Type/Catalog/Pages 2 0 R>>');
  final String kids = <String>[for (int i = 0; i < sizes.length; i++) '${3 + 2 * i} 0 R'].join(' ');
  object('<</Type/Pages/Count ${sizes.length}/Kids[$kids]>>');
  for (int i = 0; i < sizes.length; i++) {
    final String box = '0 0 ${sizes[i].width} ${sizes[i].height}';
    object('<</Type/Page/Parent 2 0 R/MediaBox[$box]/Contents ${4 + 2 * i} 0 R>>');
    final String fill = '${i.isEven ? '1 0 0' : '0 0 1'} rg $box re f';
    object('<</Length ${fill.length}>>stream\n$fill\nendstream');
  }
  final int xref = pdf.length;
  pdf.write('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final int offset in offsets) {
    pdf.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  pdf.write('trailer<</Size ${offsets.length + 1}/Root 1 0 R>>\nstartxref\n$xref\n%%EOF\n');
  return ascii.encode(pdf.toString());
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Pumps until [condition] holds; the native viewers report in real time.
  Future<void> until(
    WidgetTester tester,
    Future<bool> Function() condition, {
    String Function()? reason,
  }) async {
    final DateTime deadline = DateTime.now().add(viewerTimeout);
    while (!await condition()) {
      if (DateTime.now().isAfter(deadline)) fail(reason?.call() ?? 'timed out');
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Gives [child] exactly [size], also when that is wider than the screen.
  Widget host(Size size, Widget child) => MaterialApp(
    home: OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: size.width,
      maxWidth: size.width,
      minHeight: size.height,
      maxHeight: size.height,
      child: child,
    ),
  );

  /// Where the red and blue pages of [_coloredPages] are across the middle of a
  /// view of [size], from left to right.
  Future<List<({double left, double right})>> pagesShown(
    PDFViewController controller,
    Size size,
  ) async {
    final Directory directory = await getTemporaryDirectory();
    final String path = await controller.getScreenshot('${directory.path}/pages.png');
    final ui.Codec codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
    final ui.Image image = (await codec.getNextFrame()).image;
    final ByteData pixels = (await image.toByteData())!;
    final double scale = image.width / size.width;
    final int row = 4 * image.width * (image.height ~/ 2);
    final List<({double left, double right})> pages = <({double left, double right})>[];
    int start = 0;
    String previous = '';
    for (int x = 0; x <= image.width; x++) {
      String color = '';
      if (x < image.width) {
        final int red = pixels.getUint8(row + 4 * x);
        final int green = pixels.getUint8(row + 4 * x + 1);
        final int blue = pixels.getUint8(row + 4 * x + 2);
        if (green < 100 && (red - blue).abs() > 100) color = red > blue ? 'red' : 'blue';
      }
      if (color == previous) continue;
      if (previous != '') pages.add((left: start / scale, right: x / scale));
      start = x;
      previous = color;
    }
    image.dispose();
    codec.dispose();
    return pages;
  }

  testWidgets('a pair is shown whole, also after a change of the mode', (
    WidgetTester tester,
  ) async {
    // The last page has no partner; in the second document it is wider.
    final Map<double, Uint8List> documents = <double, Uint8List>{
      for (final double last in <double>[400, 800])
        last: _coloredPages(<Size>[...List<Size>.filled(4, const Size(400, 600)), Size(last, 600)]),
    };
    for (final (bool horizontal, bool animate, double lastWidth) in <(bool, bool, double)>[
      (false, true, 400),
      (false, true, 800),
      (true, true, 800),
      (true, false, 800),
    ]) {
      // Lower than a row, where the rows are below each other.
      final Size size = Size(360, horizontal ? 500 : 240);
      for (final FitPolicy fit in <FitPolicy>[FitPolicy.WIDTH, FitPolicy.BOTH]) {
        for (final int spacing in <int>[8, 40]) {
          final String reason =
              'horizontal: $horizontal, animate: $animate, last: $lastWidth, $fit, $spacing';
          PDFViewController? controller;
          bool rendered = false;
          Future<void> show(PdfPageMode pageMode) async {
            await tester.pumpWidget(
              host(
                size,
                PDFView(
                  key: ValueKey<String>(reason),
                  pdfData: documents[lastWidth],
                  swipeHorizontal: horizontal,
                  animatePageChanges: animate,
                  fitPolicy: fit,
                  spacing: spacing,
                  pageMode: pageMode,
                  onViewCreated: (PDFViewController c) => controller = c,
                  onRender: (_) => rendered = true,
                ),
              ),
            );
            await until(tester, () async => rendered && controller != null);
            await settleViewer(tester);
          }

          await show(PdfPageMode.single);
          await show(PdfPageMode.double);
          final List<({double left, double right})> pair = await pagesShown(controller!, size);
          expect(pair, hasLength(2), reason: '$reason: $pair');
          final double width = pair.first.right - pair.first.left;
          expect(pair.last.right - pair.last.left, closeTo(width, 1.5), reason: '$reason: $pair');
          // Scrolling rows are as wide as the widest pages of the document need.
          if (horizontal || lastWidth == 400) {
            expect(pair.first.left, closeTo(size.width - pair.last.right, 2), reason: reason);
          }
          if (horizontal || lastWidth == 400 && fit == FitPolicy.WIDTH) {
            // Nothing but the gaps is left over.
            expect(width, greaterThan((size.width - 3 * spacing) / 2 - 2), reason: reason);
          }
          if (!horizontal) continue;

          await controller!.setPage(4);
          await settleViewer(tester);
          final double scale = await controller!.getScale();
          final List<({double left, double right})> last = await pagesShown(controller!, size);
          expect(last, hasLength(1), reason: '$reason: $last');
          expect(last.single.left, closeTo(size.width - last.single.right, 2), reason: reason);
          if (isPdfKit) {
            // As wide as one page of a pair of its own size. Pairs that do not
            // slide have wider margins at the sides, and before iOS 27 none do.
            final bool slides = animate && _iosVersion >= 27;
            final double widthOfPair = 1600 + (slides ? 2 : 3) * spacing.toDouble();
            expect(scale, closeTo(size.width / widthOfPair, 0.002), reason: reason);
          }
        }
      }
    }
  }, skip: Platform.isAndroid);

  testWidgets('pages use the whole width of a phone in landscape', (WidgetTester tester) async {
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
    ]);
    // An iPad may stay as it is, and has no safe area at the sides.
    await settleViewer(tester, rotating: true);
    final Uint8List data = _coloredPages(List<Size>.filled(4, const Size(400, 600)));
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
        await settleViewer(tester);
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

  testWidgets('pages of different sizes are each fitted', (WidgetTester tester) async {
    for (final bool animate in <bool>[true, false]) {
      PDFViewController? controller;
      bool rendered = false;
      await tester.pumpWidget(
        host(
          const Size(360, 500),
          PDFView(
            key: ValueKey<bool>(animate),
            source: const PdfSource.asset('assets/demo-outline.pdf'),
            swipeHorizontal: true,
            animatePageChanges: animate,
            onViewCreated: (PDFViewController c) => controller = c,
            onRender: (_) => rendered = true,
          ),
        ),
      );
      await until(tester, () async => rendered && controller != null);
      await settleViewer(tester);
      // Pages 3 and 4 are 600 and 300 points wide, the others 400.
      for (final (int page, double width) in <(int, double)>[(3, 600), (4, 300), (1, 400)]) {
        await controller!.setPage(page);
        await settleViewer(tester);
        expect(
          await controller!.getScale(),
          closeTo(isPdfKit ? 360 / width : 1, 0.02),
          reason: 'page $page',
        );
      }
    }
  }, skip: !Platform.isIOS);

  testWidgets('a long document opens far from its start', (WidgetTester tester) async {
    const int page = 1200;
    const Size size = Size(360, 500);
    PDFViewController? controller;
    bool rendered = false;
    await tester.pumpWidget(
      host(
        size,
        PDFView(
          pdfData: _coloredPages(List<Size>.filled(1500, const Size(400, 600))),
          defaultPage: page,
          onViewCreated: (PDFViewController c) => controller = c,
          onRender: (_) => rendered = true,
        ),
      ),
    );
    await until(tester, () async => rendered && controller != null);
    if (!await controller!.isPagePositionSupported()) {
      return markTestSkipped('This engine cannot tell where a page is.');
    }
    const PdfPagePosition middle = PdfPagePosition(pageIndex: page, position: Offset(200, 300));
    Offset? place;
    await until(tester, () async {
      place = await controller!.pageToView(middle);
      return place != null && (Offset.zero & size).contains(place!);
    }, reason: () => 'the middle of page $page is at $place');
    expect(await controller!.getCurrentPage(), page);
  });

  testWidgets('page mode and direction change in place and keep the page', (
    WidgetTester tester,
  ) async {
    for (final bool horizontal in <bool>[false, true]) {
      final List<int?> pages = <int?>[];
      final List<PDFViewController> controllers = <PDFViewController>[];
      Future<void> show({PdfPageMode pageMode = PdfPageMode.single, bool rtl = false}) async {
        await tester.pumpWidget(
          host(
            const Size(360, 500),
            PDFView(
              key: ValueKey<bool>(horizontal),
              source: _story,
              swipeHorizontal: horizontal,
              pageMode: pageMode,
              rtl: rtl,
              defaultPage: 3,
              onViewCreated: controllers.add,
              onPageChanged: (int? page, _) => pages.add(page),
            ),
          ),
        );
        await settleViewer(tester);
      }

      Future<void> expectPage(int page) => until(
        tester,
        () async => await controllers.last.getCurrentPage() == page && pages.last == page,
        reason: () => 'expected page $page, got $pages (horizontal: $horizontal)',
      );

      await show(pageMode: PdfPageMode.double);
      await until(tester, () async => pages.isNotEmpty);
      // The second page of a pair is current after a jump to it.
      await expectPage(3);
      for (final int page in <int>[2, 1, 0, 3]) {
        expect(await controllers.single.setPage(page), isTrue);
        await expectPage(page);
      }
      await show();
      await expectPage(3);
      await show(pageMode: PdfPageMode.double, rtl: true);
      await expectPage(3);
      await controllers.single.setPage(4);
      await expectPage(4);
      await show(rtl: true);
      await expectPage(4);
      await controllers.single.setPage(1);
      await expectPage(1);
      await show();
      await expectPage(1);
      for (int i = 1; i < pages.length; i++) {
        expect(pages[i], isNot(pages[i - 1]), reason: 'reported twice in $pages');
      }
      expect(controllers, hasLength(1), reason: 'the view was created again');
    }
  });

  testWidgets('page changes without a slide keep the page and the fit', (
    WidgetTester tester,
  ) async {
    for (final PdfPageMode pageMode in <PdfPageMode>[PdfPageMode.single, PdfPageMode.double]) {
      final List<int?> pages = <int?>[];
      final List<PDFViewController> controllers = <PDFViewController>[];
      Future<void> show({required bool animate}) async {
        await tester.pumpWidget(
          host(
            const Size(360, 500),
            PDFView(
              key: ValueKey<PdfPageMode>(pageMode),
              source: _story,
              swipeHorizontal: true,
              animatePageChanges: animate,
              pageMode: pageMode,
              defaultPage: 2,
              onViewCreated: controllers.add,
              onPageChanged: (int? page, _) => pages.add(page),
            ),
          ),
        );
        await settleViewer(tester);
      }

      Future<void> expectPage(int page) => until(
        tester,
        () async => await controllers.last.getCurrentPage() == page && pages.last == page,
        reason: () => 'expected page $page, got $pages ($pageMode)',
      );

      await show(animate: false);
      await until(tester, () async => pages.isNotEmpty);
      await expectPage(2);
      final double scale = await controllers.single.getScale();
      // The last page of the story has no partner, and still fits like a pair.
      for (final int page in <int>[4, 0, 1]) {
        expect(await controllers.single.setPage(page), isTrue);
        await expectPage(page);
        await settleViewer(tester);
        expect(await controllers.single.getScale(), closeTo(scale, scale * 0.01));
      }
      await show(animate: true);
      await expectPage(1);
      await show(animate: false);
      await expectPage(1);
      expect(await controllers.single.getScale(), closeTo(scale, scale * 0.002));
      expect(controllers, hasLength(1), reason: 'the view was created again');
    }
  });

  testWidgets('all pairs of a short document can be current', (WidgetTester tester) async {
    PDFViewController? controller;
    final List<int?> pages = <int?>[];
    await tester.pumpWidget(
      host(
        // Wide enough for pairs, and tall enough for the whole document.
        const Size(300, 800),
        PDFView(
          source: _story,
          pageMode: PdfPageMode.double,
          onViewCreated: (PDFViewController c) => controller = c,
          onPageChanged: (int? page, _) => pages.add(page),
        ),
      ),
    );
    await until(tester, () async => controller != null && pages.isNotEmpty);
    await settleViewer(tester);
    expect(pages, <int>[0]);
    for (final int page in <int>[3, 4, 1]) {
      await controller!.setPage(page);
      await settleViewer(tester);
      expect(await controller!.getCurrentPage(), page);
    }
    expect(pages, <int>[0, 3, 4, 1]);
    // AndroidPdfViewer shows one page at a time.
  }, skip: Platform.isAndroid && engine == 'pdfium');

  testWidgets('a pair fits the view, and auto follows its width', (WidgetTester tester) async {
    for (final bool horizontal in <bool>[false, true]) {
      PDFViewController? controller;
      bool rendered = false;
      // PDFKit's scale is in pixels per point, with 4 points around each page.
      Future<void> expectScale(double width, double pointsPerRow) async {
        await tester.pumpWidget(
          host(
            Size(width, 900),
            PDFView(
              key: ValueKey<bool>(horizontal),
              source: _story,
              swipeHorizontal: horizontal,
              pageMode: PdfPageMode.auto,
              onViewCreated: (PDFViewController c) => controller = c,
              onRender: (_) => rendered = true,
            ),
          ),
        );
        await until(tester, () async => rendered && controller != null);
        await settleViewer(tester);
        expect(
          await controller!.getScale(),
          closeTo(isPdfKit ? width / pointsPerRow : 1, 0.02),
          reason: '$width wide, horizontal: $horizontal',
        );
      }

      await expectScale(590, 400);
      await expectScale(620, 816);
      await expectScale(700, 816);
      await expectScale(500, 400);
    }
  }, skip: !Platform.isIOS);

  testWidgets('sepia gives white paper the same color everywhere', (WidgetTester tester) async {
    PDFViewController? controller;
    bool rendered = false;
    Future<void> show(PdfColorMode colorMode) async {
      await tester.pumpWidget(
        host(
          const Size(360, 500),
          PDFView(
            source: const PdfSource.asset('assets/demo-text.pdf'),
            colorMode: colorMode,
            onViewCreated: (PDFViewController c) => controller = c,
            onRender: (_) => rendered = true,
          ),
        ),
      );
      await until(tester, () async => rendered && controller != null);
      await settleViewer(tester);
    }

    final Directory directory = await getTemporaryDirectory();
    // A place in the margin of the first page.
    Future<List<int>> paper() async {
      final String path = await controller!.getScreenshot('${directory.path}/sepia.png');
      final ui.Codec codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
      final ui.Image image = (await codec.getNextFrame()).image;
      final int x = image.width * 10 ~/ 360;
      final int y = image.height * 60 ~/ 500;
      final int color = (await image.toByteData())!.getUint32(4 * (image.width * y + x));
      image.dispose();
      codec.dispose();
      return <int>[color >> 24 & 0xFF, color >> 16 & 0xFF, color >> 8 & 0xFF];
    }

    Future<void> expectPaper(PdfColorMode colorMode, List<int> expected) async {
      await show(colorMode);
      final List<int> actual = await paper();
      for (int i = 0; i < 3; i++) {
        expect(actual[i], closeTo(expected[i], 3), reason: '$colorMode: $actual');
      }
    }

    await expectPaper(PdfColorMode.sepia, <int>[0xF4, 0xEC, 0xD8]);
    await expectPaper(PdfColorMode.light, <int>[0xFF, 0xFF, 0xFF]);
    await expectPaper(PdfColorMode.dark, <int>[0, 0, 0]);
    await expectPaper(PdfColorMode.sepia, <int>[0xF4, 0xEC, 0xD8]);
  });
}
