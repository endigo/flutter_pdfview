part of '../flutter_pdfview.dart';

/// A document opened without a viewer, to draw its pages into images or read
/// their text.
///
/// ```dart
/// final PdfDocument document = await PdfDocument.open(PdfSource.asset('assets/manual.pdf'));
/// try {
///   final ui.Image? cover = await document.render(0, width: 600).image;
///   // ... show the cover, and later:
///   cover?.dispose();
/// } finally {
///   await document.close();
/// }
/// ```
///
/// For page previews in a widget, see [PdfPageThumbnail].
final class PdfDocument {
  PdfDocument._(this._document, this._download);

  final PdfPlatformDocument _document;

  /// Kept until [close], because an engine may read the file as it needs pages.
  final _DownloadedPdf? _download;

  final Set<PdfPageRender> _renders = <PdfPageRender>{};
  Future<void>? _closing;

  /// Whether the engine on this device can draw pages without a viewer.
  ///
  /// False with `flutter_pdfview_android_pdfium`.
  static Future<bool> isSupported() => FlutterPdfViewPlatform.instance.isDocumentSupported();

  /// Opens the document at [source]. Call [close] when you are done with it.
  ///
  /// Throws a [PdfDocumentException] when it cannot be opened. Its error is
  /// [PdfDocumentError.passwordMissing] or [PdfDocumentError.passwordIncorrect]
  /// when the document needs another [password]. An empty password counts as none.
  /// If you stop needing the document before opening finishes, close it once it opens.
  static Future<PdfDocument> open(PdfSource source, {String? password}) async {
    final FlutterPdfViewPlatform platform = FlutterPdfViewPlatform.instance;
    final _DownloadedPdf? download = source is NetworkPdfSource
        ? await _fetch(source, platform)
        : null;
    try {
      final PdfPlatformDocument document = await platform.openDocument(
        PdfDocumentParams(
          filePath: switch (source) {
            FilePdfSource(:final String path) => path,
            UriPdfSource(:final Uri uri) => uri.toString(),
            NetworkPdfSource() => download!.path,
            AssetPdfSource() || BytesPdfSource() => null,
          },
          assetPath: source is AssetPdfSource ? source.name : null,
          pdfData: source is BytesPdfSource ? source.data : null,
          password: password,
        ),
      );
      return PdfDocument._(document, download);
    } catch (_) {
      unawaited(download?.release());
      rethrow;
    }
  }

  static Future<_DownloadedPdf> _fetch(
    NetworkPdfSource source,
    FlutterPdfViewPlatform platform,
  ) async {
    final PdfDownloadCache? cache = source.cache;
    final int? generation = cache?._store.generation;
    final Map<String, String>? headers = source.headers;
    final Map<String, String>? snapshot = headers == null ? null : Map<String, String>.of(headers);
    if (!await platform.isDocumentSupported()) {
      throw const PdfDocumentException(PdfDocumentError.unsupported);
    }
    try {
      return await _loadPdf(
        NetworkPdfSource(
          source.url,
          headers: snapshot,
          cacheKey: source.cacheKey,
          cache: generation == cache?._store.generation ? cache : null,
        ),
        onStart: (_) {},
        isCurrent: () => true,
        onProgress: null,
      );
    } catch (error) {
      throw PdfDocumentException(PdfDocumentError.notFound, 'The download failed: $error');
    }
  }

  /// The number of pages.
  int get pageCount => _document.pageSizes.length;

  /// The size of the page at the zero-based [index] in points (1/72 inch), as
  /// a viewer shows it: cropped and rotated. Throws [RangeError] for an invalid index.
  Size pageSize(int index) => _document.pageSizes[index];

  /// The longest side of an image that [render] can draw, in pixels.
  static const int maxImageSide = PdfPageRenderParams.maxSide;

  /// The most pixels an image that [render] draws can have. Each takes 4 bytes.
  static const int maxImagePixels = PdfPageRenderParams.maxPixels;

  /// Starts drawing the page at the zero-based [pageIndex], or the part of it
  /// inside [crop].
  ///
  /// [crop] is in points from the top left corner of the page. It may reach
  /// beyond the page, where the image has the color of the paper.
  ///
  /// [width] and [height] are the size of the image in pixels. What is drawn
  /// always keeps its shape:
  ///
  /// - With one of them, the other follows from the shape.
  /// - With both, the image is the largest that fits inside them, so one side
  ///   can be smaller than asked.
  /// - With neither, one point is one pixel.
  ///
  /// A single requested dimension is rounded before scaling. A box is fitted
  /// before rounding both dimensions. Each dimension is at least one pixel.
  ///
  /// [PdfColorMode.system] follows the brightness of the device, not your app's
  /// theme.
  ///
  /// The image fails with [PdfDocumentError.invalidArgument] when the document
  /// is closed, the page does not exist, [crop] is empty or outside the page, or
  /// the image would exceed [maxImageSide] or [maxImagePixels]. Even with a
  /// crop, the scaled page must fit within 16,777,216 pixels per side.
  PdfPageRender render(
    int pageIndex, {
    double? width,
    double? height,
    Rect? crop,
    PdfColorMode colorMode = PdfColorMode.light,
  }) {
    final PdfPageRender render;
    try {
      _checkPage(pageIndex);
      final PdfPageRenderParams params = _renderParams(
        pageIndex,
        pageSize(pageIndex),
        width: width,
        height: height,
        crop: crop,
        colorMode: _resolveBrightness(
          colorMode,
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
        ),
      );
      render = PdfPageRender._(params, _document.render(params));
    } on PdfDocumentException catch (error, stack) {
      return PdfPageRender._failed(error, stack);
    }
    _renders.add(render);
    render.image.whenComplete(() => _renders.remove(render)).ignore();
    return render;
  }

  void _checkPage(int pageIndex) {
    if (_closing != null) throw _invalid('The document is closed.');
    if (pageIndex < 0 || pageIndex >= pageCount) {
      throw _invalid('There is no page $pageIndex in a document of $pageCount pages.');
    }
  }

  /// Whether the engine on this device can read the text of pages.
  ///
  /// It says nothing about this document: a scan has pages without text.
  bool get isTextSupported => _document is PdfTextPlatformDocument;

  /// Reads the text of the page at the zero-based [pageIndex], with the place of
  /// every character. The text is empty on a page without any.
  ///
  /// ```dart
  /// final PdfTextPage page = await document.pageText(0);
  /// for (final RegExpMatch match in RegExp(r'\d+').allMatches(page.text)) {
  ///   final List<Rect> rects = page.rectsOf(match.start, match.end);
  ///   // ... highlight the number with PdfHighlight(rects: rects, ...)
  /// }
  /// ```
  ///
  /// Throws an [UnsupportedError] where [isTextSupported] is false, and a
  /// [PdfDocumentException] with [PdfDocumentError.invalidArgument] when the
  /// document is closed or the page does not exist.
  Future<PdfTextPage> pageText(int pageIndex) async {
    final PdfPlatformDocument document = _document;
    if (document is! PdfTextPlatformDocument) {
      throw UnsupportedError('This PDF engine cannot read the text of a page.');
    }
    _checkPage(pageIndex);
    return (document as PdfTextPlatformDocument).pageText(pageIndex);
  }

  /// Cancels every render and releases the document. Idempotent.
  ///
  /// Images that were already drawn stay valid.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    for (final PdfPageRender render in _renders.toList()) {
      render.cancel();
    }
    try {
      await _document.close();
    } finally {
      unawaited(_download?.release());
    }
  }
}

/// A page being drawn by [PdfDocument.render].
final class PdfPageRender {
  PdfPageRender._(PdfPageRenderParams params, PdfPlatformRender render) : _render = render {
    unawaited(_draw(params, render));
  }

  PdfPageRender._failed(PdfDocumentException error, StackTrace stack) : _render = null {
    // The error is for whoever awaits the image, however late.
    _image.future.ignore();
    _image.completeError(error, stack);
  }

  final PdfPlatformRender? _render;
  final Completer<ui.Image?> _image = Completer<ui.Image?>();

  /// The image, or null when the render was cancelled or the document closed.
  ///
  /// It is yours: call [ui.Image.dispose] when you no longer show it. Fails with
  /// a [PdfDocumentException] when the page cannot be drawn.
  Future<ui.Image?> get image => _image.future;

  /// Stops drawing. Safe to call at any time.
  ///
  /// Without effect once the image is drawn, so dispose what [image] gives you
  /// even after cancelling.
  void cancel() {
    if (_image.isCompleted) return;
    _image.complete(null);
    _render?.cancel();
  }

  Future<void> _draw(PdfPageRenderParams params, PdfPlatformRender render) async {
    try {
      final Uint8List? pixels = await render.pixels;
      if (_image.isCompleted) return;
      if (pixels == null) {
        _image.complete(null);
        return;
      }
      final ui.Image image = await _decodePixels(pixels, params.width, params.height);
      _image.isCompleted ? image.dispose() : _image.complete(image);
    } on PdfDocumentException catch (error, stack) {
      if (!_image.isCompleted) _image.completeError(error, stack);
    } catch (error, stack) {
      if (_image.isCompleted) return;
      _image.completeError(PdfDocumentException(PdfDocumentError.internal, '$error'), stack);
    }
  }
}

PdfDocumentException _invalid(String message) =>
    PdfDocumentException(PdfDocumentError.invalidArgument, message);

/// Beyond this many pixels, single precision coordinates skip pixels.
const double _maxPageExtent = 16777216;

/// Turns the arguments of [PdfDocument.render] into a region in pixels.
PdfPageRenderParams _renderParams(
  int pageIndex,
  Size page, {
  required double? width,
  required double? height,
  required Rect? crop,
  required PdfColorMode colorMode,
}) {
  final Rect wholePage = Offset.zero & page;
  final Rect region = crop ?? wholePage;
  if (!region.isFinite || !region.size.isFinite || region.isEmpty || !region.overlaps(wholePage)) {
    throw _invalid('The crop $region is empty or outside the page, which is $wholePage.');
  }
  for (final double? side in <double?>[width, height]) {
    if (side != null && (!side.isFinite || side <= 0)) {
      throw _invalid('An image cannot be $side pixels wide or high.');
    }
  }
  final double scale = switch ((width, height)) {
    (null, null) => 1,
    (final double columns, null) => math.max(1, columns.roundToDouble()) / region.width,
    (null, final double rows) => math.max(1, rows.roundToDouble()) / region.height,
    (final double columns, final double rows) => math.min(
      columns / region.width,
      rows / region.height,
    ),
  };
  final double pixelWidth = math.max(1, (region.width * scale).roundToDouble());
  final double pixelHeight = math.max(1, (region.height * scale).roundToDouble());
  if (math.max(pixelWidth, pixelHeight) > PdfDocument.maxImageSide ||
      pixelWidth * pixelHeight > PdfDocument.maxImagePixels) {
    throw _invalid(
      'An image of $pixelWidth x $pixelHeight pixels is too large: at most '
      '${PdfDocument.maxImageSide} on a side and ${PdfDocument.maxImagePixels} in total. '
      'Pass a smaller width or height, or draw parts of the page with crop.',
    );
  }
  if (page.longestSide * scale > _maxPageExtent) {
    throw _invalid('The crop $region is too small for an image of $pixelWidth x $pixelHeight.');
  }
  return PdfPageRenderParams(
    pageIndex: pageIndex,
    scale: scale,
    x: (region.left * scale).round(),
    y: (region.top * scale).round(),
    width: pixelWidth.toInt(),
    height: pixelHeight.toInt(),
    colorMode: colorMode,
  );
}

Future<ui.Image> _decodePixels(Uint8List pixels, int width, int height) async {
  if (pixels.length != width * height * 4) {
    throw StateError('${pixels.length} bytes for $width x $height pixels');
  }
  if (kIsWeb) {
    // The browser's ImageDescriptor converts to a bitmap file first.
    final Completer<ui.Image> image = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, image.complete);
    return image.future;
  }
  // Unlike decodeImageFromPixels, this reports a failure, such as when iOS takes
  // the GPU away from an app in the background.
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
