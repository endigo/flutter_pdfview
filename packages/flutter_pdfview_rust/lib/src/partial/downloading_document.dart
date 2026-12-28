import 'dart:async';
import 'dart:collection';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../document/document_fonts.dart';
import '../document/document_opener.dart';
import '../engine/engine.dart';
import 'block_reader.dart';
import 'pdf_page_extractor.dart';

/// Shows the pages of a file that is still downloading.
///
/// Each page is taken out of the file as a document of its own. What cannot be
/// had that way waits for the complete file: hard pages, the outline, and the
/// text of pages that were not shown.
class DownloadingDocument extends ChangeNotifier
    implements PdfGrowingDocument, PdfPartialDocument, PdfRenderCache {
  DownloadingDocument._(this._pages, this._engine, this._createEngine);

  /// Opens [file] once [page], or the last one if there is no such page, is ready.
  ///
  /// Fails if this file has to be complete first.
  static Future<DownloadingDocument> open(
    PdfPartialFile file, {
    required int page,
    required PdfEngine Function() createEngine,
  }) async {
    final PdfPageExtractor pages = await PdfPageExtractor.open(BlockReader(file));
    final DownloadingDocument document = DownloadingDocument._(pages, createEngine(), createEngine);
    final int first = page.clamp(0, pages.pageCount - 1);
    final PdfEngineDocument opened = await document._extract(first);
    // Until the others are there, they are assumed to look like this one.
    document
      .._sizes = List<Size>.filled(pages.pageCount, opened.pageSizes.single)
      .._add(first, opened);
    return document;
  }

  static const int _maxConcurrent = 2;
  static const int _maxOpen = 8;

  /// Null once nothing more is taken out of the file. It holds on to what was read.
  PdfPageExtractor? _pages;
  final PdfEngine _engine;
  final PdfEngine Function() _createEngine;

  late List<Size> _sizes;
  final LinkedHashMap<int, _OpenPage> _open = LinkedHashMap<int, _OpenPage>();
  final Set<int> _loading = <int>{};

  /// Pages that wait for the complete file.
  final Set<int> _failed = <int>{};
  Set<int> _changedPages = <int>{};
  List<int> _wanted = const <int>[];

  /// The page that is likely to be needed after [_wanted].
  int _next = 0;
  Completer<void> _change = Completer<void>();
  bool _closed = false;

  @override
  PdfEngineDocument? whole;

  @override
  String? filePath;

  @override
  String? failure;

  @override
  List<Size> get pageSizes => _sizes;

  @override
  bool isAvailable(int pageIndex) =>
      !_closed &&
      pageIndex >= 0 &&
      pageIndex < _sizes.length &&
      (whole != null || _open.containsKey(pageIndex));

  @override
  void request(int first, int last) {
    if (whole != null || _closed) return;
    _wanted = <int>[for (int page = first; page <= last && page < _sizes.length; page++) page];
    _next = last + 1;
    _loadWanted();
  }

  @override
  Set<int> takeChangedPages() {
    final Set<int> changed = _changedPages;
    _changedPages = <int>{};
    return changed;
  }

  void _loadWanted() {
    if (_pages == null || _closed) return;
    for (final int page in _wanted) {
      if (_loading.length >= _maxConcurrent) return;
      if (_isMissing(page)) unawaited(_load(page));
    }
    if (_loading.isEmpty && _next < _sizes.length && _isMissing(_next)) unawaited(_load(_next));
  }

  bool _isMissing(int page) =>
      !_open.containsKey(page) && !_failed.contains(page) && !_loading.contains(page);

  Future<PdfEngineDocument> _extract(int page) async {
    final PdfEngineDocument document = await _engine.open(await _pages!.extract(page));
    if (document.pageSizes.length == 1) return document;
    closeUnused(document);
    throw const FormatException('The page cannot be shown alone');
  }

  Future<void> _load(int page) async {
    _loading.add(page);
    try {
      final PdfEngineDocument document = await _extract(page);
      if (_closed || whole != null) return closeUnused(document);
      _add(page, document);
      _changed();
    } on Object catch (_) {
      _failed.add(page);
    } finally {
      _loading.remove(page);
      _loadWanted();
    }
  }

  void _add(int page, PdfEngineDocument document) {
    void redraw() {
      _changedPages.add(page);
      _changed();
    }

    _open[page] = _OpenPage(document, DocumentFonts(document, onChanged: redraw));
    if (_sizes[page] != document.pageSizes.single) {
      _sizes = List<Size>.of(_sizes)..[page] = document.pageSizes.single;
      _changedPages.add(page);
    }
    for (final int other in _open.keys.toList()) {
      if (_open.length <= _maxOpen) break;
      if (other != page && !_wanted.contains(other)) _open.remove(other)!.close();
    }
  }

  void _changed() {
    if (_closed) return;
    final Completer<void> change = _change;
    _change = Completer<void>();
    change.complete();
    notifyListeners();
  }

  @override
  void complete(String filePath) {
    if (_closed || this.filePath != null) return;
    this.filePath = filePath;
    _pages = null;
    unawaited(_openWhole(filePath));
  }

  Future<void> _openWhole(String path) async {
    final DocumentOpener opener = DocumentOpener(filePath: path, createEngine: _createEngine);
    try {
      final PdfEngineDocument document = await opener.open(await opener.read());
      if (_closed) return closeUnused(document);
      whole = document;
      final List<Size> sizes = document.pageSizes;
      for (int page = 0; page < _sizes.length; page++) {
        if (page >= sizes.length || sizes[page] != _sizes[page]) _changedPages.add(page);
      }
      _sizes = sizes;
      _closePages();
    } on PdfDocumentException catch (error) {
      failure = error.message;
    }
    _changed();
  }

  void _closePages() {
    for (final _OpenPage page in _open.values) {
      page.close();
    }
    _open.clear();
  }

  /// Runs [action] on a document that has the page at [pageIndex], and on its
  /// index there, as soon as there is one.
  Future<T> _use<T>(
    int pageIndex,
    Future<T> Function(PdfEngineDocument document, int page) action, {
    T Function()? ifMissing,
  }) async {
    while (true) {
      if (_closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
      if (whole case final PdfEngineDocument document) return action(document, pageIndex);
      if (_open[pageIndex] case final _OpenPage page) {
        try {
          return await action(page.document, 0);
        } on PdfEngineException {
          if (identical(_open[pageIndex], page)) rethrow;
          continue;
        }
      }
      if (ifMissing != null) return ifMissing();
      if (failure case final String reason) {
        throw PdfEngineException(PdfEngineError.invalid, reason);
      }
      await _change.future;
    }
  }

  @override
  PdfRenderTask render(PdfRenderRequest request) =>
      whole?.render(request) ?? _Render(this, request);

  @override
  Future<PdfTextPage> pageText(int pageIndex) =>
      _use(pageIndex, (PdfEngineDocument document, int page) => document.pageText(page));

  @override
  Future<List<PdfPageLink>> pageLinks(int pageIndex) =>
      _use(pageIndex, (PdfEngineDocument document, int page) => document.pageLinks(page));

  @override
  Future<List<PdfOutlineEntry>> outline() async {
    while (whole == null && failure == null && !_closed) {
      await _change.future;
    }
    if (_closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
    return whole?.outline() ?? Future<List<PdfOutlineEntry>>.value(const <PdfOutlineEntry>[]);
  }

  @override
  Future<void> trimMemory() async {
    if (_closed) return;
    await Future.wait([
      for (final page in _open.values)
        if (page.document case final PdfRenderCache doc) doc.trimMemory(),
      if (whole case final PdfRenderCache doc) doc.trimMemory(),
    ]);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _pages = null;
    _change.complete();
    _closePages();
    await whole?.close();
  }
}

class _OpenPage {
  _OpenPage(this.document, this._fonts);

  final PdfEngineDocument document;
  final DocumentFonts _fonts;

  void close() {
    _fonts.close();
    closeUnused(document);
  }
}

class _Render implements PdfRenderTask {
  _Render(DownloadingDocument document, this._request) {
    unawaited(
      document
          ._use(_request.pageIndex, _draw, ifMissing: _request.background ? () => null : null)
          .then(
            _finish,
            onError: (Object error, StackTrace stack) {
              if (!_pixels.isCompleted) _pixels.completeError(error, stack);
            },
          ),
    );
  }

  final PdfRenderRequest _request;
  final Completer<Uint8List?> _pixels = Completer<Uint8List?>();
  PdfRenderTask? _task;
  late bool _background = _request.background;

  @override
  Future<Uint8List?> get pixels => _pixels.future;

  Future<Uint8List?> _draw(PdfEngineDocument document, int page) async {
    if (_pixels.isCompleted) return null;
    return (_task = document.render(
      PdfRenderRequest(
        pageIndex: page,
        scale: _request.scale,
        x: _request.x,
        y: _request.y,
        width: _request.width,
        height: _request.height,
        dark: _request.dark,
        background: _background,
        tint: _request.tint,
      ),
    )).pixels;
  }

  void _finish(Uint8List? pixels) {
    if (!_pixels.isCompleted) _pixels.complete(pixels);
  }

  @override
  void promote() {
    _background = false;
    _task?.promote();
  }

  @override
  void cancel() {
    _finish(null);
    _task?.cancel();
  }
}
