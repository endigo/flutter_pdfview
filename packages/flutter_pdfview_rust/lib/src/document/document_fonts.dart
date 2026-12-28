import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../engine/engine.dart';

/// Loads the registered fonts that a document needs.
///
/// The document can be drawn meanwhile. A font that cannot be loaded or used
/// leaves it as it is.
class DocumentFonts {
  /// Starts loading what [document] needs. Calls [onChanged] whenever it has
  /// to be drawn again.
  DocumentFonts(PdfEngineDocument document, {this.onChanged})
    : _document = document is PdfFontDocument ? document : null {
    _loadMissing();
  }

  final PdfFontDocument? _document;

  /// Called when a font arrived and the document looks different.
  final VoidCallback? onChanged;

  final Set<PdfFont> _tried = <PdfFont>{};
  final Set<PdfFont> _loading = <PdfFont>{};
  Future<void> _lastRefresh = Future<void>.value();
  Completer<void>? _done;
  Future<void>? _ready;
  bool _closed = false;

  static const Duration _patience = Duration(seconds: 10);
  static const Duration _loadLimit = Duration(minutes: 5);

  /// The engine takes no larger ones.
  static const int _maxFontBytes = 64 << 20;

  /// Loads in progress, which documents share.
  static final Map<PdfFont, Future<void>> _additions = <PdfFont, Future<void>>{};

  /// Completes when no more fonts are on their way, or after ten seconds. Null
  /// if none are.
  Future<void>? get ready => _loading.isEmpty ? null : _ready;

  /// Stops using the document.
  void close() {
    _closed = true;
    _finish();
  }

  void _finish() {
    if (_done case final Completer<void> done when !done.isCompleted) done.complete();
  }

  void _loadMissing() {
    final int missing = _closed ? 0 : _document?.missingFonts ?? 0;
    for (final PdfScript script in PdfScript.values) {
      if (missing & script.bit == 0) continue;
      bool isFor(PdfFont font) => font.scripts.contains(script);
      if (_loading.any(isFor)) continue;
      final PdfFont? font = PdfFonts.registered
          .where(isFor)
          .where((PdfFont font) => !_tried.contains(font))
          .firstOrNull;
      if (font == null) continue;
      _tried.add(font);
      _loading.add(font);
      unawaited(_use(font, _document!));
    }
    if (_loading.isEmpty) return _finish();
    _ready ??= (_done = Completer<void>()).future.timeout(_patience, onTimeout: () {});
  }

  Future<void> _use(PdfFont font, PdfFontDocument document) async {
    try {
      await (_additions[font] ??= _add(font, document));
      if (_closed) return;
      await _refresh(document);
      if (!_closed) onChanged?.call();
    } on Object catch (error) {
      if (!_closed) debugPrint('flutter_pdfview: $font is not used: $error');
    } finally {
      _loading.remove(font);
      _loadMissing();
    }
  }

  /// One after the other: the last one to finish decides how the document looks.
  Future<void> _refresh(PdfFontDocument document) async {
    final Future<void> previous = _lastRefresh;
    final Completer<void> done = Completer<void>();
    _lastRefresh = done.future;
    try {
      await previous;
      if (!_closed) await document.refreshFonts();
    } finally {
      done.complete();
    }
  }

  static Future<void> _add(PdfFont font, PdfFontDocument document) async {
    try {
      final Uint8List bytes = await Future<Uint8List>.sync(font.load).timeout(_loadLimit);
      if (bytes.length > _maxFontBytes) throw const FormatException('The font is too large');
      await document.addFont(bytes, font.bits);
    } finally {
      unawaited(_additions.remove(font));
    }
  }
}
