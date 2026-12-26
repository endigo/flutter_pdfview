// Runs the real engine, which the build hook compiles for the host.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/engine/engine_factory.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

/// Where scripts/make_outline_pdf.py says the magenta square is on each page as shown.
const List<Offset> squares = <Offset>[
  Offset(106, 194),
  Offset(106, 194),
  Offset(106, 194),
  Offset(406, 106), // turned
  Offset(56, 94), // cropped
  Offset(94, 274), // turned and cropped
];

Rect squareOn(int page) => Rect.fromCircle(center: squares[page], radius: 6);

class RealDecoder extends FakeDecoder {
  @override
  Future<ui.Image> call(Uint8List pixels, int width, int height) {
    final Completer<ui.Image> image = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, image.complete);
    return image.future;
  }
}

/// The screen as RGBA, at one pixel per logical pixel.
class Screen {
  Screen(this.width, this.pixels);

  final int width;
  final ByteData pixels;

  int at(Offset place) => pixels.getUint32((place.dy.floor() * width + place.dx.floor()) * 4);

  bool isMagentaAt(Offset place) {
    final int color = at(place);
    return color >> 24 > 200 && color >> 16 & 0xFF < 60 && color >> 8 & 0xFF > 200;
  }

  Iterable<Offset> inkIn(Rect area) sync* {
    for (double y = area.top.floor() + 0.5; y < area.bottom; y++) {
      for (double x = area.left.floor() + 0.5; x < area.right; x++) {
        if (at(Offset(x, y)) >> 24 < 100) yield Offset(x, y);
      }
    }
  }
}

void main() {
  final Uint8List bytes = File(
    '../flutter_pdfview/example/assets/demo-outline.pdf',
  ).readAsBytesSync();
  late List<PdfTextPage> texts;

  setUpAll(() async {
    final PdfEngineDocument document = await createPdfEngine().open(bytes);
    texts = <PdfTextPage>[
      for (int page = 0; page < squares.length; page++) await document.pageText(page),
    ];
    await document.close();
  });

  for (final (String name, PdfViewSettings settings) in <(String, PdfViewSettings)>[
    ('pages below each other', PdfViewSettings()),
    ('one page at a time', PdfViewSettings(swipeHorizontal: true)),
    ('two pages', PdfViewSettings(pageMode: PdfPageMode.double)),
    ('right to left', PdfViewSettings(swipeHorizontal: true, pageFling: false, rtl: true)),
    (
      'two pages from right to left',
      PdfViewSettings(pageMode: PdfPageMode.double, swipeHorizontal: true, rtl: true),
    ),
  ]) {
    for (final double zoom in <double>[1, 2.5]) {
      testWidgets('places are where the page shows them with $name at zoom $zoom', (
        WidgetTester tester,
      ) async {
        final ViewerTester viewer = ViewerTester(
          tester,
          decoder: RealDecoder(),
          pageWidgets: (BuildContext context, int page) => <PdfPageWidget>[
            PdfPageWidget(
              rect: squareOn(page),
              child: SizedBox(key: ValueKey<String>('widget on $page')),
            ),
          ],
        )..createEngine = createPdfEngine;

        /// Lets the engine's isolates answer until [isDone].
        Future<void> waitFor(bool Function() isDone) async {
          for (int i = 0; i < 500 && !isDone(); i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
            await tester.pump();
          }
          expect(isDone(), isTrue);
          await tester.pumpAndSettle();
        }

        final Directory directory = Directory.systemTemp.createTempSync('pdfview_test');
        addTearDown(() => directory.deleteSync(recursive: true));
        Future<Screen> capture() async => (await tester.runAsync(() async {
          final String path = await viewer.controller!.getScreenshot('${directory.path}/a.png');
          final ui.Codec codec = await ui.instantiateImageCodec(File(path).readAsBytesSync());
          final ui.Image image = (await codec.getNextFrame()).image;
          final Screen screen = Screen(image.width, (await image.toByteData())!);
          image.dispose();
          codec.dispose();
          return screen;
        }))!;

        await viewer.pump(
          params: PdfViewCreationParams(pdfData: bytes, settings: settings),
          settle: false,
        );
        await waitFor(() => viewer.events.contains('render ${squares.length}'));
        await viewer.controller!.setScale(zoom);
        final PdfCoordinatesPlatformController places =
            viewer.controller! as PdfCoordinatesPlatformController;

        for (int page = 1; page < squares.length; page++) {
          final String reason = 'page $page';
          Future<Offset> onScreen(Offset place) async =>
              (await places.pageToView(PdfPagePosition(pageIndex: page, position: place)))!;
          Future<Rect> rectOnScreen(Rect rect) async =>
              Rect.fromPoints(await onScreen(rect.topLeft), await onScreen(rect.bottomRight));
          Future<void> bringToCenter(Offset place) async {
            final Offset move = const Offset(200, 300) - await onScreen(place);
            await viewer.controller!.setPosition(await viewer.position() + move);
            await tester.pumpAndSettle();
          }

          await viewer.controller!.setPage(page);
          await bringToCenter(squares[page]);
          final Rect square = await rectOnScreen(squareOn(page));
          Screen screen = await capture();
          expect(screen.isMagentaAt(square.center), isTrue, reason: reason);
          for (final Offset side in const <Offset>[
            Offset(-1, 0),
            Offset(1, 0),
            Offset(0, -1),
            Offset(0, 1),
          ]) {
            final double half = square.width / 2;
            expect(screen.isMagentaAt(square.center + side * (half - 1.5)), isTrue, reason: reason);
            expect(
              screen.isMagentaAt(square.center + side * (half + 1.5)),
              isFalse,
              reason: reason,
            );
          }
          final PdfPagePosition back = (await places.viewToPage(square.center))!;
          expect(back.pageIndex, page);
          expect((back.position - squares[page]).distance, lessThan(1e-6), reason: reason);
          expect(
            tester.getRect(find.byKey(ValueKey<String>('widget on $page'))),
            rectMoreOrLessEquals(square),
            reason: reason,
          );

          final PdfTextPage text = texts[page];
          final int wordStart = text.text.lastIndexOf(' ') + 1;
          final List<Rect> boxes = text.rectsOf(wordStart, text.text.length);
          await bringToCenter(boxes.single.center);
          final Rect word = await rectOnScreen(boxes.single);
          final Rect visible = word.intersect(Offset.zero & ViewerTester.viewSize);
          screen = await capture();
          expect(screen.inkIn(visible), isNotEmpty, reason: reason);
          final Rect below = Rect.fromLTRB(
            visible.left,
            word.bottom + 1,
            visible.right,
            word.bottom + word.height / 2,
          );
          expect(screen.inkIn(below), isEmpty, reason: reason);

          await viewer.mouseDrag(
            word.centerLeft + const Offset(1, 0),
            word.centerRight - const Offset(1, 0),
          );
          await waitFor(() => viewer.events.last == 'selection ${text.text.substring(wordStart)}');
          expect(
            await (viewer.controller! as PdfSelectionPlatformController).getSelectedTextAreas(),
            <PdfTextArea>[PdfTextArea(pageIndex: page, rects: boxes)],
            reason: reason,
          );
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
