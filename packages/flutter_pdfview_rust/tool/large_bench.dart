// Run via scripts/bench/large_bench.py or set PDF_PATH, DOCS and CYCLES.
import 'dart:io';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/flutter_pdfview_rust_platform.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _draw(PdfPlatformDocument doc, int page) async {
  final PdfPageRenderParams request = PdfPageRenderParams(
    pageIndex: page,
    scale: 1,
    width: 595,
    height: 842,
  );
  if (await doc.render(request).pixels == null) throw StateError('Cancelled');
}

int _mib(int bytes) => (bytes / (1 << 20)).round();

void main() {
  test('open, render and close', () async {
    final FlutterPdfViewRust platform = FlutterPdfViewRust();
    final PdfDocumentParams params = PdfDocumentParams(filePath: Platform.environment['PDF_PATH']!);
    final int count = int.parse(Platform.environment['DOCS'] ?? '1');
    final int cycles = int.parse(Platform.environment['CYCLES'] ?? '1');
    for (int cycle = 1; cycle <= cycles; cycle++) {
      final List<PdfPlatformDocument> docs = <PdfPlatformDocument>[];
      String timing = '';
      try {
        for (int i = 0; i < count; i++) {
          final Stopwatch timer = Stopwatch()..start();
          final PdfPlatformDocument doc = await platform.openDocument(params);
          docs.add(doc);
          await _draw(doc, 0);
          final int first = timer.elapsedMicroseconds;
          await _draw(doc, doc.pageSizes.length - 1);
          final int jump = timer.elapsedMicroseconds - first;
          timing = '${first / 1000} ${jump / 1000}';
        }
      } on PdfDocumentException catch (error) {
        timing = 'error(${error.error.name}) -';
      }
      if (cycles == 1) await Future<void>.delayed(const Duration(milliseconds: 250));
      final int peak = ProcessInfo.maxRss;
      final int settled = ProcessInfo.currentRss;
      for (final PdfPlatformDocument doc in docs) {
        await doc.close();
      }
      if (cycle == 1 || cycle % 20 == 0 || cycle == cycles) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        // ignore: avoid_print
        print('RSS $cycle $timing ${_mib(peak)} ${_mib(settled)} ${_mib(ProcessInfo.currentRss)}');
      }
      if (timing.startsWith('error')) break;
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
