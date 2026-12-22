import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Theme, ThemeData;

import 'fake_documents.dart';

void main() {
  late LiveImages images;
  late FakePlatform platform;
  late PdfDocument document;

  Future<void> open({int pages = 3}) async {
    images = LiveImages();
    platform = FakePlatform.install(pageSizes: List<Size>.filled(pages, const Size(400, 600)));
    document = await PdfDocument.open(const PdfSource.asset('a.pdf'));
  }

  Widget host(Widget child, {double devicePixelRatio = 2}) => MediaQuery(
    data: MediaQueryData(devicePixelRatio: devicePixelRatio),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Align(alignment: Alignment.topLeft, child: child),
    ),
  );

  Widget thumbnail(
    double width, {
    int page = 0,
    PdfColorMode colorMode = PdfColorMode.light,
    Widget Function(BuildContext, Object, VoidCallback)? errorBuilder,
  }) => host(
    SizedBox(
      width: width,
      child: PdfPageThumbnail(
        document: document,
        pageIndex: page,
        colorMode: colorMode,
        placeholder: const Text('waiting'),
        errorBuilder: errorBuilder,
      ),
    ),
  );

  /// Gives the engine real time to decode. Every step of it continues in a pump.
  Future<void> decode(WidgetTester tester) async {
    for (int step = 0; step < 8; step++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  int shownWidth(WidgetTester tester) =>
      tester.widget<RawImage>(find.byType(RawImage)).image!.width;

  testWidgets('draws the page as large as it is laid out', (WidgetTester tester) async {
    await open();
    await tester.pumpWidget(thumbnail(100));
    expect(find.text('waiting'), findsOneWidget);
    expect(tester.getSize(find.byType(PdfPageThumbnail)), const Size(100, 150));
    final PdfPageRenderParams params = platform.renders.single.params;
    expect((params.width, params.height), (200, 300));

    platform.renders.single.finish();
    await decode(tester);
    expect(shownWidth(tester), 200);
    expect(find.text('waiting'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    expect(images.count, 0);
  });

  testWidgets('keeps the shape of the page where the parent has another', (
    WidgetTester tester,
  ) async {
    await open();
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 300,
          height: 150,
          child: PdfPageThumbnail(
            document: document,
            pageIndex: 0,
            placeholder: const Placeholder(),
          ),
        ),
      ),
    );
    expect(tester.getRect(find.byType(Placeholder)), const Rect.fromLTWH(100, 0, 100, 150));
  });

  testWidgets('keeps its image for small changes of size, and until a new one is ready', (
    WidgetTester tester,
  ) async {
    await open();
    await tester.pumpWidget(thumbnail(100));
    await tester.pumpWidget(thumbnail(104));
    platform.renders.single.finish();
    await decode(tester);
    await tester.pumpWidget(thumbnail(95));
    await tester.pumpWidget(thumbnail(109));
    expect(platform.renders, hasLength(1));

    await tester.pumpWidget(thumbnail(200));
    expect(platform.renders, hasLength(2));
    expect(shownWidth(tester), 200);
    platform.renders.last.finish();
    await decode(tester);
    expect(shownWidth(tester), 400);

    await tester.pumpWidget(thumbnail(50));
    platform.renders.last.finish();
    await decode(tester);
    expect(shownWidth(tester), 100);
    await tester.pumpWidget(const SizedBox());
    expect(images.count, 0);
  });

  testWidgets('starts over for another page, document or color mode', (WidgetTester tester) async {
    await open();
    await tester.pumpWidget(thumbnail(100));
    platform.renders.single.finish();
    await decode(tester);

    await tester.pumpWidget(thumbnail(100, page: 1));
    expect(find.text('waiting'), findsOneWidget);
    await tester.pumpWidget(thumbnail(100, page: 1, colorMode: PdfColorMode.sepia));
    final List<FakeRender> renders = platform.renders;
    expect(renders.map((FakeRender render) => render.cancelled), <bool>[false, true, false]);
    expect(renders.last.params.pageIndex, 1);
    expect(renders.last.params.colorMode, PdfColorMode.sepia);

    document = await PdfDocument.open(const PdfSource.asset('b.pdf'));
    await tester.pumpWidget(thumbnail(100, page: 1, colorMode: PdfColorMode.sepia));
    expect(renders.last.cancelled, isTrue);
    expect(platform.renders, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    expect(platform.renders.single.cancelled, isTrue);
    await decode(tester);
    expect(images.count, 0);
  });

  testWidgets('follows the theme of the app', (WidgetTester tester) async {
    await open();
    Widget themed(Brightness brightness) => Theme(
      data: ThemeData(brightness: brightness),
      child: thumbnail(100, colorMode: PdfColorMode.system),
    );
    await tester.pumpWidget(themed(Brightness.dark));
    await tester.pumpWidget(themed(Brightness.light));
    expect(platform.renders.map((FakeRender render) => render.params.colorMode), <PdfColorMode>[
      PdfColorMode.dark,
      PdfColorMode.light,
    ]);
  });

  testWidgets('shows an error, and tries again when asked', (WidgetTester tester) async {
    await open();
    late VoidCallback retry;
    await tester.pumpWidget(
      thumbnail(
        100,
        errorBuilder: (_, Object error, VoidCallback again) {
          retry = again;
          return Text('$error');
        },
      ),
    );
    platform.renders.single.fail(const PdfDocumentException(PdfDocumentError.internal));
    await decode(tester);
    expect(find.text('PdfDocumentException(internal)'), findsOneWidget);
    retry();
    await tester.pump();
    expect(find.text('waiting'), findsOneWidget);
    platform.renders.last.finish();
    await decode(tester);
    expect(find.byType(RawImage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    retry();
  });

  testWidgets('stays empty when the document closes under it', (WidgetTester tester) async {
    await open();
    await tester.pumpWidget(thumbnail(100));
    await document.close();
    await decode(tester);
    expect(find.text('waiting'), findsOneWidget);
    await tester.pumpWidget(thumbnail(300));
    await decode(tester);
    expect(find.text('waiting'), findsOneWidget);
  });

  testWidgets('a grid of 1000 pages draws only what is near the screen', (
    WidgetTester tester,
  ) async {
    await open(pages: 1000);
    final ScrollController controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(
        GridView.builder(
          controller: controller,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
            childAspectRatio: 2 / 3,
          ),
          itemCount: document.pageCount,
          itemBuilder: (_, int index) => PdfPageThumbnail(document: document, pageIndex: index),
        ),
      ),
    );
    final Finder thumbnails = find.byType(PdfPageThumbnail, skipOffstage: false);
    void expectOnlyMounted() {
      final Set<int> mounted = tester
          .widgetList<PdfPageThumbnail>(thumbnails)
          .map((PdfPageThumbnail thumbnail) => thumbnail.pageIndex)
          .toSet();
      expect(
        platform.documents.single.pending.map((FakeRender render) => render.params.pageIndex),
        everyElement(isIn(mounted)),
      );
    }

    for (int i = 0; i < 5; i++) {
      await tester.fling(find.byType(GridView), const Offset(0, -500), 20000);
      for (int frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expectOnlyMounted();
      }
    }
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(10000));
    expectOnlyMounted();

    for (final FakeRender render in platform.documents.single.pending.toList()) {
      render.finish();
    }
    await decode(tester);
    expect(
      find.byType(RawImage, skipOffstage: false),
      findsNWidgets(tester.widgetList(thumbnails).length),
    );

    await tester.pumpWidget(const SizedBox());
    expect(images.count, 0);
    await document.close();
  });
}
