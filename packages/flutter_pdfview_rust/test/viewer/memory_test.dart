import 'dart:ui';

import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/document_search.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_content.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

void main() {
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

  test('a broad search stops at the limit and keeps the first results in order', () async {
    final DocumentSearch search = DocumentSearch();
    addTearDown(search.dispose);
    final PdfPageText text = layOutText('x' * 1001);
    int loaded = 0;
    final results = await search.find(
      'x',
      caseSensitive: true,
      pageCount: 200,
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
      await search.find('x', caseSensitive: true, pageCount: 1, loadText: (_) async => text),
      hasLength(1001),
    );
  });
}
