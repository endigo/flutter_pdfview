@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/engine/engine_factory.dart';
import 'package:flutter_pdfview_rust/src/partial/block_reader.dart';
import 'package:flutter_pdfview_rust/src/partial/pdf_page_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

import 'memory_file.dart';

const String _assets = '../flutter_pdfview/example/assets';

void main() {
  late PdfEngine engine;
  setUpAll(() => engine = createPdfEngine());

  Future<Uint8List> draw(PdfEngineDocument document, int page) async {
    final Size size = document.pageSizes[page];
    final double scale = 400 / size.longestSide;
    return (await document
        .render(
          PdfRenderRequest(
            pageIndex: page,
            scale: scale,
            width: (size.width * scale).ceil(),
            height: (size.height * scale).ceil(),
          ),
        )
        .pixels)!;
  }

  /// Compares pages of the file at [path] with the ones taken out of it.
  Future<void> compare(String path) async {
    final Uint8List bytes = File(path).readAsBytesSync();
    final MemoryFile file = MemoryFile(bytes);
    final PdfPageExtractor pages = await PdfPageExtractor.open(BlockReader(file));
    final PdfEngineDocument whole = await engine.open(bytes);
    addTearDown(whole.close);
    expect(pages.pageCount, whole.pageSizes.length);
    for (int page = 0; page < pages.pageCount; page++) {
      final PdfEngineDocument single = await engine.open(await pages.extract(page));
      expect(single.pageSizes, <Size>[whole.pageSizes[page]], reason: 'page $page');
      expect(
        (await single.pageText(0)).text,
        (await whole.pageText(page)).text,
        reason: 'page $page',
      );
      expect(await draw(single, 0), await draw(whole, page), reason: 'page $page');
      await single.close();
    }
  }

  for (final String name in <String>[
    'coast',
    'demo-fonts',
    'demo-landscape',
    'demo-link',
    'demo-outline',
    'demo-rtl',
    'demo-text',
    'demo',
  ]) {
    test('$name.pdf looks the same page by page', () => compare('$_assets/$name.pdf'));
  }

  for (final String name in <String>['compressed', 'linearized']) {
    test('$name.pdf looks the same page by page', () => compare('test/partial/fixtures/$name.pdf'));
  }

  test('reads only a part of a long file', () async {
    final MemoryFile file = MemoryFile(File('$_assets/demo.pdf').readAsBytesSync());
    final PdfPageExtractor pages = await PdfPageExtractor.open(BlockReader(file));
    await pages.extract(20);
    expect(file.total, lessThan(file.length / 2));
  });

  test('waits for the whole file if it is encrypted or broken', () async {
    for (final String name in <String>['demo-protected', 'corrupted']) {
      final MemoryFile file = MemoryFile(File('$_assets/$name.pdf').readAsBytesSync());
      await expectLater(PdfPageExtractor.open(BlockReader(file)), throwsFormatException);
    }
  });
}
