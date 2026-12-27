// The text of pages, places on them and the app's selection actions, against what
// the viewer draws.
//
//   flutter test integration_test/page_places_ios_test.dart -d <iPhone simulator>
//
// Only the selection actions depend on PDFKit; the rest holds for every engine.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'pdfkit_menu.dart';
import 'viewer_frames.dart';

/// Which opt-in engine the example was built with; see text_layer_test.dart.
const String engine = String.fromEnvironment('PDFVIEW_ENGINE', defaultValue: 'pdfkit');

/// Below the status bar: iOS 26 and later blur what is under it.
const Rect viewArea = Rect.fromLTWH(0, 80, 360, 560);
final Size viewSize = viewArea.size;
const Color gutter = Color(0xFF808080);

/// The pages of demo-outline.pdf, where the magenta square of 12 points is on them
/// as shown, and their text. See scripts/make_outline_pdf.py.
const List<(Offset, String)> pages = <(Offset, String)>[
  (Offset(106, 194), 'Field guide\nOpen the owl page\nOpen the website'),
  (Offset(106, 194), '1 Trees'),
  (Offset(106, 194), '1.1 Oak'),
  (Offset(406, 106), '2 Birds'), // turned
  (Offset(56, 94), '2.1 Owl'), // cropped
  (Offset(94, 274), 'Index'), // turned and cropped
];

class Layout {
  const Layout(
    this.name, {
    this.horizontal = false,
    this.swipe = true,
    this.animated = true,
    this.rtl = false,
    this.mode = PdfPageMode.single,
    this.shown = const <int>[0, 1, 2, 3, 4, 5],
  });

  final String name;
  final bool horizontal;
  final bool swipe;
  final bool animated;
  final bool rtl;
  final PdfPageMode mode;
  final List<int> shown;
}

const List<Layout> layouts = <Layout>[
  Layout('pages below each other'),
  Layout('pages that turn', horizontal: true),
  Layout('pages that turn from right to left', horizontal: true, rtl: true),
  Layout('pages that jump', horizontal: true, animated: false),
  Layout('one page without swiping', swipe: false),
  Layout('two pages', mode: PdfPageMode.double),
  Layout('two pages that turn', mode: PdfPageMode.double, horizontal: true),
  Layout(
    'two pages that turn from right to left',
    mode: PdfPageMode.double,
    horizontal: true,
    rtl: true,
    // PDFKit cuts off pages of different sizes here before iOS 27.
    shown: <int>[0, 1],
  ),
];

class Picture {
  Picture(this.width, this.scale, this._pixels);

  static Future<Picture> of(ui.Image image, double viewWidth) async {
    final Picture picture = Picture(
      image.width,
      image.width / viewWidth,
      (await image.toByteData())!,
    );
    image.dispose();
    return picture;
  }

  final int width;
  final double scale;
  final ByteData _pixels;

  int get height => _pixels.lengthInBytes ~/ 4 ~/ width;

  (int, int, int) at(int x, int y) {
    final int rgba = _pixels.getUint32((y * width + x) * 4);
    return (rgba >> 24, (rgba >> 16) & 0xFF, (rgba >> 8) & 0xFF);
  }

  bool isMagentaAt(Offset place) {
    final (int r, int g, int b) = at((place.dx * scale).floor(), (place.dy * scale).floor());
    return r > 200 && g < 90 && b > 200;
  }

  /// The number of dark pixels in [area], such as those of letters.
  int inkIn(Rect area) {
    int ink = 0;
    final Rect pixels = Rect.fromLTRB(
      area.left * scale,
      area.top * scale,
      area.right * scale,
      area.bottom * scale,
    ).intersect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
    for (int y = pixels.top.round(); y < pixels.bottom.round(); y++) {
      for (int x = pixels.left.round(); x < pixels.right.round(); x++) {
        final (int r, int g, int _) = at(x, y);
        if (r < 100 && g < 100) ink++;
      }
    }
    return ink;
  }
}

class Viewer {
  Viewer(this.tester);

  final WidgetTester tester;
  late PDFViewController controller;
  final List<String?> selections = <String?>[];
  bool _isShown = false;

  /// Shows the document, or changes the settings of the viewer that shows it.
  Future<void> show({
    Layout layout = const Layout(''),
    bool enableCopy = true,
    List<PdfSelectionAction> actions = const <PdfSelectionAction>[],
  }) async {
    expect(tester.view.physicalSize.aspectRatio, lessThan(1), reason: 'expected portrait');
    bool isRendered = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: <Widget>[
            Positioned.fromRect(
              rect: viewArea,
              child: PDFView(
                source: const PdfSource.asset('assets/demo-outline.pdf'),
                backgroundColor: gutter,
                colorMode: PdfColorMode.light,
                enableSwipe: layout.swipe,
                swipeHorizontal: layout.horizontal,
                animatePageChanges: layout.animated,
                rtl: layout.rtl,
                pageMode: layout.mode,
                enableCopy: enableCopy,
                selectionActions: actions,
                maxZoom: 6,
                onViewCreated: (PDFViewController created) => controller = created,
                onRender: (_) => isRendered = true,
                onTextSelectionChanged: selections.add,
              ),
            ),
          ],
        ),
      ),
    );
    if (!_isShown) await waitFor(() => isRendered);
    _isShown = true;
    await settle();
  }

  Future<void> settle() async {
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> waitFor(bool Function() isDone) async {
    final DateTime deadline = DateTime.now().add(viewerTimeout);
    while (!isDone()) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'it never happened');
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<Offset> onScreen(int page, Offset place) async =>
      (await controller.pageToView(PdfPagePosition(pageIndex: page, position: place)))!;

  Future<Rect> rectOnScreen(int page, Rect rect) async =>
      Rect.fromPoints(await onScreen(page, rect.topLeft), await onScreen(page, rect.bottomRight));

  /// Runs [check] on pictures of the viewer until it passes: PDFKit draws in the
  /// background, for seconds on a busy Mac.
  Future<T> onceDrawn<T>(Future<T> Function(Picture picture) check) async {
    final DateTime deadline = DateTime.now().add(viewerTimeout);
    while (true) {
      await settle();
      final Picture picture = await capture();
      try {
        return await check(picture);
      } on TestFailure {
        if (DateTime.now().isAfter(deadline)) rethrow;
      }
    }
  }

  /// The viewer on the screen: PDFKit can leave pages of a pair white or stretched in
  /// [PDFViewController.getScreenshot].
  Future<Picture> capture() async {
    final IntegrationTestWidgetsFlutterBinding binding =
        IntegrationTestWidgetsFlutterBinding.instance;
    final List<int> png = await binding.takeScreenshot('places');
    final ui.Codec codec = await ui.instantiateImageCodec(Uint8List.fromList(png));
    final ui.Image screen = (await codec.getNextFrame()).image;
    codec.dispose();
    final double scale =
        screen.width * tester.view.devicePixelRatio / tester.view.physicalSize.width;
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    Canvas(recorder).drawImage(screen, -viewArea.topLeft * scale, Paint());
    final ui.Picture viewer = recorder.endRecording();
    final ui.Image image = await viewer.toImage(
      (viewSize.width * scale).round(),
      (viewSize.height * scale).round(),
    );
    viewer.dispose();
    screen.dispose();
    return Picture.of(image, viewSize.width);
  }
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Layout can leave the phone in landscape. Finish rotating before the first viewer mounts.
  if (Platform.isIOS) {
    setUpAll(() async {
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
      final ui.FlutterView view = binding.platformDispatcher.implicitView!;
      final Stopwatch time = Stopwatch()..start();
      for (int polls = 1; view.physicalSize.aspectRatio >= 1; polls++) {
        if (time.elapsed.inSeconds >= 40) fail('Still in landscape: ${view.physicalSize}');
        await Future<void>.delayed(const Duration(milliseconds: 50));
        // A busy iOS drops the request, and Flutter only sends one that differs from the last.
        if (polls % 100 == 0) {
          await SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
          await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
            DeviceOrientation.portraitUp,
          ]);
        }
      }
    });
    tearDownAll(() => SystemChrome.setPreferredOrientations(<DeviceOrientation>[]));
  }

  void testOnIos(String description, WidgetTesterCallback body, {bool skip = false}) =>
      testWidgets(description, body, skip: skip || !Platform.isIOS);

  Future<PdfDocument> open() async {
    final PdfDocument document = await PdfDocument.open(
      const PdfSource.asset('assets/demo-outline.pdf'),
    );
    addTearDown(document.close);
    return document;
  }

  group('page text', () {
    testOnIos('every letter is drawn in its box, and no letter outside', (
      WidgetTester tester,
    ) async {
      final PdfDocument document = await open();
      expect(document.isTextSupported, isTrue);
      for (int page = 0; page < pages.length; page++) {
        final PdfTextPage text = await document.pageText(page);
        expect(text.text, pages[page].$2);
        expect(text.boxes, hasLength(text.text.length));

        final Size size = document.pageSize(page);
        final ui.Image image = (await document.render(page, width: size.width * 3).image)!;
        final Picture picture = await Picture.of(image, size.width);
        int inkInBoxes = 0;
        for (int i = 0; i < text.text.length; i++) {
          final String letter = text.text[i];
          final Rect box = text.boxes[i];
          final int ink = picture.inkIn(box);
          inkInBoxes += ink;
          expect(ink > 0, letter.trim().isNotEmpty, reason: 'page $page: "$letter" at $box');
          if (letter == '\n') expect(box, Rect.zero);
        }
        final int allInk = picture.inkIn(Offset.zero & size);
        expect(inkInBoxes, closeTo(allInk, allInk * 0.02), reason: 'page $page');
      }
    });

    testOnIos('is read next to renders, and fails once the document is closed', (
      WidgetTester tester,
    ) async {
      final PdfDocument document = await open();
      final PdfPageRender render = document.render(0, width: 1000);
      final List<PdfTextPage> texts = await Future.wait(<Future<PdfTextPage>>[
        for (int page = 0; page < pages.length; page++) document.pageText(page),
      ]);
      expect(texts.map((PdfTextPage text) => text.text), pages.map((page) => page.$2));
      (await render.image)!.dispose();

      final Matcher failsAsClosed = throwsA(
        isA<PdfDocumentException>().having(
          (PdfDocumentException e) => e.error,
          'error',
          PdfDocumentError.invalidArgument,
        ),
      );
      final Future<void> closing = document.close();
      await expectLater(document.pageText(0), failsAsClosed);
      await closing;
      await expectLater(document.pageText(0), failsAsClosed);
    });
  });

  group('places', () {
    for (final Layout layout in layouts) {
      for (final double zoom in const <double>[1, 1.6]) {
        testOnIos('are where the viewer draws them with ${layout.name} at zoom $zoom', (
          WidgetTester tester,
        ) async {
          final PdfDocument document = await open();
          final Viewer viewer = Viewer(tester);
          await viewer.show(layout: layout);
          final PDFViewController controller = viewer.controller;
          expect(await controller.isPagePositionSupported(), isTrue);

          int squaresSeen = 0;
          int wordsSeen = 0;
          for (final int page in layout.shown) {
            final (Offset square, String text) = pages[page];
            await controller.setPage(page);
            // Both engines jump synchronously. Give PDFKit its layout pass
            // before reading the fit. Wait for painting after the move below.
            await tester.pump(const Duration(milliseconds: 50));
            await controller.setScale(zoom * await controller.getFitScale());
            final Offset move = viewSize.center(Offset.zero) - await viewer.onScreen(page, square);
            await controller.setPosition(await controller.getPosition() + move);
            final Rect visible = (Offset.zero & viewSize).deflate(2);
            final (bool seesSquare, bool seesWord) = await viewer.onceDrawn((
              Picture picture,
            ) async {
              final Rect shown = await viewer.rectOnScreen(
                page,
                Rect.fromCircle(center: square, radius: 6),
              );
              final bool seesSquare =
                  visible.contains(shown.topLeft) && visible.contains(shown.bottomRight);
              if (seesSquare) {
                final double inside = shown.width / 2 - 1;
                final double outside = shown.width / 2 + 1;
                for (final Offset side in const <Offset>[
                  Offset(-1, 0),
                  Offset(1, 0),
                  Offset(0, -1),
                  Offset(0, 1),
                ]) {
                  final String reason = 'page $page, $side of $shown';
                  expect(picture.isMagentaAt(shown.center + side * inside), isTrue, reason: reason);
                  expect(
                    picture.isMagentaAt(shown.center + side * outside),
                    isFalse,
                    reason: reason,
                  );
                }
                final PdfPagePosition back = (await controller.viewToPage(shown.center))!;
                expect(back.pageIndex, page);
                expect((back.position - square).distance, lessThan(0.01), reason: 'page $page');
              }

              final PdfTextPage pageText = await document.pageText(page);
              final int wordEnd = text.contains('\n') ? text.indexOf('\n') : text.length;
              final Rect word = await viewer.rectOnScreen(
                page,
                pageText.rectsOf(0, wordEnd).single,
              );
              final bool seesWord =
                  visible.contains(word.topLeft) && visible.contains(word.bottomRight);
              if (seesWord) {
                final int ink = picture.inkIn(word);
                expect(ink, greaterThan(0), reason: 'page $page');
                expect(
                  picture.inkIn(word.inflate(word.height / 4)),
                  closeTo(ink, ink * 0.02),
                  reason: 'page $page: ink beside $word',
                );
              }

              for (int other = 0; other < pages.length; other++) {
                final Offset place = await viewer.onScreen(other, pages[other].$1);
                if (!visible.contains(place) || !layout.shown.contains(other)) continue;
                expect(picture.isMagentaAt(place), isTrue, reason: 'page $other next to $page');
                expect((await controller.viewToPage(place))?.pageIndex, other);
              }
              return (seesSquare, seesWord);
            });
            if (seesSquare) squaresSeen++;
            if (seesWord) wordsSeen++;
          }
          expect(squaresSeen, greaterThanOrEqualTo(layout.shown.length ~/ 2));
          expect(wordsSeen, greaterThanOrEqualTo(1));
        });
      }
    }

    testOnIos('are null beside the pages and for pages that do not exist', (
      WidgetTester tester,
    ) async {
      final Viewer viewer = Viewer(tester);
      await viewer.show(layout: const Layout('', horizontal: true));
      final PDFViewController controller = viewer.controller;
      expect(await controller.viewToPage(const Offset(180, 2)), isNull);
      expect(await controller.viewToPage(const Offset(180, 280)), isNotNull);
      for (final int page in <int>[-1, pages.length]) {
        final PdfPagePosition place = PdfPagePosition(pageIndex: page, position: Offset.zero);
        expect(await controller.pageToView(place), isNull);
      }
    });

    testOnIos('on pages to turn to are beside the view, in reading order', (
      WidgetTester tester,
    ) async {
      for (final bool rtl in <bool>[false, true]) {
        final Viewer viewer = Viewer(tester);
        await viewer.show(layout: Layout('', horizontal: true, rtl: rtl));
        await viewer.controller.setPage(2);
        await viewer.settle();
        final List<double> across = <double>[
          for (int page = 0; page < pages.length; page++)
            (await viewer.onScreen(page, pages[page].$1)).dx,
        ];
        final List<double> ascending = rtl ? across.reversed.toList() : across;
        expect(ascending, orderedEquals(ascending.toList()..sort()), reason: 'rtl: $rtl');
        for (int page = 0; page < pages.length; page++) {
          expect(across[page] > 0 && across[page] < viewSize.width, page == 2, reason: '$across');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('selection actions', () {
    testOnIos('are in the menu and arrive with the selection', (WidgetTester tester) async {
      final PdfTextPage text = await (await open()).pageText(1);
      final Viewer viewer = Viewer(tester);
      final List<(String, PdfSelection)> chosen = <(String, PdfSelection)>[];
      List<PdfSelectionAction> actions(List<String> titles) => <PdfSelectionAction>[
        for (final String title in titles)
          PdfSelectionAction(
            title: title,
            onPressed: (PdfSelection selection) => chosen.add((title, selection)),
          ),
      ];

      Future<void> selectAndChoose(int index, {required List<String> titles}) async {
        final PdfKitMenu menu = PdfKitMenu.find();
        expect(menu.actionTitles(), isEmpty, reason: 'nothing is selected');
        menu.select(page: 1, start: 2, length: 5);
        await viewer.waitFor(() => viewer.selections.lastOrNull == 'Trees');
        expect(menu.actionTitles(), titles);
        chosen.clear();
        menu.choose(index);
        await viewer.waitFor(() => chosen.isNotEmpty && viewer.selections.last == null);
        final (String title, PdfSelection selection) = chosen.single;
        expect(title, titles[index]);
        expect(selection.text, 'Trees');
        expect(selection.areas.single.pageIndex, 1);
        expect(
          selection.areas.single.rects.single,
          rectMoreOrLessEquals(text.rectsOf(2, 7).single, epsilon: 0.5),
        );
        expect(await viewer.controller.getSelectedText(), isNull);
      }

      await viewer.show(actions: actions(<String>['Highlight', 'Define']));
      await selectAndChoose(1, titles: <String>['Highlight', 'Define']);
      await viewer.show(actions: actions(<String>['Note', 'Highlight', 'Quote']));
      await selectAndChoose(0, titles: <String>['Note', 'Highlight', 'Quote']);
      await viewer.show(enableCopy: false, actions: actions(<String>['Quote']));
      await selectAndChoose(0, titles: <String>['Quote']);
    }, skip: engine == 'rust');
  });
}
