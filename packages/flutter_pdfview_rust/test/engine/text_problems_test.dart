// Runs the real engine, which the build hook compiles for the host.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/engine/engine_factory.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the engine returns for the PDFs whose text is still wrong. A change fails here,
/// for better or worse: take a file out once it is right.
const Map<String, String> stillWrong = <String, String>{
  // Drawn row by row, columns look the same as the cells of a table.
  'columns_by_row': 'left line 0 right line 0\nleft line 1 right line 1\nleft line 2 right line 2',
  // rust/src/appearance/substitution.rs keeps one character per glyph of a font that is
  // not embedded.
  'ligature_name': 'ofce',
};

void main() {
  const String folder = 'test/engine/text_problems';
  final Map<String, Object?> expected =
      jsonDecode(File('$folder/expected.json').readAsStringSync()) as Map<String, Object?>;
  final PdfEngine engine = createPdfEngine();

  test('every file has an expected text', () {
    final Set<String> files = <String>{
      for (final FileSystemEntity file in Directory(folder).listSync())
        if (file.path.endsWith('.pdf')) file.uri.pathSegments.last.replaceAll('.pdf', ''),
    };
    expect(files, expected.keys.toSet());
    expect(files, containsAll(stillWrong.keys));
  });

  for (final MapEntry<String, Object?> entry in expected.entries) {
    final String? wrong = stillWrong[entry.key];
    test('${entry.key}${wrong == null ? '' : ' (still wrong)'}', () async {
      final PdfEngineDocument document = await engine.open(
        File('$folder/${entry.key}.pdf').readAsBytesSync(),
      );
      addTearDown(document.close);
      expect((await document.pageText(0)).text, wrong ?? entry.value);
    });
  }
}
