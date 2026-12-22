part of '../flutter_pdfview.dart';

/// A page of a [PdfDocument], drawn as large as it is laid out.
///
/// The widget has the shape of the page, and is centered where its parent
/// forces another one. Many thumbnails can share a document, for example in a
/// [GridView.builder]; close it after they are gone.
///
/// ```dart
/// GridView.builder(
///   gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160),
///   itemCount: document.pageCount,
///   itemBuilder: (context, index) => PdfPageThumbnail(document: document, pageIndex: index),
/// )
/// ```
class PdfPageThumbnail extends StatefulWidget {
  /// Creates a thumbnail of the page at the zero-based [pageIndex].
  const PdfPageThumbnail({
    super.key,
    required this.document,
    required this.pageIndex,
    this.colorMode = PdfColorMode.system,
    this.placeholder,
    this.errorBuilder,
  });

  /// The open document. The widget does not close it.
  final PdfDocument document;

  /// Zero-based page index.
  final int pageIndex;

  /// The colors of the page. [PdfColorMode.system] follows the app's theme, as
  /// in [PDFView.colorMode].
  final PdfColorMode colorMode;

  /// Shown until the page is drawn. Defaults to an empty page.
  final Widget? placeholder;

  /// Shown when the page could not be drawn, including after a resize.
  /// Retry starts a new render for a valid page. An invalid index or closed
  /// document requires a new [pageIndex] or [document].
  final Widget Function(BuildContext context, Object error, VoidCallback retry)? errorBuilder;

  @override
  State<PdfPageThumbnail> createState() => _PdfPageThumbnailState();
}

class _PdfPageThumbnailState extends State<PdfPageThumbnail> {
  /// An image is replaced when it would be enlarged or shrunk beyond these.
  static const double _maxEnlargement = 1.1;
  static const double _minReduction = 0.5;

  int _layout = 0;
  PdfPageRender? _render;
  ui.Image? _image;
  Object? _error;

  /// What the last render was asked for.
  Size? _drawnSize;
  PdfColorMode? _drawnMode;

  @override
  void didUpdateWidget(PdfPageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.document != oldWidget.document || widget.pageIndex != oldWidget.pageIndex) _clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    _layout++;
    _render?.cancel();
    _render = null;
    _image?.dispose();
    _image = null;
    _error = null;
    _drawnSize = null;
  }

  /// Draws the page for [size] pixels, unless what there is will do.
  void _update(Size size, PdfColorMode mode) {
    if (size.isEmpty || mode != _drawnMode) _clear();
    if (size.isEmpty) return;
    if (_drawnSize case final Size drawn) {
      final double enlargement = size.longestSide / drawn.longestSide;
      if (enlargement >= _minReduction && enlargement <= _maxEnlargement) return;
    }
    _drawnSize = size;
    _drawnMode = mode;
    _render?.cancel();
    final PdfPageRender render = _render = widget.document.render(
      widget.pageIndex,
      width: size.width,
      height: size.height,
      colorMode: mode,
    );
    unawaited(_show(render));
  }

  Future<void> _show(PdfPageRender render) async {
    ui.Image? image;
    Object? error;
    try {
      image = await render.image;
    } on PdfDocumentException catch (exception) {
      error = exception;
    }
    if (render != _render) {
      image?.dispose();
      return;
    }
    _render = null;
    if (image == null && error == null) {
      if (widget.document._closing == null) return;
      error = _invalid('The document is closed.');
    }
    setState(() {
      _error = error;
      if (image == null) return;
      _image?.dispose();
      _image = image;
    });
  }

  void _retry(Object error) {
    if (mounted && identical(error, _error)) setState(_clear);
  }

  @override
  Widget build(BuildContext context) {
    final PdfColorMode mode = _resolveColorMode(context, widget.colorMode);
    final Widget placeholder = widget.placeholder ?? ColoredBox(color: _paperColor(mode));
    if (widget.pageIndex < 0 || widget.pageIndex >= widget.document.pageCount) {
      final PdfDocumentException error = _invalid('There is no page ${widget.pageIndex}.');
      return widget.errorBuilder?.call(context, error, () {}) ?? placeholder;
    }
    final double devicePixelRatio =
        MediaQuery.maybeDevicePixelRatioOf(context) ?? View.of(context).devicePixelRatio;
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: AspectRatio(
        aspectRatio: widget.document.pageSize(widget.pageIndex).aspectRatio,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final Size size = constraints.biggest * devicePixelRatio;
            final int layout = ++_layout;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && layout == _layout) _update(size, mode);
            });
            if (mode != _drawnMode || size.isEmpty) return placeholder;
            final Object? error = _error;
            if (error != null && widget.errorBuilder != null) {
              return widget.errorBuilder!(context, error, () => _retry(error));
            }
            if (_image case final ui.Image image) {
              return RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
            }
            return placeholder;
          },
        ),
      ),
    );
  }
}

Color _paperColor(PdfColorMode mode) => switch (mode) {
  PdfColorMode.dark => const Color(0xFF000000),
  PdfColorMode.sepia => kPdfSepiaPaper,
  PdfColorMode.light || PdfColorMode.system => const Color(0xFFFFFFFF),
};
