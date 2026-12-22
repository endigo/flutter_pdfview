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

  test('a broad search fails explicitly without retaining partial matches', () async {
    final DocumentSearch search = DocumentSearch();
    addTearDown(search.dispose);
    final PdfPageText text = layOutText('x' * 1001);
    await expectLater(
      search.find('x', caseSensitive: true, pageCount: 100, loadText: (_) async => text),
      throwsA(
        isA<StateError>().having((StateError e) => e.message, 'message', contains('specific')),
      ),
    );
    expect(search.matches, isEmpty);
    expect(search.matchesOn(0), isEmpty);
    expect(
      await search.find('x', caseSensitive: true, pageCount: 1, loadText: (_) async => text),
      hasLength(1001),
    );
  });
}
