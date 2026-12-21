// Where the real viewers draw annotations.
//
//   flutter test integration_test/annotation_test.dart
//
// Screenshots cannot be written in a browser, so this does not run on the web.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

/// The middle of the magenta square on each page of demo-outline.pdf as it is
/// shown. Pages 3 and 5 are rotated, 4 and 5 cropped.
const List<Offset> squares = <Offset>[
  Offset(106, 194),
  Offset(106, 194),
  Offset(106, 194),
  Offset(406, 106),
  Offset(56, 94),
  Offset(94, 274),
];

const double squareSize = 12;
const Color magenta = Color(0xFFFF00FF);
const Color cyan = Color(0xFF00FFFF);

/// The pixels of a screenshot.
class Shot {
  Shot(this.width, this.height, this._pixels);

  final int width;
  final int height;
  final ByteData _pixels;

  /// The area that pixels of about [color] take inside [within], or null.
  Rect? areaOf(Color color, {Rect? within}) {
    final Rect all = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    final Rect search = within == null ? all : within.intersect(all);
    Rect? area;
    for (int y = search.top.floor(); y < search.bottom.ceil(); y++) {
      for (int x = search.left.floor(); x < search.right.ceil(); x++) {
        final int at = 4 * (y * width + x);
        final int off = <int>[
          (_pixels.getUint8(at) - color.r * 255).abs().round(),
          (_pixels.getUint8(at + 1) - color.g * 255).abs().round(),
          (_pixels.getUint8(at + 2) - color.b * 255).abs().round(),
        ].reduce(math.max);
        if (off > 40) continue;
        final Rect pixel = Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1);
        area = area?.expandToInclude(pixel) ?? pixel;
      }
    }
    return area;
  }

  bool _isAbout(Color color, int at) =>
      <int>[
        (_pixels.getUint8(at) - color.r * 255).abs().round(),
        (_pixels.getUint8(at + 1) - color.g * 255).abs().round(),
        (_pixels.getUint8(at + 2) - color.b * 255).abs().round(),
      ].reduce(math.max) <=
      40;

  /// The color of the pixel at [position].
  Color colorAt(Offset position) {
    final int at = 4 * (position.dy.round() * width + position.dx.round());
    return Color.fromARGB(
      255,
      _pixels.getUint8(at),
      _pixels.getUint8(at + 1),
      _pixels.getUint8(at + 2),
    );
  }

  /// The areas of each group of touching pixels of about [color].
  List<Rect> blobsOf(Color color) {
    final Uint8List seen = Uint8List(width * height);
    final List<Rect> blobs = <Rect>[];
    for (int start = 0; start < width * height; start++) {
      if (seen[start] != 0 || !_isAbout(color, 4 * start)) continue;
      seen[start] = 1;
      final List<int> todo = <int>[start];
      int left = width, top = height, right = 0, bottom = 0, count = 0;
      while (todo.isNotEmpty) {
        final int at = todo.removeLast();
        final int x = at % width, y = at ~/ width;
        count++;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
        for (final int next in <int>[at - 1, at + 1, at - width, at + width]) {
          if (next < 0 || next >= width * height || seen[next] != 0) continue;
          if ((next % width - x).abs() > 1) continue;
          if (!_isAbout(color, 4 * next)) continue;
          seen[next] = 1;
          todo.add(next);
        }
      }
      // Antialiasing leaves stray pixels of nearby colors.
      if (count >= 3) {
        blobs.add(Rect.fromLTRB(left.toDouble(), top.toDouble(), right + 1.0, bottom + 1.0));
      }
    }
    return blobs;
  }
}

/// Each marker in [shot]. Pages side by side can show several at the same height.
List<Rect> markersIn(Shot shot) => shot.blobsOf(cyan);

/// Whether [shot] has markers, and the magenta square of its page under each.
bool squareUnderEachMarker(Shot shot) {
  final List<Rect> markers = markersIn(shot);
  return markers.isNotEmpty &&
      markers.every(
        (Rect marker) => shot.areaOf(magenta, within: marker.inflate(marker.width)) != null,
      );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  PDFViewController? controller;
  bool rendered = false;

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(
    WidgetTester tester,
    List<PdfAnnotation> annotations, {
    PdfColorMode colorMode = PdfColorMode.light,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            height: 400,
            child: PDFView(
              source: const PdfSource.asset('assets/demo-outline.pdf'),
              pageAlignment: PageAlignment.top,
              swipeHorizontal: true,
              colorMode: colorMode,
              annotations: annotations,
              onViewCreated: (PDFViewController c) => controller = c,
              onRender: (_) => rendered = true,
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
    await settle(tester);
  }

  Future<Shot> screenshot() async {
    final Directory directory = await getTemporaryDirectory();
    final String path = await controller!.getScreenshot('${directory.path}/annotations.png');
    final ui.Codec codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
    final ui.Image image = (await codec.getNextFrame()).image;
    final Shot shot = Shot(image.width, image.height, (await image.toByteData())!);
    image.dispose();
    codec.dispose();
    return shot;
  }

  /// Screenshots until [ready], for up to 30 seconds: the first pages after the
  /// app starts can take long to draw on a slow device.
  Future<Shot> screenshotWhen(WidgetTester tester, bool Function(Shot shot) ready) async {
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 30));
    Shot shot = await screenshot();
    while (!ready(shot) && DateTime.now().isBefore(deadline)) {
      await settle(tester);
      shot = await screenshot();
    }
    return shot;
  }

  setUp(() => rendered = false);

  testWidgets('a marker is where it was put, on every kind of page', (WidgetTester tester) async {
    await show(tester, <PdfAnnotation>[
      for (int page = 0; page < squares.length; page++)
        // Big enough to measure on screens of one pixel per point.
        PdfMarker(id: '$page', pageIndex: page, position: squares[page], color: cyan, radius: 5),
    ]);
    for (int page = 0; page < squares.length; page++) {
      // Only this page's marker, so that one on a page beside it cannot stand in.
      await show(tester, <PdfAnnotation>[
        PdfMarker(id: '$page', pageIndex: page, position: squares[page], color: cyan, radius: 5),
      ]);
      await controller!.setPage(page);
      await settle(tester);
      // Marks are drawn at once, pages can take longer: wait until there is a
      // square under each marker. A marker in the wrong place still fails below.
      final Shot shot = await screenshotWhen(tester, squareUnderEachMarker);
      final List<Rect> markers = markersIn(shot);
      expect(
        markers,
        isNotEmpty,
        reason: 'page $page in a ${shot.width} x ${shot.height} screenshot',
      );
      // Engines that scroll vertically may show other pages too.
      for (final Rect marker in markers) {
        final Rect? square = shot.areaOf(magenta, within: marker.inflate(marker.width));
        expect(
          square,
          isNotNull,
          reason:
              'page $page: the marker $marker is not on a square. Squares in the '
              '${shot.width} x ${shot.height} screenshot: ${shot.blobsOf(magenta)}',
        );
        // PDFium draws pages at whole pixels, which can move a small square by a pixel.
        expect(
          (marker.center - square!.center).distance,
          lessThan(2),
          reason: 'page $page: marker $marker, square $square',
        );
        // The dot without its edge is 8 points wide.
        expect(marker.width, closeTo(square.width * 8 / squareSize, 2.5), reason: 'page $page');
      }
    }
  }, skip: kIsWeb);

  testWidgets('marks change while the document is open, and dark pages keep their colors', (
    WidgetTester tester,
  ) async {
    const PdfHighlight highlight = PdfHighlight(
      id: 'highlight',
      pageIndex: 0,
      rects: <Rect>[Rect.fromLTRB(40, 220, 140, 260)],
      color: cyan,
    );
    for (final PdfColorMode mode in <PdfColorMode>[PdfColorMode.light, PdfColorMode.dark]) {
      await show(tester, const <PdfAnnotation>[], colorMode: mode);
      expect((await screenshot()).areaOf(cyan), isNull, reason: mode.name);

      await show(tester, const <PdfAnnotation>[highlight], colorMode: mode);
      // In light mode, also wait for the square of the page next to the highlight.
      final Shot shot = await screenshotWhen(tester, (Shot shot) {
        final Rect? area = shot.areaOf(cyan);
        return area != null &&
            (mode != PdfColorMode.light ||
                shot.areaOf(magenta, within: area.inflate(area.width)) != null);
      });
      final Rect? area = shot.areaOf(cyan);
      expect(area, isNotNull, reason: mode.name);
      expect(area!.width / area.height, closeTo(100 / 40, 0.1), reason: mode.name);
      // The page itself, below the highlight, is white or black: the mode was applied.
      final double pointsToPixels = area.width / 100;
      final Color paper = shot.colorAt(area.bottomLeft + Offset(4, 40) * pointsToPixels);
      expect(
        paper.computeLuminance(),
        mode == PdfColorMode.light ? greaterThan(0.8) : lessThan(0.1),
        reason: '${mode.name}: the page is $paper',
      );
      if (mode == PdfColorMode.light) {
        // Dark pages change the color of the square.
        // The square of this page: another page may show beside it.
        final Rect square = shot
            .blobsOf(magenta)
            .reduce(
              (Rect a, Rect b) =>
                  (a.center - area.center).distance < (b.center - area.center).distance ? a : b,
            );
        final double scale = square.width / squareSize;
        expect(area.width, closeTo(100 * scale, 8));
        expect(
          (area.topLeft - square.center - const Offset(-66, 26) * scale).distance,
          lessThan(8),
        );
      }
    }
  }, skip: kIsWeb);
}
