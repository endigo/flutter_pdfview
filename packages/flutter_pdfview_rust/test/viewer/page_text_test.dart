import 'dart:ui';

import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_text.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

void main() {
  final PdfPageText text = layOutText("Hello world\nit's fine");

  test('characterAt hits boxes only', () {
    expect(text.characterAt(charCenter(1)), 1);
    expect(text.characterAt(charCenter(2, line: 1)), 14);
    expect(text.characterAt(const Offset(300, 300)), isNull);
  });

  test('caretAt picks the nearer side of a character', () {
    expect(text.caretAt(charCenter(1) - const Offset(3, 0)), 1);
    expect(text.caretAt(charCenter(1) + const Offset(3, 0)), 2);
  });

  test('caretAt stays on the line past its end', () {
    expect(text.caretAt(const Offset(390, 26)), 11);
    expect(text.caretAt(const Offset(0, 26)), 0);
    expect(text.caretAt(const Offset(390, 46)), text.text.length);
  });

  test('caretAt follows right-to-left text', () {
    final PdfPageText rtl = PdfPageText('abc', <Rect>[
      for (int i = 0; i < 3; i++) Rect.fromLTWH(100 - i * 10, 0, 10, 10),
    ]);
    // The right half of the first character is before it.
    expect(rtl.caretAt(const Offset(108, 5)), 0);
    expect(rtl.caretAt(const Offset(102, 5)), 1);
    expect(rtl.caretAt(const Offset(80, 5)), 3);
  });

  test('surrogate pairs are never split', () {
    const Rect box = Rect.fromLTWH(10, 0, 10, 10);
    const PdfPageText emoji = PdfPageText('a\u{1F600}b', <Rect>[
      Rect.fromLTWH(0, 0, 10, 10),
      box,
      box,
      Rect.fromLTWH(20, 0, 10, 10),
    ]);
    expect(emoji.caretAt(const Offset(12, 5)), 1);
    expect(emoji.caretAt(const Offset(18, 5)), 3);
    expect(emoji.wordAt(2), (start: 1, end: 3));
  });

  test('wordAt finds words, also with an apostrophe', () {
    expect(text.wordAt(2), (start: 0, end: 5));
    expect(text.wordAt(5), (start: 5, end: 6));
    expect(text.wordAt(13), (start: 12, end: 16));
    expect(layOutText('\u{0441}\u{043B}\u{043E}\u{0432}\u{043E}!').wordAt(1), (start: 0, end: 5));
  });

  test('lineRects joins a line and separates lines', () {
    expect(text.lineRects(3, 15), const <Rect>[
      Rect.fromLTWH(50, 20, 80, 12),
      Rect.fromLTWH(20, 40, 30, 12),
    ]);
    expect(text.lineRects(5, 6), isEmpty);
  });
}
