@TestOn('vm')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

const PdfMarker marker = PdfMarker(
  id: 'marker',
  pageIndex: 0,
  position: Offset(200, 250),
  color: Color(0xFFFF00FF),
  radius: 10,
);

void main() {
  /// The colors on screen at [places], as RGBA.
  Future<List<int>> colorsAt(
    WidgetTester tester,
    ViewerTester viewer,
    List<(int, int)> places,
  ) async {
    viewer.decoder.realSize = true;
    final Directory directory = Directory.systemTemp.createTempSync('pdfview_test');
    addTearDown(() => directory.deleteSync(recursive: true));
    return (await tester.runAsync(() async {
      final String path = await viewer.controller!.getScreenshot('${directory.path}/a.png');
      final ui.Codec codec = await ui.instantiateImageCodec(File(path).readAsBytesSync());
      final ui.Image image = (await codec.getNextFrame()).image;
      final ByteData pixels = (await image.toByteData())!;
      final List<int> colors = <int>[
        for (final (int x, int y) in places) pixels.getUint32(4 * (image.width * y + x)),
      ];
      image.dispose();
      codec.dispose();
      return colors;
    }))!;
  }

  // The fake pages are green.
  const int page = 0x00FF00FF;
  const int magenta = 0xFF00FFFF;
  const int white = 0xFFFFFFFF;

  testWidgets('a marker keeps its place and grows with the page', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(settings: PdfViewSettings(annotations: const <PdfAnnotation>[marker]));
    expect(
      await colorsAt(tester, viewer, const <(int, int)>[(200, 250), (208, 250), (213, 250)]),
      <int>[magenta, white, page],
    );

    // Zooms around the middle of the view, (200, 300).
    await viewer.controller!.setScale(2);
    await tester.pumpAndSettle();
    expect(
      await colorsAt(tester, viewer, const <(int, int)>[
        (200, 200),
        (213, 200),
        (218, 200),
        (223, 200),
      ]),
      <int>[magenta, magenta, white, page],
    );
  });

  testWidgets('a highlight is not darker where its lines overlap', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump(
      settings: PdfViewSettings(
        annotations: const <PdfAnnotation>[
          PdfHighlight(
            id: 'highlight',
            pageIndex: 0,
            rects: <Rect>[Rect.fromLTRB(10, 10, 110, 30), Rect.fromLTRB(10, 25, 110, 45)],
            color: Color(0x80FF0000),
          ),
        ],
      ),
    );
    final List<int> colors = await colorsAt(tester, viewer, const <(int, int)>[
      (50, 15),
      (50, 27),
      (50, 40),
      (50, 50),
    ]);
    expect(colors.sublist(0, 3).toSet(), hasLength(1));
    expect(colors.first, isNot(page));
    expect(colors.last, page);
  });

  testWidgets('changes at runtime, and sepia leaves the colors alone', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    final PdfViewSettings before = PdfViewSettings(colorMode: PdfColorMode.sepia);
    await viewer.pump(settings: before);
    const List<(int, int)> place = <(int, int)>[(200, 250)];
    expect((await colorsAt(tester, viewer, place)).single, 0x00EC00FF);

    final PdfViewSettings after = PdfViewSettings(
      colorMode: PdfColorMode.sepia,
      annotations: const <PdfAnnotation>[marker],
    );
    await viewer.controller!.updateSettings(before.updatesMap(after));
    await tester.pumpAndSettle();
    expect((await colorsAt(tester, viewer, place)).single, magenta);

    await viewer.controller!.updateSettings(after.updatesMap(before));
    await tester.pumpAndSettle();
    expect((await colorsAt(tester, viewer, place)).single, 0x00EC00FF);
  });

  testWidgets('tells where the selected text is', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(texts: const <int, String>{0: 'Hello brave world\nSecond line'}),
    );
    await viewer.pump();
    final PdfSelectionPlatformController controller =
        viewer.controller! as PdfSelectionPlatformController;
    expect(await controller.getSelectedTextAreas(), isEmpty);
    await viewer.mouseDrag(
      charCenter(6) - const Offset(3, 0),
      charCenter(3, line: 1) - const Offset(3, 0),
    );
    expect(await viewer.controller!.getSelectedText(), 'brave world\nSec');
    expect(await controller.getSelectedTextAreas(), const <PdfTextArea>[
      PdfTextArea(
        pageIndex: 0,
        rects: <Rect>[Rect.fromLTRB(80, 20, 190, 32), Rect.fromLTRB(20, 40, 50, 52)],
      ),
    ]);
  });
}
