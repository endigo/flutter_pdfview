import 'dart:ui';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/viewer/document_search.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_content.dart';
import 'package:flutter_pdfview_rust/src/viewer/rust_pdf_view_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

void main() {
  testWidgets('a drag reaches a page evicted as soon as it loads', (tester) async {
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(texts: <int, String>{0: 'A', 3: 'x' * 350000}),
    );
    await viewer.pump(settings: PdfViewSettings(enableSwipe: false));
    final RustPdfViewController controller = viewer.controller! as RustPdfViewController;
    controller.updateCallbacks(const PdfViewCallbacks());
    final layer = controller.core.text;
    await layer.startSelection((page: 0, point: charCenter(0)));
    layer.extendSelection((page: 3, point: charCenter(2)));
    await tester.pump();
    expect(layer.content.textOf(3), isNull);
    expect(layer.selection.isEmpty, isFalse);
    expect(layer.selection.end.page, 3);
  });

  testWidgets('clearing without a listener allows reporting the same word again', (tester) async {
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(texts: const <int, String>{0: 'A'}),
    );
    await viewer.pump();
    final RustPdfViewController controller = viewer.controller! as RustPdfViewController;
    final layer = controller.core.text;
    final word = (page: 0, point: charCenter(0));
    await layer.selectWord(word);
    controller.updateCallbacks(const PdfViewCallbacks());
    layer.clearSelection();
    controller.updateCallbacks(viewer.callbacks);
    await layer.selectWord(word);
    expect(viewer.events.where((e) => e == 'selection A'), hasLength(2));
  });

  test('scanning does not retain page text and visible pages survive eviction', () async {
    final PageContent content = PageContent(onPageError: (_, Object error) => fail('$error'))
      ..attach(FakeDocument(FakeEngine(pageSizes: List<Size>.filled(100, const Size(400, 600)))))
      ..reserve(0, 0);
    addTearDown(content.dispose);
    for (int i = 0; i < 40; i++) {
      await content.loadText(i);
    }
    expect(content.textOf(0), isNotNull);
    expect(content.textOf(1), isNull);
    expect(content.textOf(39), isNotNull);
    await content.scanText(40);
    expect(content.textOf(40), isNull);
  });

  test('a search that is replaced at once reads nothing', () async {
    final DocumentSearch search = DocumentSearch();
    addTearDown(search.dispose);
    int loaded = 0;
    Future<List<SearchMatch>?> find() => search.find(
      'x',
      caseSensitive: true,
      pageCount: () => 1,
      loadText: (_) async {
        loaded++;
        return layOutText('x');
      },
    );
    final Future<List<SearchMatch>?> replaced = find();
    expect(await find(), hasLength(1));
    expect(await replaced, isNull);
    expect(loaded, 1);
  });

  test('a broad search stops at the limit and keeps the first results in order', () async {
    final DocumentSearch search = DocumentSearch();
    addTearDown(search.dispose);
    final PdfTextPage text = layOutText('x' * 1001);
    int loaded = 0;
    final results = await search.find(
      'x',
      caseSensitive: true,
      pageCount: () => 200,
      loadText: (int page) async {
        loaded++;
        return text;
      },
    );
    expect(loaded, 100);
    expect(results, hasLength(100000));
    expect(search.matches.first.page, 0);
    expect(search.matches.last.page, 99);
    expect(search.matchesOn(99), hasLength(901));
    expect(search.matchesOn(99).last, 99999);
    expect(search.matchesOn(100), isEmpty);
    expect(
      await search.find('x', caseSensitive: true, pageCount: () => 1, loadText: (_) async => text),
      hasLength(1001),
    );
  });
}
