// Run flutter test --no-pub -r expanded tool/viewer_memory.dart after make_large.py.
import 'dart:io';
import 'dart:ui';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/document/rust_pdf_document.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/document_search.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_content.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_layout.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_renderer.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewer_services.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewport_model.dart';
import 'package:flutter_test/flutter_test.dart';

void _sample(String label) {
  // ignore: avoid_print
  print('$label RSS ${ProcessInfo.currentRss >> 20} MiB, peak ${ProcessInfo.maxRss >> 20} MiB');
}

void main() {
  test('viewer and shared thumbnails on 10,000 pages', () async {
    const ViewerServices services = ViewerServices();
    final PdfFileEngine engine = services.createEngine() as PdfFileEngine;
    final PdfEngineDocument doc = await engine.openFile('../../build/large/text.pdf');
    final RustPdfDocument thumbnails = RustPdfDocument(doc);
    addTearDown(thumbnails.close);
    _sample('open');
    final PageContent content = PageContent(onPageError: (_, Object e) => fail('$e'))..attach(doc);
    addTearDown(content.dispose);
    final DocumentSearch search = DocumentSearch();
    addTearDown(search.dispose);
    await search.find(
      'Search',
      caseSensitive: true,
      pageCount: () => doc.pageSizes.length,
      loadText: content.scanText,
    );
    expect(search.matches, hasLength(10000));
    expect(content.textOf(0), isNull);
    _sample('10,000 matches');
    search.clear();
    for (int i = 0; i < 200; i++) {
      await content.loadText(i);
      final PdfPlatformRender render = thumbnails.render(
        PdfPageRenderParams(pageIndex: i, scale: 0.2, width: 119, height: 169),
      );
      expect(await render.pixels, hasLength(119 * 169 * 4));
    }
    expect(content.textOf(0), isNull);
    expect(content.textOf(199), isNotNull);
    _sample('200 shared thumbnail renders and 32 text pages');
    final ViewportModel viewport = ViewportModel()
      ..setLayout(
        PageLayout(
          pageSizes: doc.pageSizes,
          viewport: const Size(400, 600),
          fitPolicy: FitPolicy.WIDTH,
          horizontal: false,
          paged: false,
          alignment: PageAlignment.center,
          gap: 8,
        ),
        alignTop: false,
      );
    addTearDown(viewport.dispose);
    final PageRenderer renderer = PageRenderer(
      decodePixels: services.decodePixels,
      onPageError: (_, Object e) => fail('$e'),
    )..attach(doc, doc.pageSizes);
    for (int page = 0; page < 30; page++) {
      viewport.reset(page: page);
      renderer.update(viewport: viewport, devicePixelRatio: 2, dark: false, settled: true);
      while (!renderer.isIdle) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(renderer.cache.bytes, lessThanOrEqualTo(renderer.cache.maxBytes));
    }
    _sample('30 pages, ${renderer.cache.bytes >> 20} MiB tiles');
    renderer.dispose();
    await thumbnails.close();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    _sample('closed');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
