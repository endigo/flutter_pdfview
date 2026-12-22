import 'dart:async';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import 'page_text.dart';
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

  /// Searches [pageCount] pages for [query] and keeps the result.
  ///
  /// Returns null when a newer search or [clear] took over.
  Future<List<SearchMatch>?> find(
    String query, {
    required bool caseSensitive,
    required int pageCount,
    required Future<PdfPageText> Function(int page) loadText,
  }) async {
    final int run = ++_run;
    final List<SearchMatch> found = <SearchMatch>[];
    final Map<int, List<int>> byPage = <int, List<int>>{};
    int remainingUnits = 8 << 20;
    int remainingRects = 250000;
    final Stopwatch slice = Stopwatch()..start();
    for (int page = 0; page < pageCount; page++) {
      final PdfPageText text = await loadText(page);
      if (run != _run) return null;
      for (final ({int start, int end}) match in findTextMatches(
        text.text,
        query,
        caseSensitive: caseSensitive,
      )) {
        remainingUnits -= match.end - match.start;
        final List<Rect> rects = text.lineRects(match.start, match.end);
        remainingRects -= rects.length;
        if (found.length >= 100000 || remainingUnits < 0 || remainingRects < 0) {
          clear();
          throw StateError('Too many PDF search results. Try a more specific query.');
        }
        (byPage[page] ??= <int>[]).add(found.length);
        found.add(
          SearchMatch(page: page, text: text.text.substring(match.start, match.end), rects: rects),
        );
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
    _run++;
    if (_matches.isEmpty) return;
    _matches = const <SearchMatch>[];
    _byPage = const <int, List<int>>{};
    _current = -1;
    notifyListeners();
  }

  @override
  void dispose() {
    _run++;
    _matches = const <SearchMatch>[];
    _byPage = const <int, List<int>>{};
    super.dispose();
  }
}
