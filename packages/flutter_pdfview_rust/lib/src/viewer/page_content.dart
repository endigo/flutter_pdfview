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
  late final _PageMap<PdfTextPage> _text = _PageMap<PdfTextPage>(
    this,
    const PdfTextPage(text: '', boxes: <Rect>[]),
    (PdfEngineDocument document, int page) => document.pageText(page),
    (PdfTextPage text) => text.boxes.length * 48,
  );
  late final _PageMap<List<PdfPageLink>> _links = _PageMap<List<PdfPageLink>>(
    this,
    const <PdfPageLink>[],
    (PdfEngineDocument document, int page) => document.pageLinks(page),
    (List<PdfPageLink> links) =>
        links.fold<int>(0, (int size, PdfPageLink link) => size + 96 + 2 * (link.uri?.length ?? 0)),
  );

  /// Uses [document] from now on.
  void attach(PdfEngineDocument document) => _document = document;

  /// Forgets the document and everything read from it.
  void detach() {
    _document = null;
    _text.clear();
    _links.clear();
  }

  /// The text of [page] if it is loaded.
  PdfTextPage? textOf(int page) => _text.cached(page);

  /// Loads the text of [page]. A page that cannot be read has no text.
  Future<PdfTextPage> loadText(int page) => _text.load(page);

  /// Like [loadText] without keeping the result, for passes over every page.
  Future<PdfTextPage> scanText(int page) => _text.load(page, keep: false);

  /// The links of [page] if they are loaded.
  List<PdfPageLink>? linksOf(int page) => _links.cached(page);

  /// Loads the links of [page]. A page that cannot be read has none.
  Future<List<PdfPageLink>> loadLinks(int page) => _links.load(page);

  /// Keeps visible pages while making room for newly loaded content.
  void reserve(int first, int last) {
    _text.reserve(first, last);
    _links.reserve(first, last);
  }

  void _changed() => notifyListeners();

  @override
  void dispose() {
    detach();
    super.dispose();
  }
}

class _PageMap<T extends Object> {
  _PageMap(this._owner, this._empty, this._read, this._estimateBytes);

  final int Function(T value) _estimateBytes;
  int _bytes = 0;
  int _first = 0;
  int _last = -1;

  void reserve(int first, int last) {
    _first = first;
    _last = last;
    _trim();
  }

  void _trim() {
    while (_loaded.length > 32 || _bytes > 16 << 20) {
      final int page = _loaded.keys.firstWhere(
        (int page) => page < _first || page > _last,
        orElse: () => -1,
      );
      if (page == -1) break;
      _bytes -= _estimateBytes(_loaded.remove(page)!);
    }
  }

  void clear() {
    _generation++;
    _loaded.clear();
    _loading.clear();
    _failed.clear();
    _bytes = 0;
  }

  final PageContent _owner;
  final T _empty;
  final Future<T> Function(PdfEngineDocument document, int page) _read;
  final Map<int, T> _loaded = <int, T>{};
  final Map<int, Future<T>> _loading = <int, Future<T>>{};
  final Set<int> _failed = <int>{};

  /// What was asked for before [clear] is of no use afterwards.
  int _generation = 0;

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
      if (identical(_loading[page], future)) _loading.remove(page)?.ignore();
    }
  }

  Future<T> _load(int page, {required bool keep}) async {
    final PdfEngineDocument document = _owner._document!;
    final int generation = _generation;
    try {
      final T value = await _read(document, page);
      if (keep && generation == _generation) {
        _loaded[page] = value;
        _bytes += _estimateBytes(value);
        _trim();
        _owner._changed();
      }
      return value;
    } on Exception catch (error) {
      // Closing the document fails whatever is still loading; nobody waits.
      if (generation == _generation && _failed.add(page)) {
        _owner.onPageError(page, error);
      }
      return _empty;
    }
  }
}
