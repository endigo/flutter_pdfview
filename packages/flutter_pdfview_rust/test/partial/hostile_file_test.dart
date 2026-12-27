@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_pdfview_rust/src/partial/block_reader.dart';
import 'package:flutter_pdfview_rust/src/partial/pdf_page_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

import 'memory_file.dart';

/// A PDF whose cross-references are a stream of [rows] with [widths].
class _Pdf {
  final BytesBuilder _out = BytesBuilder()..add(latin1.encode('%PDF-1.5\n'));
  final Map<int, int> offsets = <int, int>{};

  void add(int number, String dict, [List<int>? stream]) {
    offsets[number] = _out.length;
    _out.add(latin1.encode('$number 0 obj\n<<$dict'));
    if (stream != null) {
      _out
        ..add(latin1.encode('/Length ${stream.length}>>\nstream\n'))
        ..add(stream)
        ..add(latin1.encode('\nendstream\nendobj\n'));
    } else {
      _out.add(latin1.encode('>>\nendobj\n'));
    }
  }

  Future<PdfPageExtractor> open() {
    _out.add(latin1.encode('startxref\n${offsets.values.last}\n%%EOF\n'));
    return PdfPageExtractor.open(BlockReader(MemoryFile(_out.takeBytes())));
  }
}

void main() {
  for (final (String name, String dict, int length) in <(String, String, int)>[
    ('entries without a size', '/W[0 0 0]/Index[0 400000]', 1),
    ('entries that were never written', '/W[1 2 1]/Index[0 400000]', 4),
    ('the same entries again and again', '/W[1 0 0]/Index[0 400000 0 400000]', 800000),
    ('negative entries', '/W[1 2 1]/Index[-5 -1]', 4),
  ]) {
    test('refuses $name', () async {
      final _Pdf pdf = _Pdf()..add(1, '/Type/XRef/Size 9/Root 2 0 R$dict', Uint8List(length));
      await expectLater(pdf.open(), throwsFormatException);
    });
  }

  test('refuses a page that grows too much when decompressed', () async {
    const int streams = 3;
    final _Pdf pdf = _Pdf()
      ..add(1, '/Type/Catalog/Pages 2 0 R')
      ..add(2, '/Type/Pages/Count 1/Kids[3 0 R]')
      ..add(3, '/Type/Page/Parent 2 0 R/Resources[20 0 R 21 0 R 22 0 R]/MediaBox[0 0 9 9]');
    final String filler = 'a' * (7 << 20);
    for (int i = 0; i < streams; i++) {
      final List<int> data = zlib.encode(latin1.encode('${20 + i} 0 ($filler)'));
      pdf.add(10 + i, '/Type/ObjStm/N 1/First 5/Filter/FlateDecode', data);
    }
    final int at = pdf._out.length;
    final BytesBuilder rows = BytesBuilder();
    for (int number = 0; number < 30; number++) {
      final int kind = number >= 20 && number < 20 + streams ? 2 : 1;
      final int value = kind == 2 ? number - 10 : pdf.offsets[number] ?? at;
      rows.add(<int>[kind, value >> 24, value >> 16 & 255, value >> 8 & 255, value & 255, 0]);
    }
    pdf.add(29, '/Type/XRef/Size 30/W[1 4 1]/Root 1 0 R', rows.takeBytes());
    final PdfPageExtractor pages = await pdf.open();
    expect(pages.pageCount, 1);
    await expectLater(
      pages.extract(0),
      throwsA(
        isA<FormatException>().having(
          (FormatException e) => e.message,
          'message',
          contains('too large'),
        ),
      ),
    );
  });
}
