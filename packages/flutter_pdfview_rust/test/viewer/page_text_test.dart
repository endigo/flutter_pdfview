import 'dart:ui';

import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_text.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

void main() {
  final PdfTextPage text = layOutText("Hello world\nit's fine");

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
    final PdfTextPage rtl = PdfTextPage(
      text: 'abc',
      boxes: <Rect>[for (int i = 0; i < 3; i++) Rect.fromLTWH(100 - i * 10, 0, 10, 10)],
    );
    // The right half of the first character is before it.
    expect(rtl.caretAt(const Offset(108, 5)), 0);
    expect(rtl.caretAt(const Offset(102, 5)), 1);
    expect(rtl.caretAt(const Offset(80, 5)), 3);
  });

  test('surrogate pairs are never split', () {
    const Rect box = Rect.fromLTWH(10, 0, 10, 10);
    const PdfTextPage emoji = PdfTextPage(
      text: 'a\u{1F600}b',
      boxes: <Rect>[Rect.fromLTWH(0, 0, 10, 10), box, box, Rect.fromLTWH(20, 0, 10, 10)],
    );
    expect(emoji.caretAt(const Offset(12, 5)), 1);
    expect(emoji.caretAt(const Offset(18, 5)), 3);
  });
}
