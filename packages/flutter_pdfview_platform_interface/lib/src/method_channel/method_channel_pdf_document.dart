import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../pdf_document_platform.dart';
import '../pdf_page_text.dart';

/// Opens documents without a viewer, on Android and iOS.
///
/// - `isSupported` returns whether the device can draw pages.
/// - `open` takes [PdfDocumentParams.toMap] and returns `{id: int, pageSizes:
///   Float64List}`, with the width and height of every page in turn. A native side
///   that has `pageText` adds `hasText: true`.
/// - `render` takes [PdfPageRenderParams.toMap] with `id` and `renderId`, and
///   returns the pixels, or null when cancelled.
/// - `cancel` takes `id` and `renderId`.
/// - `pageText` takes `id` and `pageIndex`, and returns `{text: String, boxes:
///   Float32List}`, with left, top, right and bottom of the box of every UTF-16
///   code unit in turn. See [PdfPageText].
/// - `close` takes `id`.
///
/// Errors have the name of a [PdfDocumentError] as their code.
const MethodChannel kPdfDocumentsChannel = MethodChannel('plugins.endigo.io/pdf_documents');

/// A document held by the native side of the plugin.
class MethodChannelPdfDocument extends PdfPlatformDocument {
  MethodChannelPdfDocument._(this._id, this.pageSizes);

  static const PdfDocumentException _closed = PdfDocumentException(
    PdfDocumentError.invalidArgument,
    'The document is closed.',
  );

  final int _id;
  int _nextRenderId = 0;
  Future<void>? _closing;
  final Set<_Render> _renders = <_Render>{};

  @override
  final List<Size> pageSizes;

  /// Whether the native side can draw pages. False for an engine that predates
  /// this channel.
  static Future<bool> isSupported() async {
    try {
      return await _guard<bool?>(() => kPdfDocumentsChannel.invokeMethod<bool>('isSupported')) ??
          false;
    } on PdfDocumentException catch (error) {
      if (error.error == PdfDocumentError.unsupported) return false;
      rethrow;
    }
  }

  /// Opens the document named by [params].
  static Future<PdfPlatformDocument> open(PdfDocumentParams params) => _guard(() async {
    final Map<String, Object?> reply = (await kPdfDocumentsChannel.invokeMapMethod<String, Object?>(
      'open',
      params.toMap(),
    ))!;
    final int id = reply['id']! as int;
    final Object? sizes = reply['pageSizes'];
    if (sizes is! Float64List ||
        sizes.isEmpty ||
        sizes.length.isOdd ||
        sizes.any((side) => !side.isFinite || side <= 0)) {
      await kPdfDocumentsChannel.invokeMethod<void>('close', <String, Object?>{'id': id});
      throw const PdfDocumentException(PdfDocumentError.invalid, 'Invalid PDF page sizes.');
    }
    final List<Size> pageSizes = List<Size>.unmodifiable(<Size>[
      for (int i = 0; i + 1 < sizes.length; i += 2) Size(sizes[i], sizes[i + 1]),
    ]);
    return reply['hasText'] == true
        ? _MethodChannelPdfTextDocument(id, pageSizes)
        : MethodChannelPdfDocument._(id, pageSizes);
  });

  @override
  PdfPlatformRender render(PdfPageRenderParams params) {
    final _Render render = _Render(this, _nextRenderId++);
    if (_closing != null) {
      render._fail(_closed);
      return render;
    }
    _renders.add(render);
    unawaited(render._start(params));
    return render;
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() {
    for (final _Render render in _renders.toList()) {
      render.cancel();
    }
    return _guard(
      () => kPdfDocumentsChannel.invokeMethod<void>('close', <String, Object?>{'id': _id}),
    );
  }

  static Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw PdfDocumentException(
        PdfDocumentError.values.asNameMap()[error.code] ?? PdfDocumentError.internal,
        error.message,
      );
    } on MissingPluginException {
      throw const PdfDocumentException(PdfDocumentError.unsupported);
    } on PdfDocumentException {
      rethrow;
    } catch (error) {
      throw PdfDocumentException(PdfDocumentError.internal, '$error');
    }
  }
}

class _MethodChannelPdfTextDocument extends MethodChannelPdfDocument
    implements PdfTextPlatformDocument {
  _MethodChannelPdfTextDocument(super.id, super.pageSizes) : super._();

  @override
  Future<PdfPageText> pageText(int pageIndex) async {
    if (_closing != null) throw MethodChannelPdfDocument._closed;
    try {
      return await MethodChannelPdfDocument._guard(() async {
        final Map<String, Object?> reply = (await kPdfDocumentsChannel
            .invokeMapMethod<String, Object?>('pageText', <String, Object?>{
              'id': _id,
              'pageIndex': pageIndex,
            }))!;
        return PdfPageText.packed(
          text: reply['text']! as String,
          edges: reply['boxes']! as Float32List,
        );
      });
    } on PdfDocumentException catch (error) {
      if (error.error != PdfDocumentError.unsupported) rethrow;
      throw UnsupportedError(error.message ?? 'This PDF engine cannot read the text of a page.');
    }
  }
}

class _Render extends PdfPlatformRender {
  _Render(this._document, this._renderId);

  final MethodChannelPdfDocument _document;
  final int _renderId;
  final Completer<Uint8List?> _pixels = Completer<Uint8List?>();

  Map<String, Object?> get _ids => <String, Object?>{'id': _document._id, 'renderId': _renderId};

  @override
  Future<Uint8List?> get pixels => _pixels.future;

  Future<void> _start(PdfPageRenderParams params) async {
    try {
      final Uint8List? pixels = await MethodChannelPdfDocument._guard(
        () => kPdfDocumentsChannel.invokeMethod<Uint8List>('render', <String, Object?>{
          ..._ids,
          ...params.toMap(),
        }),
      );
      if (!_pixels.isCompleted) _pixels.complete(pixels);
    } on PdfDocumentException catch (error) {
      if (!_pixels.isCompleted) _fail(error);
    } finally {
      _document._renders.remove(this);
    }
  }

  void _fail(PdfDocumentException error) => _pixels.completeError(error);

  @override
  void cancel() {
    if (_pixels.isCompleted) return;
    _pixels.complete(null);
    kPdfDocumentsChannel.invokeMethod<void>('cancel', _ids).ignore();
  }
}
