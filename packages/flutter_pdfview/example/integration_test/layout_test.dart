// How pages are laid out and colored: fitting after a resize, two pages side by
// side, right to left, page changes without a slide, and sepia.
//
//   flutter test integration_test/layout_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

/// Which Android engine the example was built with; see text_layer_test.dart.
const String androidEngine = String.fromEnvironment('PDFVIEW_ENGINE', defaultValue: 'androidx');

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

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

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
        await settle(tester);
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
      await tester.pumpWidget(
        host(
          const Size(360, 500),
          PDFView(
            key: ValueKey<bool>(animate),
            source: const PdfSource.asset('assets/demo-outline.pdf'),
            swipeHorizontal: true,
            animatePageChanges: animate,
            onViewCreated: (PDFViewController c) => controller = c,
          ),
        ),
      );
      await until(tester, () async => controller != null);
      await settle(tester);
      // Pages 3 and 4 are 600 and 300 points wide, the others 400.
      for (final (int page, double width) in <(int, double)>[(3, 600), (4, 300), (1, 400)]) {
        await controller!.setPage(page);
        await settle(tester);
        expect(await controller!.getScale(), closeTo(360 / width, 0.02), reason: 'page $page');
      }
    }
  }, skip: !Platform.isIOS);

  testWidgets('page mode and direction change in place and keep the page', (
    WidgetTester tester,
  ) async {
    for (final bool horizontal in <bool>[false, true]) {
      final List<int?> pages = <int?>[];
      final List<PDFViewController> controllers = <PDFViewController>[];
      Future<void> show({
        PdfPageMode pageMode = PdfPageMode.single,
        bool rightToLeft = false,
      }) async {
        await tester.pumpWidget(
          host(
            const Size(360, 500),
            PDFView(
              key: ValueKey<bool>(horizontal),
              source: _story,
              swipeHorizontal: horizontal,
              pageMode: pageMode,
              rightToLeft: rightToLeft,
              defaultPage: 3,
              onViewCreated: controllers.add,
              onPageChanged: (int? page, _) => pages.add(page),
            ),
          ),
        );
        await settle(tester);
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
      await show(pageMode: PdfPageMode.double, rightToLeft: true);
      await expectPage(3);
      await controllers.single.setPage(4);
      await expectPage(4);
      await show(rightToLeft: true);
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
        await settle(tester);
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
        await settle(tester);
        expect(await controllers.single.getScale(), closeTo(scale, scale * 0.01));
      }
      await show(animate: true);
      await expectPage(1);
      await show(animate: false);
      await expectPage(1);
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
    await settle(tester);
    expect(pages, <int>[0]);
    for (final int page in <int>[3, 4, 1]) {
      await controller!.setPage(page);
      await settle(tester);
      expect(await controller!.getCurrentPage(), page);
    }
    expect(pages, <int>[0, 3, 4, 1]);
    // AndroidPdfViewer shows one page at a time.
  }, skip: Platform.isAndroid && androidEngine == 'pdfium');

  testWidgets('a pair fits the view, and auto follows its width', (WidgetTester tester) async {
    for (final bool horizontal in <bool>[false, true]) {
      PDFViewController? controller;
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
            ),
          ),
        );
        await until(tester, () async => controller != null);
        await settle(tester);
        expect(
          await controller!.getScale(),
          closeTo(width / pointsPerRow, 0.02),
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
      await settle(tester);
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
