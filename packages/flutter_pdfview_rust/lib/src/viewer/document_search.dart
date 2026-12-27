import 'dart:async';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import 'text_matcher.dart';

/// One occurrence of the search text.
class SearchMatch {
  /// Creates a match on [page] covering [rects], in points.
  const SearchMatch({required this.page, required this.text, required this.rects});

  /// The zero-based page.
  final int page;

  /// The text as it is written in the document.
  final String text;

  /// One rectangle per line of the match.
  final List<Rect> rects;
}

/// The matches of the last search and which of them is active.
class DocumentSearch extends ChangeNotifier {
  List<SearchMatch> _matches = const <SearchMatch>[];
  Map<int, List<int>> _byPage = const <int, List<int>>{};
  int _current = -1;
  int _run = 0;
  bool _isHeld = false;

  /// What the last search waits for.
  Completer<void>? _waiting;

  /// Every match, in document order.
  List<SearchMatch> get matches => _matches;

  /// The index of the active match, or -1.
  int get current => _current;

  set current(int value) {
    if (value == _current) return;
    _current = value;
    notifyListeners();
  }

  /// The indexes of the matches on [page].
  List<int> matchesOn(int page) => _byPage[page] ?? const <int>[];

  /// Whether searches have to wait, as the document is not complete.
  set isHeld(bool value) {
    _isHeld = value;
    if (!value) _wake();
  }

  int _start() {
    _run++;
    _wake();
    return _run;
  }

  void _wake() {
    _waiting?.complete();
    _waiting = null;
  }

  /// Searches [pageCount] pages for [query] and keeps the result.
  ///
  /// Returns null when a newer search or [clear] took over.
  Future<List<SearchMatch>?> find(
    String query, {
    required bool caseSensitive,
    required int Function() pageCount,
    required Future<PdfTextPage> Function(int page) loadText,
  }) async {
    final int run = _start();
    final List<SearchMatch> found = <SearchMatch>[];
    final Map<int, List<int>> byPage = <int, List<int>>{};
    // Also when nothing holds it, so that a search replaced at once reads nothing.
    await (_isHeld ? (_waiting = Completer<void>()).future : null);
    if (run != _run) return null;
    final int count = pageCount();
    int remainingUnits = 8 << 20;
    int remainingRects = 250000;
    final Stopwatch slice = Stopwatch()..start();
    pages:
    for (int page = 0; page < count; page++) {
      final PdfTextPage text = await loadText(page);
      if (run != _run) return null;
      for (final ({int start, int end}) match in findTextMatches(
        text.text,
        query,
        caseSensitive: caseSensitive,
      )) {
        remainingUnits -= match.end - match.start;
        if (remainingUnits < 0) break pages;
        final List<Rect> rects = text.rectsOf(match.start, match.end);
        remainingRects -= rects.length;
        if (remainingRects < 0) break pages;
        (byPage[page] ??= <int>[]).add(found.length);
        found.add(
          SearchMatch(page: page, text: text.text.substring(match.start, match.end), rects: rects),
        );
        if (found.length == 100000 || remainingUnits == 0 || remainingRects == 0) break pages;
      }
      // Text that is already loaded arrives without returning to the event
      // loop, so a long document would otherwise hold up frames.
      if (slice.elapsedMilliseconds >= 6) {
        await Future<void>.delayed(Duration.zero);
        if (run != _run) return null;
        slice.reset();
      }
    }
    _matches = found;
    _byPage = byPage;
    _current = -1;
    notifyListeners();
    return found;
  }

  /// Forgets the matches and stops a running search.
  void clear() {
    _start();
    if (_matches.isEmpty) return;
    _matches = const <SearchMatch>[];
    _byPage = const <int, List<int>>{};
    _current = -1;
    notifyListeners();
  }

  @override
  void dispose() {
    _start();
    _matches = const <SearchMatch>[];
    _byPage = const <int, List<int>>{};
    super.dispose();
  }
}
