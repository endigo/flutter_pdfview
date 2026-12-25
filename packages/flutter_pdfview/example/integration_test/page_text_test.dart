// The text of a page, places on it, and the app's own selection actions, with the
// real engine.
//
//   flutter test integration_test/page_text_test.dart -d <device>
//
// Selecting text takes a finger on the device, so that test only runs when asked:
//
//   flutter test integration_test/page_text_test.dart -d <device> --dart-define=PDFVIEW_BY_HAND=true

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'page_tap_test.dart' show squares;

const bool byHand = bool.fromEnvironment('PDFVIEW_BY_HAND');

/// Where the pixels of a page are that are not white.
Future<List<Offset>> inkOf(PdfDocument document, int page) async {
  const int scale = 4;
  final Size size = document.pageSize(page);
  final int width = size.width.round() * scale;
  final ui.Image image = (await document.render(page, width: width.toDouble()).image)!;
  final ByteData pixels = (await image.toByteData())!;
  final List<Offset> ink = <Offset>[
    for (int y = 0; y < image.height; y++)
      for (int x = 0; x < image.width; x++)
        if (pixels.getUint8((y * image.width + x) * 4) < 128)
          Offset((x + 0.5) / scale, (y + 0.5) / scale),
  ];
  image.dispose();
  return ink;
}

/// The boxes of the characters of [text] that draw something, empty ones included.
List<Rect> drawnBoxes(PdfTextPage text) => <Rect>[
  for (int i = 0; i < text.text.length; i++)
    if (text.text[i].trim().isNotEmpty) text.boxes[i],
];

void main() {
  final LiveTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<PdfDocument?> openWithText(String name) async {
    if (await PdfDocument.isSupported()) {
      final PdfDocument document = await PdfDocument.open(PdfSource.asset('assets/$name'));
      addTearDown(document.close);
      if (document.isTextSupported) return document;
    }
    markTestSkipped('This device cannot read the text of a page.');
    return null;
  }

  Future<PDFViewController> show(
    WidgetTester tester,
    String name, {
    Size? size,
    List<PdfSelectionAction> actions = const <PdfSelectionAction>[],
    String title = '',
  }) async {
    PDFViewController? controller;
    bool rendered = false;
    final Widget view = PDFView(
      source: PdfSource.asset('assets/$name'),
      selectionActions: actions,
      onViewCreated: (PDFViewController created) => controller = created,
      onRender: (_) => rendered = true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: Text(title)),
          body: size == null
              ? view
              : Center(
                  child: SizedBox.fromSize(size: size, child: view),
                ),
        ),
      ),
    );
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!rendered) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'nothing was rendered');
      await tester.pump(const Duration(milliseconds: 50));
    }
    return controller!;
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('every character has a box around its ink', (WidgetTester tester) async {
    final PdfDocument? document = await openWithText('demo-text.pdf');
    if (document == null) return;
    final List<String> texts = <String>[];
    for (int page = 0; page < document.pageCount; page++) {
      final PdfTextPage text = await document.pageText(page);
      texts.add(text.text.trim());
      final List<Offset> ink = await inkOf(document, page);
      expect(drawnBoxes(text).where((Rect box) => box.isEmpty), isEmpty);
      final List<Rect> boxes = <Rect>[for (final Rect box in drawnBoxes(text)) box.inflate(1)];
      for (final Rect box in boxes) {
        expect(ink.any(box.contains), isTrue, reason: 'page $page: nothing drawn in $box');
      }
      for (final Offset pixel in ink) {
        expect(
          boxes.any((Rect box) => box.contains(pixel)),
          isTrue,
          reason: 'page $page: no character at $pixel',
        );
      }
    }
    expect(texts, <String>[
      'Alpha searchable Beta',
      'Gamma Delta',
      'searchable Epsilon\nsearchable again',
    ]);
  });

  testWidgets('dense pages are read in a reasonable time', (WidgetTester tester) async {
    final PdfDocument? document = await openWithText('demo.pdf');
    if (document == null) return;
    for (int page = 0; page < math.min(4, document.pageCount); page++) {
      final Stopwatch watch = Stopwatch()..start();
      final PdfTextPage text = await document.pageText(page);
      watch.stop();
      final List<Rect> drawn = drawnBoxes(text);
      final int boxes = drawn.where((Rect box) => !box.isEmpty).length;
      debugPrint(
        'Page $page: ${text.text.length} characters, ${text.text.split('').toSet().length} different, '
        '$boxes of ${drawn.length} with a box, ${watch.elapsedMilliseconds} ms',
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(boxes, greaterThanOrEqualTo(drawn.length * 0.98));
    }
  });

  testWidgets('a character is found again at its place in the view', (WidgetTester tester) async {
    final PdfDocument? document = await openWithText('demo-text.pdf');
    if (document == null) return;
    final PDFViewController controller = await show(tester, 'demo-text.pdf');
    if (!await controller.isPagePositionSupported()) {
      return markTestSkipped('This engine cannot convert places.');
    }
    final PdfTextPage text = await document.pageText(0);
    for (int i = 0; i < text.text.length; i++) {
      if (text.boxes[i].isEmpty) continue;
      final Offset inView = (await controller.pageToView(
        PdfPagePosition(pageIndex: 0, position: text.boxes[i].center),
      ))!;
      final PdfPagePosition onPage = (await controller.viewToPage(inView))!;
      expect(onPage.pageIndex, 0);
      final int found = text.characterAt(onPage.position)!;
      expect((onPage.position - text.boxes[i].center).distance, lessThan(0.5));
      // The boxes of neighbours touch or overlap.
      expect(found, closeTo(i, 1), reason: 'character $i');
    }
  });

  testWidgets('places come back, also on rotated and cropped pages', (WidgetTester tester) async {
    final PDFViewController controller = await show(
      tester,
      'demo-outline.pdf',
      size: const Size(300, 500),
    );
    if (!await controller.isPagePositionSupported()) {
      return markTestSkipped('This engine cannot convert places.');
    }
    PdfPagePosition square(int page) =>
        PdfPagePosition(pageIndex: page, position: squares[page].$1);
    Future<Offset> fromFirstPage(int page) async =>
        (await controller.pageToView(square(page)))! - (await controller.pageToView(square(0)))!;

    final List<Offset> beforeScrolling = <Offset>[
      for (int page = 0; page < squares.length; page++) await fromFirstPage(page),
    ];
    final double fitted = await controller.getFitScale();
    for (final double scale in <double>[1, 2]) {
      await controller.setScale(fitted * scale);
      for (int page = 0; page < squares.length; page++) {
        await controller.setPage(page);
        await settle(tester);
        final Offset inView = (await controller.pageToView(square(page)))!;
        final PdfPagePosition? onPage = await controller.viewToPage(inView);
        expect(onPage?.pageIndex, page, reason: 'x$scale, shown at $inView');
        expect(
          (onPage!.position - square(page).position).distance,
          lessThan(0.5),
          reason: 'x$scale, page $page: ${onPage.position}',
        );
        if (scale == 1) {
          expect(
            (await fromFirstPage(page) - beforeScrolling[page]).distance,
            lessThan(1.5),
            reason: 'page $page is not where it was said to be before it was shown',
          );
        }
      }
    }
    expect(
      await controller.pageToView(const PdfPagePosition(pageIndex: 6, position: Offset.zero)),
      isNull,
    );
  });

  testWidgets('a chosen action receives the selected text', (WidgetTester tester) async {
    final List<(String, PdfSelection)> chosen = <(String, PdfSelection)>[];
    PdfSelectionAction action(String title) => PdfSelectionAction(
      title: title,
      onPressed: (PdfSelection selection) => chosen.add((title, selection)),
    );
    binding.shouldPropagateDevicePointerEvents = true;
    try {
      for (final String title in <String>['Highlight', 'Define']) {
        chosen.clear();
        final PDFViewController controller = await show(
          tester,
          'demo-text.pdf',
          title: 'Hold on a word, then choose $title',
          actions: <PdfSelectionAction>[action('Other'), action(title)],
        );
        final DateTime deadline = DateTime.now().add(const Duration(minutes: 2));
        while (chosen.isEmpty) {
          expect(DateTime.now().isBefore(deadline), isTrue, reason: 'nobody chose $title');
          await tester.pump(const Duration(milliseconds: 100));
        }
        final (String chosenTitle, PdfSelection selection) = chosen.single;
        debugPrint('$chosenTitle: $selection');
        expect(chosenTitle, title);
        expect(selection.text, isNotEmpty);
        expect(selection.areas, isNotEmpty);
        await settle(tester);
        expect(await controller.getSelectedText(), anyOf(isNull, isEmpty));
      }
    } finally {
      binding.shouldPropagateDevicePointerEvents = false;
    }
  }, skip: !byHand);
}
