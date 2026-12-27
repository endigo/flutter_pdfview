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

Matcher _refuses(String reason) => throwsA(
  isA<FormatException>().having((FormatException e) => e.message, 'message', contains(reason)),
);

void main() {
  for (final (String name, String dict, int length, String reason)
      in <(String, String, int, String)>[
        ('entries without a size', '/Size 400000/W[0 0 0]', 1, 'not valid'),
        ('entries that were never written', '/Size 400000/W[1 2 1]', 4, 'missing'),
        ('more entries than objects', '/Size 9/W[1 2 1]/Index[0 30]', 120, 'not valid'),
        ('negative entries', '/Size 9/W[1 2 1]/Index[-5 -1]', 4, 'not valid'),
        (
          'the same entries again and again',
          '/Size 400000/W[1 0 0]/Index[0 400000 0 400000]',
          800000,
          'Too many',
        ),
      ]) {
    test('refuses $name', () async {
      final _Pdf pdf = _Pdf()
        ..add(1, '/Type/Catalog/Pages 2 0 R')
        ..add(2, '/Type/Pages/Count 1/Kids[3 0 R]')
        ..add(3, '/Type/XRef/Root 1 0 R$dict', Uint8List(length));
      await expectLater(pdf.open(), _refuses(reason));
    });
  }

  test('refuses a table that lists the same entries again and again', () async {
    final String part = '0 200000\n${'0000000009 00000 n \n' * 200000}';
    final Uint8List file = latin1.encode(
      '%PDF-1.4\nxref\n${part * 3}trailer\n<</Size 200000/Root 1 0 R>>\nstartxref\n9\n%%EOF\n',
    );
    await expectLater(PdfPageExtractor.open(BlockReader(MemoryFile(file))), _refuses('Too many'));
  });

  test('counts the entries of all tables', () async {
    final String part = '0 200000\n${'0000000009 00000 n \n' * 200000}';
    final String first = '%PDF-1.4\nxref\n${part * 2}trailer\n<</Size 200000/Root 1 0 R>>\n';
    final Uint8List file = latin1.encode(
      '${first}xref\n${part}trailer\n<</Size 200000/Root 1 0 R/Prev 9>>\n'
      'startxref\n${first.length}\n%%EOF\n',
    );
    await expectLater(PdfPageExtractor.open(BlockReader(MemoryFile(file))), _refuses('Too many'));
  });

  for (final (String name, int size) in <(String, int)>[('one', 1 << 20), ('too much', 3 << 20)]) {
    test('inherits $name from the page tree', () async {
      final _Pdf pdf = _Pdf()
        ..add(1, '/Type/Catalog/Pages 2 0 R')
        ..add(2, '/Type/Pages/Count 1/Kids[3 0 R]/Resources(${'a' * size})')
        ..add(3, '/Type/Page/Parent 2 0 R/MediaBox[0 0 9 9]');
      final BytesBuilder rows = BytesBuilder();
      for (int number = 0; number < 4; number++) {
        final int at = pdf.offsets[number] ?? 0;
        rows.add(<int>[1, at >> 24, at >> 16 & 255, at >> 8 & 255, at & 255, 0]);
      }
      pdf.add(4, '/Type/XRef/Size 4/W[1 4 1]/Root 1 0 R', rows.takeBytes());
      if (size > 2 << 20) return expectLater(pdf.open(), _refuses('too large'));
      expect(await (await pdf.open()).extract(0), hasLength(greaterThan(size)));
    });
  }

  test('finds a page before one that is too large', () async {
    final _Pdf pdf = _Pdf()
      ..add(1, '/Type/Catalog/Pages 2 0 R')
      ..add(2, '/Type/Pages/Count 3/Kids[3 0 R 4 0 R]')
      ..add(3, '/Type/Page/Parent 2 0 R/MediaBox[0 0 9 9]')
      ..add(4, '/Type/Pages/Parent 2 0 R/Count 2/Kids[]/A(${'a' * (3 << 20)})');
    final BytesBuilder rows = BytesBuilder();
    for (int number = 0; number < 5; number++) {
      final int at = pdf.offsets[number] ?? 0;
      rows.add(<int>[1, at >> 24, at >> 16 & 255, at >> 8 & 255, at & 255, 0]);
    }
    pdf.add(5, '/Type/XRef/Size 5/W[1 4 1]/Root 1 0 R', rows.takeBytes());
    final PdfPageExtractor pages = await pdf.open();
    expect(await pages.extract(0), isNotEmpty);
    await expectLater(pages.extract(1), _refuses('missing'));
  });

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
    await expectLater(pages.extract(0), _refuses('too large'));
  });
}
