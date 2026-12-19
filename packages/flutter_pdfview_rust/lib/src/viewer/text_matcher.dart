/// Finds every occurrence of [query] in [text].
///
/// The ranges are offsets into [text] itself. Case folding can change the
/// length of a string (a sharp s becomes "ss"), so the search runs on a folded
/// copy that remembers where each of its code units came from. A run of white
/// space matches any other, because a phrase may continue on the next line.
List<({int start, int end})> findTextMatches(
  String text,
  String query, {
  bool caseSensitive = false,
}) {
  final String needle = _Folded(query, caseSensitive: caseSensitive).text;
  final List<({int start, int end})> matches = <({int start, int end})>[];
  if (needle.isEmpty) return matches;
  final _Folded folded = _Folded(text, caseSensitive: caseSensitive);
  int from = 0;
  while (true) {
    final int found = folded.text.indexOf(needle, from);
    if (found < 0) return matches;
    final int start = folded.starts[found];
    final int end = folded.ends[found + needle.length - 1];
    matches.add((start: start, end: end));
    from = found + needle.length;
    // A match that ended inside an expanded character used all of it.
    while (from < folded.starts.length && folded.starts[from] < end) {
      from++;
    }
  }
}

/// A folded string with the source range of each code unit.
class _Folded {
  _Folded(String source, {required bool caseSensitive}) {
    final StringBuffer buffer = StringBuffer();
    int index = 0;
    bool afterSpace = false;
    for (final int rune in source.runes) {
      final int end = index + (rune > 0xFFFF ? 2 : 1);
      if (_isSpace(rune)) {
        if (afterSpace) {
          ends.last = end;
        } else {
          buffer.write(' ');
          starts.add(index);
          ends.add(end);
        }
        afterSpace = true;
      } else {
        afterSpace = false;
        final String character = String.fromCharCode(rune);
        final String folded = caseSensitive
            ? character
            : _specialFoldings[rune] ?? character.toLowerCase();
        buffer.write(folded);
        for (int i = 0; i < folded.length; i++) {
          starts.add(index);
          ends.add(end);
        }
      }
      index = end;
    }
    text = buffer.toString();
  }

  late final String text;
  final List<int> starts = <int>[];
  final List<int> ends = <int>[];

  static bool _isSpace(int rune) =>
      rune == 0x20 || (rune >= 0x09 && rune <= 0x0D) || rune == 0xA0 || rune == 0x2028;

  /// Full case foldings that `toLowerCase` leaves out or that differ between
  /// the Dart VM and JavaScript. Ligatures are common in typeset documents.
  static const Map<int, String> _specialFoldings = <int, String>{
    0x00DF: 'ss',
    0x0130: 'i\u{0307}',
    0x03C2: '\u{03C3}',
    0x1E9E: 'ss',
    0xFB00: 'ff',
    0xFB01: 'fi',
    0xFB02: 'fl',
    0xFB03: 'ffi',
    0xFB04: 'ffl',
    0xFB05: 'st',
    0xFB06: 'st',
  };
}
