import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';

/// Loads the text and links of pages on demand and keeps the recent ones.
///
/// Notifies when the text or links of a page have arrived.
class PageContent extends ChangeNotifier {
  /// Creates a store that reports pages it cannot read to [onPageError].
  PageContent({required this.onPageError});

  /// Called at most once per page and kind.
  final void Function(int page, Object error) onPageError;

  PdfEngineDocument? _document;
  bool _disposed = false;
  late final _PageMap<PdfPageText> _text = _PageMap<PdfPageText>(
    this,
    const PdfPageText('', <Rect>[]),
    (PdfEngineDocument document, int page) => document.pageText(page),
  );
  late final _PageMap<List<PdfPageLink>> _links = _PageMap<List<PdfPageLink>>(
    this,
    const <PdfPageLink>[],
    (PdfEngineDocument document, int page) => document.pageLinks(page),
  );

  /// Uses [document] from now on.
  void attach(PdfEngineDocument document) => _document = document;

  /// The text of [page] if it is loaded.
  PdfPageText? textOf(int page) => _text.cached(page);

  /// Loads the text of [page]. A page that cannot be read has no text.
  Future<PdfPageText> loadText(int page) => _text.load(page);

  /// Like [loadText] without keeping the result, for passes over every page.
  Future<PdfPageText> scanText(int page) => _text.load(page, keep: false);

  /// The links of [page] if they are loaded.
  List<PdfPageLink>? linksOf(int page) => _links.cached(page);

  /// Loads the links of [page]. A page that cannot be read has none.
  Future<List<PdfPageLink>> loadLinks(int page) => _links.load(page);

  /// Keeps at least the [pages] that are visible.
  void reserve(int pages) {
    _text.reserve(pages);
    _links.reserve(pages);
  }

  void _changed() => notifyListeners();

  @override
  void dispose() {
    _disposed = true;
    _document = null;
    super.dispose();
  }
}

class _PageMap<T> {
  _PageMap(this._owner, this._empty, this._read);

  /// One box per character adds up, so only the pages in use are kept.
  static const int _defaultCapacity = 32;
  int _capacity = _defaultCapacity;

  /// Makes room for at least twice [pages]: evicting what is on screen would
  /// load it again at once, over and over.
  void reserve(int pages) => _capacity = math.max(_defaultCapacity, pages * 2);

  final PageContent _owner;
  final T _empty;
  final Future<T> Function(PdfEngineDocument document, int page) _read;
  final Map<int, T> _loaded = <int, T>{};
  final Map<int, Future<T>> _loading = <int, Future<T>>{};
  final Set<int> _failed = <int>{};

  T? cached(int page) => _failed.contains(page) ? _empty : _loaded[page];

  Future<T> load(int page, {bool keep = true}) async {
    final T? known = cached(page);
    if (known != null) {
      if (keep && _loaded.remove(page) != null) _loaded[page] = known;
      return known;
    }
    if (_owner._document == null) return _empty;
    final Future<T>? loading = _loading[page];
    if (loading != null) return loading;
    final Future<T> future = _load(page, keep: keep);
    if (!keep) return future;
    _loading[page] = future;
    try {
      return await future;
    } finally {
      _loading.remove(page)?.ignore();
    }
  }

  Future<T> _load(int page, {required bool keep}) async {
    try {
      final T value = await _read(_owner._document!, page);
      if (keep && !_owner._disposed) {
        _loaded[page] = value;
        while (_loaded.length > _capacity) {
          _loaded.remove(_loaded.keys.first);
        }
        _owner._changed();
      }
      return value;
    } on Exception catch (error) {
      // Closing the document fails whatever is still loading; nobody waits.
      if (!_owner._disposed && _failed.add(page)) _owner.onPageError(page, error);
      return _empty;
    }
  }
}
