import 'package:flutter_pdfview_rust/src/viewer/text_matcher.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> find(String text, String query, {bool caseSensitive = false}) => <String>[
  for (final (:int start, :int end) in findTextMatches(text, query, caseSensitive: caseSensitive))
    '$start:${text.substring(start, end)}',
];

void main() {
  test('ignores case unless asked not to', () {
    expect(find('Invoice INVOICE invoice', 'invoice'), <String>[
      '0:Invoice',
      '8:INVOICE',
      '16:invoice',
    ]);
    expect(find('Invoice INVOICE invoice', 'invoice', caseSensitive: true), <String>['16:invoice']);
  });

  test('offsets stay right after a character whose folding is longer', () {
    expect(find('\u{0130}\u{0130} Straße STRASSE end', 'strasse'), <String>[
      '3:Straße',
      '10:STRASSE',
    ]);
    expect(find('\u{0130}\u{0130}\u{0130} end', 'END'), <String>['4:end']);
  });

  test('ligatures match the letters they stand for', () {
    expect(find('the of\u{FB01}ce', 'office'), <String>['4:of\u{FB01}ce']);
    expect(find('the o\u{FB03}ce', 'OFFICE'), <String>['4:o\u{FB03}ce']);
    // Part of a ligature selects all of it, once.
    expect(find('\u{FB00}', 'f'), <String>['0:\u{FB00}']);
  });

  test('both forms of a small sigma match', () {
    expect(
      find(
        '\u{039F}\u{0394}\u{039F}\u{03A3} \u{03BF}\u{03B4}\u{03BF}\u{03C2}',
        '\u{03BF}\u{03B4}\u{03BF}\u{03C3}',
      ),
      hasLength(2),
    );
  });

  test('surrogate pairs keep offsets right', () {
    expect(find('\u{1F600}\u{1F600}x', 'X'), <String>['4:x']);
    expect(find('a\u{1F600}', '\u{1F600}'), <String>['1:\u{1F600}']);
  });

  test('white space matches a line break', () {
    expect(find('total \n amount', 'total amount'), <String>['0:total \n amount']);
    expect(find('total\namount', 'Total Amount'), <String>['0:total\namount']);
  });

  test('matches do not overlap, and an empty query has none', () {
    expect(find('aaaa', 'aa'), <String>['0:aa', '2:aa']);
    expect(find('abc', ''), isEmpty);
    expect(find('', 'abc'), isEmpty);
  });
}
