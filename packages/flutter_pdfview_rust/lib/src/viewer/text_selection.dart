import 'package:flutter/foundation.dart';

import '../engine/engine.dart';

/// A position between two characters: an offset into the text of a page.
typedef PagePosition = ({int page, int offset});

/// The selected range of text, which may span pages.
class TextSelectionModel extends ChangeNotifier {
  PagePosition? _anchor;
  PagePosition? _focus;

  /// Stands for the end of a page whose text is not loaded yet.
  static const int endOfPage = 0x3FFFFFFF;

  static int _compare(PagePosition a, PagePosition b) =>
      a.page != b.page ? a.page.compareTo(b.page) : a.offset.compareTo(b.offset);

  /// Whether nothing is selected.
  bool get isEmpty => _anchor == null || _compare(_anchor!, _focus!) == 0;

  /// The earlier end. Only valid when not [isEmpty].
  PagePosition get start => _compare(_anchor!, _focus!) <= 0 ? _anchor! : _focus!;

  /// The later end. Only valid when not [isEmpty].
  PagePosition get end => _compare(_anchor!, _focus!) <= 0 ? _focus! : _anchor!;

  /// Selects from [anchor] to [focus], in either order.
  void select(PagePosition anchor, PagePosition focus) {
    if (anchor == _anchor && focus == _focus) return;
    _anchor = anchor;
    _focus = focus;
    notifyListeners();
  }

  /// Whether [other] selects the same.
  bool selectsLike(TextSelectionModel other) =>
      isEmpty ? other.isEmpty : !other.isEmpty && start == other.start && end == other.end;

  /// A selection of the same text that no longer changes with this one.
  TextSelectionModel copy() => TextSelectionModel()
    .._anchor = _anchor
    .._focus = _focus;

  /// Selects nothing.
  void clear() {
    if (_anchor == null) return;
    _anchor = null;
    _focus = null;
    notifyListeners();
  }

  /// Whether the selection reaches [page].
  bool covers(int page) => !isEmpty && page >= start.page && page <= end.page;

  /// The selected part of [page], whose text has [length] code units.
  ({int start, int end})? rangeOn(int page, int length) {
    if (!covers(page)) return null;
    final int from = page == start.page ? start.offset.clamp(0, length) : 0;
    final int to = page == end.page ? end.offset.clamp(0, length) : length;
    return from < to ? (start: from, end: to) : null;
  }

  /// The selected text if [textOf] has every page of it, else null.
  String? textIfLoaded(PdfTextPage? Function(int page) textOf) {
    if (isEmpty) return '';
    final StringBuffer buffer = StringBuffer();
    for (int page = start.page; page <= end.page; page++) {
      final PdfTextPage? text = textOf(page);
      if (text == null) return null;
      appendText(buffer, page, text);
    }
    return buffer.toString();
  }

  /// The selected text, loading the pages it spans with [load].
  ///
  /// Returns null when the selection changed meanwhile.
  Future<String?> readText(Future<PdfTextPage> Function(int page) load) async {
    if (isEmpty) return '';
    final PagePosition from = start;
    final PagePosition to = end;
    final StringBuffer buffer = StringBuffer();
    for (int page = from.page; page <= to.page; page++) {
      final PdfTextPage text = await load(page);
      if (isEmpty || start != from || end != to) return null;
      appendText(buffer, page, text);
    }
    return buffer.toString();
  }

  /// Adds the selected part of [page], whose text is [text], to [buffer].
  void appendText(StringBuffer buffer, int page, PdfTextPage text) {
    final ({int start, int end})? range = rangeOn(page, text.text.length);
    if (range == null) return;
    final String part = text.text.substring(range.start, range.end);
    buffer.write(part);
    if (page < end.page && !part.endsWith('\n')) buffer.write('\n');
  }
}
