import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui show Image;
import 'dart:ui' show Offset, Size;

import 'package:flutter/widgets.dart' show ChangeNotifier, SizedBox;
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_content.dart';
import 'package:flutter_test/flutter_test.dart';

import '../viewer/fake_engine.dart';
import '../viewer/viewer_tester.dart';

const Size _page = Size(400, 600);

/// A download that the test controls, over a fake document.
class _Download extends ChangeNotifier implements PdfGrowingDocument, PdfPartialDocument {
  _Download(this.document) : pageSizes = List<Size>.filled(document.pageSizes.length, _page);

  final FakeDocument document;
  final Set<int> available = <int>{0};
  final Set<int> changed = <int>{};
  final List<(int, int)> requests = <(int, int)>[];
  bool closed = false;

  @override
  List<Size> pageSizes;
  @override
  PdfEngineDocument? whole;
  @override
  String? filePath;
  @override
  String? failure;

  void grow() => notifyListeners();

  void finish() {
    whole = document;
    filePath = '/a.pdf';
    pageSizes = document.pageSizes;
    grow();
  }

  @override
  bool isAvailable(int pageIndex) => whole != null || available.contains(pageIndex);
  @override
  void request(int first, int last) => requests.add((first, last));
  @override
  Set<int> takeChangedPages() {
    final Set<int> pages = changed.toSet();
    changed.clear();
    return pages;
  }

  @override
  void complete(String filePath) {}
  @override
  PdfRenderTask render(PdfRenderRequest request) => document.render(request);
  @override
  Future<PdfTextPage> pageText(int pageIndex) => document.pageText(pageIndex);
  @override
  Future<List<PdfPageLink>> pageLinks(int pageIndex) => document.pageLinks(pageIndex);
  @override
  Future<List<PdfOutlineEntry>> outline() => document.outline();
  @override
  Future<void> close() async => closed = true;
}

void main() {
  late ViewerTester viewer;
  late _Download download;

  Future<void> show(WidgetTester tester, {List<Size>? sizes, int page = 0}) async {
    final FakeEngine engine = FakeEngine(pageSizes: sizes);
    download = _Download(await engine.open(Uint8List(1)) as FakeDocument);
    viewer = ViewerTester(tester, engine: engine);
    await viewer.pump(
      params: PdfViewCreationParams(
        partialDocument: download,
        settings: PdfViewSettings(defaultPage: page, autoSpacing: false),
      ),
    );
  }

  Set<int> drawn() => <int>{
    for (final FakeRenderTask task in download.document.tasks) task.request.pageIndex,
  };

  testWidgets('memory pressure drops prepared tiles while a document grows', (tester) async {
    await show(tester);
    final next = download.requests.last.$2 + 1;
    download
      ..available.add(next)
      ..grow();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 201));
    expect(drawn(), {0, next});
    expect(viewer.decoder.alive, 2);
    tester.binding.handleMemoryPressure();
    expect(viewer.decoder.alive, 1);
  });

  testWidgets('an evicted page is skipped when the idle timer fires', (tester) async {
    await show(tester);
    final next = download.requests.last.$2 + 1;
    download
      ..available.add(next)
      ..grow();
    await tester.pump();
    download.available.remove(next);
    await tester.pump(const Duration(milliseconds: 250));
    expect(drawn(), {0});
  });

  testWidgets('shows a page as soon as it is there', (WidgetTester tester) async {
    await show(tester);
    expect(viewer.events, containsAllInOrder(<String>['created', 'page 0/5', 'render 5']));
    expect(drawn(), <int>{0});

    await viewer.scroll(const Offset(0, 600));
    expect(download.requests.last.$1, 1);
    expect(drawn(), <int>{0});
    download
      ..available.add(1)
      ..grow();
    await tester.pumpAndSettle();
    expect(drawn(), <int>{0, 1});
    expect(viewer.engine.documents, hasLength(1));
  });

  testWidgets('stays on the page when the sizes turn out different', (WidgetTester tester) async {
    await show(
      tester,
      sizes: const <Size>[Size(400, 1200), Size(400, 900), _page, _page, _page],
      page: 2,
    );
    await viewer.scroll(const Offset(0, 150));
    expect((await viewer.position()).dy, -1350);
    download.finish();
    await tester.pumpAndSettle();
    expect(await viewer.page(), 2);
    expect((await viewer.position()).dy, -(1200 + 900 + 150));
    expect(viewer.events.where((String event) => event.startsWith('load')), hasLength(1));
  });

  testWidgets('draws pages again only if they changed', (WidgetTester tester) async {
    await show(tester);
    final int before = download.document.tasks.length;
    download.grow();
    await tester.pumpAndSettle();
    expect(download.document.tasks, hasLength(before));
    download
      ..changed.add(0)
      ..grow();
    await tester.pumpAndSettle();
    expect(download.document.tasks, hasLength(before + 1));
  });

  testWidgets('draws from the complete file, and shows the old page until then', (
    WidgetTester tester,
  ) async {
    await show(tester);
    final int before = download.document.tasks.length;
    final ui.Image old = viewer.decoder.images.single;
    final Completer<void> gate = viewer.engine.renderGate = Completer<void>();
    download.finish();
    await tester.pump(const Duration(milliseconds: 100));
    expect(download.document.tasks, hasLength(before + 1));
    expect(old.debugDisposed, isFalse);
    gate.complete();
    await tester.pumpAndSettle();
    expect(download.document.tasks, hasLength(before + 1));
    expect(viewer.decoder.images, hasLength(2));
    expect(old.debugDisposed, isTrue);
  });

  testWidgets('shows no old page if the complete file cannot draw it', (WidgetTester tester) async {
    await show(tester);
    final ui.Image old = viewer.decoder.images.single;
    viewer.engine.brokenPages.add(0);
    download.finish();
    await tester.pumpAndSettle();
    expect(old.debugDisposed, isTrue);
  });

  testWidgets('searches the complete file', (WidgetTester tester) async {
    final FakeEngine engine = FakeEngine(texts: <int, String>{0: 'draft', 2: 'final'});
    download = _Download(await engine.open(Uint8List(1)) as FakeDocument);
    viewer = ViewerTester(tester, engine: engine);
    await viewer.pump(
      params: PdfViewCreationParams(partialDocument: download, settings: PdfViewSettings()),
    );
    List<PdfTextMatch>? replaced;
    List<PdfTextMatch>? matches;
    final PdfViewPlatformController controller = viewer.controller!;
    unawaited(controller.searchText('draft').then((List<PdfTextMatch> found) => replaced = found));
    unawaited(controller.searchText('final').then((List<PdfTextMatch> found) => matches = found));
    await tester.pumpAndSettle();
    expect(replaced, isEmpty, reason: 'only the last search waits');
    expect(matches, isNull);
    download.finish();
    await tester.pumpAndSettle();
    expect(matches!.single.pageIndex, 2);
  });

  test('text that arrives after the complete file is not kept', () async {
    final FakeEngine engine = FakeEngine(texts: <int, String>{0: 'draft'});
    final PageContent content = PageContent(onPageError: (_, _) {});
    addTearDown(content.dispose);
    final PdfEngineDocument document = await engine.open(Uint8List(1));
    content.attach(document);
    final Completer<void> gate = engine.textGate = Completer<void>();
    final Future<PdfTextPage> late = content.loadText(0);
    content
      ..detach()
      ..attach(document);
    gate.complete();
    await late;
    expect(content.textOf(0), isNull);
  });

  testWidgets('ends a search with the viewer', (WidgetTester tester) async {
    await show(tester);
    List<PdfTextMatch>? matches;
    unawaited(
      viewer.controller!.searchText('a').then((List<PdfTextMatch> found) => matches = found),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(matches, isEmpty);
  });

  testWidgets('shows no old page of another size either', (WidgetTester tester) async {
    await show(tester);
    final ui.Image old = viewer.decoder.images.single;
    final Completer<void> gate = viewer.engine.renderGate = Completer<void>();
    await viewer.controller!.setScale(1.5);
    await tester.pump(const Duration(milliseconds: 500));
    viewer.engine.brokenPages.add(0);
    download.finish();
    await tester.pump(const Duration(milliseconds: 500));
    expect(old.debugDisposed, isFalse);
    gate.complete();
    await tester.pumpAndSettle();
    expect(old.debugDisposed, isTrue);
  });

  testWidgets('tries a page that failed again with the complete file', (WidgetTester tester) async {
    final FakeEngine engine = FakeEngine()..brokenPages.add(0);
    download = _Download(await engine.open(Uint8List(1)) as FakeDocument);
    viewer = ViewerTester(tester, engine: engine);
    await viewer.pump(
      params: PdfViewCreationParams(partialDocument: download, settings: PdfViewSettings()),
    );
    expect(viewer.decoder.images, isEmpty);
    engine.brokenPages.clear();
    download.finish();
    await tester.pumpAndSettle();
    expect(viewer.decoder.images, hasLength(1));
  });

  testWidgets('reports that the complete file does not open', (WidgetTester tester) async {
    await show(tester);
    download
      ..failure = 'broken'
      ..grow();
    await tester.pumpAndSettle();
    expect(viewer.events.last, 'error broken');

    unawaited(viewer.controller!.reload());
    await tester.pump();
    expect(download.closed, isTrue, reason: 'it is opened again');
  });

  testWidgets('closes the document with the viewer', (WidgetTester tester) async {
    await show(tester);
    await tester.pumpWidget(const SizedBox());
    expect(download.closed, isTrue);
    download.finish();
    await tester.pump();
  });
}
