import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import 'document_search.dart';
import 'page_content.dart';
import 'page_text.dart';
import 'text_selection.dart';
import 'viewer_options.dart';
import 'viewport_model.dart';
import 'viewport_navigator.dart';

/// Selection, copying and search, and the callbacks that report them.
class TextLayer {
  /// Creates the text layer over the pages in [content].
  TextLayer({
    required this.content,
    required this.navigator,
    required this.options,
    required this.callbacks,
  }) {
    selection.addListener(_onSelectionChanged);
  }

  /// Loads the text.
  final PageContent content;

  /// Scrolls to matches.
  final ViewportNavigator navigator;

  /// The live settings.
  final ViewerOptions options;

  /// Returns the callbacks to report to, or null once nobody listens.
  final PdfViewCallbacks? Function() callbacks;

  /// What the user selected.
  final TextSelectionModel selection = TextSelectionModel();

  /// What the app searched for.
  final DocumentSearch search = DocumentSearch();

  /// The number of pages, or 0 while no document is open.
  int pageCount = 0;

  /// Completes with the download of the document, if that goes on. A search waits for it.
  Completer<void>? completion;

  bool _disposed = false;

  // ------------------------------------------------------------- selection

  /// Whether the selection was made by touch, and so gets handles and a menu.
  final ValueNotifier<bool> touch = ValueNotifier<bool>(false);

  /// The range a drag started from: a word, or one position twice.
  ({PagePosition start, PagePosition end})? _anchor;

  /// Where a drag wants to extend the selection to.
  PagePoint? _extendTo;
  int _drag = 0;

  /// Whether a handle is dragged. It always leaves something selected.
  bool _byHandle = false;

  int _report = 0;
  String? _reportedText;

  /// Starts a selection at [at]; [extendSelection] completes it.
  Future<void> startSelection(PagePoint at) async {
    final int drag = ++_drag;
    _anchor = null;
    _extendTo = null;
    _byHandle = false;
    touch.value = false;
    selection.clear();
    final PdfTextPage text = await content.loadText(at.page);
    if (drag != _drag || _disposed || !options.enableTextSelection) return;
    final PagePosition position = (page: at.page, offset: text.caretAt(at.point));
    _anchor = (start: position, end: position);
    final PagePoint? to = _extendTo;
    if (to != null) extendSelection(to);
  }

  /// Selects the word at [at], if there is one. [extendSelection] then keeps
  /// the whole word selected.
  Future<void> selectWord(PagePoint at, {bool byTouch = false}) async {
    final int drag = ++_drag;
    _anchor = null;
    _extendTo = null;
    _byHandle = false;
    final PdfTextPage text = await content.loadText(at.page);
    if (drag != _drag || _disposed || !options.enableTextSelection) return;
    final ({int start, int end})? word = text.wordAt(at.point, slop: wordSlop);
    if (word == null) {
      selection.clear();
      return;
    }
    _anchor = (start: (page: at.page, offset: word.start), end: (page: at.page, offset: word.end));
    touch.value = byTouch;
    selection.select(_anchor!.start, _anchor!.end);
    final PagePoint? to = _extendTo;
    if (to != null) extendSelection(to);
  }

  /// Lets [extendSelection] move one end of the selection. Returns whether
  /// there is one.
  bool grabHandle({required bool start}) {
    if (selection.isEmpty) return false;
    _drag++;
    _extendTo = null;
    _byHandle = true;
    final PagePosition fixed = start ? selection.end : selection.start;
    _anchor = (start: fixed, end: fixed);
    return true;
  }

  /// Extends the selection from where it was started to [to].
  void extendSelection(PagePoint to) {
    _extendTo = to;
    final ({PagePosition start, PagePosition end})? anchor = _anchor;
    if (anchor == null) return;
    final PdfTextPage? text = content.textOf(to.page);
    if (text == null) {
      final int drag = _drag;
      unawaited(
        content.loadText(to.page).then((PdfTextPage loaded) {
          if (drag == _drag && !_disposed && _extendTo == to) {
            _extend(anchor, to, loaded);
          }
        }),
      );
      return;
    }
    _extend(anchor, to, text);
  }

  void _extend(({PagePosition start, PagePosition end}) anchor, PagePoint to, PdfTextPage text) {
    final PagePosition focus = (page: to.page, offset: text.caretAt(to.point));
    final bool before =
        focus.page < anchor.start.page ||
        (focus.page == anchor.start.page && focus.offset < anchor.start.offset);
    final bool after =
        focus.page > anchor.end.page ||
        (focus.page == anchor.end.page && focus.offset > anchor.end.offset);
    if (_byHandle && !before && !after) return;
    selection.select(before ? anchor.end : anchor.start, before || after ? focus : anchor.end);
  }

  /// Whether the selection covers the text at [at].
  bool isSelected(PagePoint at) {
    final PdfTextPage? text = content.textOf(at.page);
    if (text == null) return false;
    final ({int start, int end})? range = selection.rangeOn(at.page, text.text.length);
    return range != null &&
        text.rectsOf(range.start, range.end).any((Rect line) => line.contains(at.point));
  }

  /// Selects the whole document.
  void selectAll({bool byTouch = false}) {
    if (pageCount == 0 || !options.enableTextSelection) return;
    _drag++;
    touch.value = byTouch;
    selection.select(
      (page: 0, offset: 0),
      (page: pageCount - 1, offset: TextSelectionModel.endOfPage),
    );
  }

  /// Selects nothing.
  void clearSelection() {
    _drag++;
    _anchor = null;
    touch.value = false;
    selection.clear();
  }

  /// The selected text, or null without one.
  Future<String?> selectedText() async {
    if (selection.isEmpty || !options.enableTextSelection) return null;
    final String? text =
        selection.textIfLoaded(content.textOf) ?? await selection.readText(content.scanText);
    return text == null || text.isEmpty ? null : text;
  }

  /// Where the selected text is, one entry for each page it is on.
  Future<List<PdfTextArea>> selectedAreas() async {
    if (selection.isEmpty || !options.enableTextSelection) return const <PdfTextArea>[];
    final PagePosition start = selection.start;
    final PagePosition end = selection.end;
    final List<PdfTextArea> areas = <PdfTextArea>[];
    for (int page = start.page; page <= end.page; page++) {
      final PdfTextPage text = content.textOf(page) ?? await content.scanText(page);
      if (selection.isEmpty || selection.start != start || selection.end != end) {
        return const <PdfTextArea>[];
      }
      _addArea(areas, selection, page, text);
    }
    return areas;
  }

  static void _addArea(
    List<PdfTextArea> areas,
    TextSelectionModel selection,
    int page,
    PdfTextPage text,
  ) {
    final ({int start, int end})? range = selection.rangeOn(page, text.text.length);
    if (range == null) return;
    final List<Rect> rects = text.rectsOf(range.start, range.end);
    if (rects.isNotEmpty) areas.add(PdfTextArea(pageIndex: page, rects: rects));
  }

  /// The text that is selected now and where it is, or null without any.
  ///
  /// Reading it can take a while. What the user selects meanwhile changes
  /// nothing about it, and stays selected even with [clear].
  Future<PdfSelection?> takeSelection({required bool clear}) async {
    if (selection.isEmpty || !options.enableTextSelection) return null;
    final int drag = _drag;
    final TextSelectionModel chosen = selection.copy();
    final StringBuffer buffer = StringBuffer();
    final List<PdfTextArea> areas = <PdfTextArea>[];
    for (int page = chosen.start.page; page <= chosen.end.page; page++) {
      final PdfTextPage text = content.textOf(page) ?? await content.scanText(page);
      if (_disposed || !options.enableTextSelection) return null;
      chosen.appendText(buffer, page, text);
      _addArea(areas, chosen, page, text);
    }
    if (buffer.isEmpty) return null;
    if (clear && drag == _drag && selection.selectsLike(chosen)) clearSelection();
    return PdfSelection(text: buffer.toString(), areas: areas);
  }

  bool get _mayCopy => options.enableCopy && options.enableTextSelection;

  /// Copies the selected text, if that is allowed. Returns whether it is.
  ///
  /// With [clear], nothing is selected afterwards.
  bool copySelection({bool clear = false}) {
    if (!_mayCopy || selection.isEmpty) return false;
    // A browser only lets a page write to the clipboard while it handles the
    // key press, so text that is already here must not wait.
    final String? loaded = selection.textIfLoaded(content.textOf);
    if (loaded != null) {
      unawaited(_copy(loaded));
      if (clear) clearSelection();
    } else {
      unawaited(
        selectedText().then((String? text) {
          if (text == null || _disposed || !_mayCopy) return;
          unawaited(_copy(text));
          if (clear) clearSelection();
        }),
      );
    }
    return true;
  }

  Future<void> _copy(String text) async {
    if (text.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on PlatformException catch (error) {
      debugPrint('flutter_pdfview: copying failed: $error');
    }
  }

  void _onSelectionChanged() {
    final int report = ++_report;
    if (callbacks()?.onTextSelectionChanged == null) {
      _reportedText = null;
      return;
    }
    final String? text = selection.textIfLoaded(content.textOf);
    if (text != null) {
      _reportText(text);
      return;
    }
    unawaited(
      selection.readText(content.scanText).then((String? text) {
        if (text != null && report == _report && !_disposed) _reportText(text);
      }),
    );
  }

  void _reportText(String text) {
    final String? selected = text.isEmpty ? null : text;
    if (selected == _reportedText) return;
    // Null means the selection was cleared. Don't retain a whole book to deduplicate events.
    _reportedText = text.length <= 65536 ? selected : '';
    callbacks()?.onTextSelectionChanged?.call(selected);
  }

  // ---------------------------------------------------------------- search

  /// Searches the document and activates the first match.
  ///
  /// A search that a newer one or [clearSearch] replaces returns no matches.
  Future<List<PdfTextMatch>> searchText(String query, {required bool caseSensitive}) async {
    if (query.isEmpty || pageCount == 0) {
      clearSearch();
      return const <PdfTextMatch>[];
    }
    final List<SearchMatch>? found = await search.find(
      query,
      caseSensitive: caseSensitive,
      pageCount: completion?.future.then((_) => pageCount) ?? pageCount,
      loadText: content.scanText,
    );
    if (found == null || _disposed) return const <PdfTextMatch>[];
    if (found.isEmpty) {
      callbacks()?.onSearchResultChanged?.call(-1, 0);
      return const <PdfTextMatch>[];
    }
    activateMatch(0);
    return <PdfTextMatch>[for (int i = 0; i < found.length; i++) _describe(i)];
  }

  /// Makes the match at [index] the active one and scrolls to it.
  ///
  /// Returns null when there is no such match.
  PdfTextMatch? activateMatch(int index) {
    if (index < 0 || index >= search.matches.length) return null;
    search.current = index;
    final SearchMatch match = search.matches[index];
    if (navigator.viewport.layout != null) {
      if (match.rects.isEmpty) {
        navigator.goToPage(match.page, animate: true);
      } else {
        navigator.reveal(match.page, match.rects.first);
      }
    }
    callbacks()?.onSearchResultChanged?.call(index, search.matches.length);
    return _describe(index);
  }

  /// Activates the match [step] places from the current one, wrapping around.
  PdfTextMatch? stepMatch(int step) {
    final int count = search.matches.length;
    return count == 0 ? null : activateMatch((search.current + step) % count);
  }

  PdfTextMatch _describe(int index) {
    final SearchMatch match = search.matches[index];
    return PdfTextMatch(pageIndex: match.page, matchIndex: index, text: match.text);
  }

  /// Forgets the search and reports that there is none.
  void clearSearch() {
    search.clear();
    callbacks()?.onSearchResultChanged?.call(-1, 0);
  }

  /// Stops pending work.
  void dispose() {
    _disposed = true;
    _drag++;
    touch.dispose();
    selection.dispose();
    search.dispose();
  }
}
