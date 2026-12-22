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

  /// Replaces [placeholder] when the page could not be drawn. Retry draws it
  /// again.
  final Widget Function(BuildContext context, Object error, VoidCallback retry)? errorBuilder;

  @override
  State<PdfPageThumbnail> createState() => _PdfPageThumbnailState();
}

class _PdfPageThumbnailState extends State<PdfPageThumbnail> {
  /// An image is replaced when it would be enlarged or shrunk beyond these.
  static const double _maxEnlargement = 1.1;
  static const double _minReduction = 0.5;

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
    _render?.cancel();
    _render = null;
    _image?.dispose();
    _image = null;
    _error = null;
    _drawnSize = null;
  }

  /// Draws the page for [size] pixels, unless what there is will do.
  void _update(Size size, PdfColorMode mode) {
    if (mode != _drawnMode) _clear();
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
    if (image == null && error == null) return;
    setState(() {
      _error = error;
      if (image == null) return;
      _image?.dispose();
      _image = image;
    });
  }

  void _retry() {
    if (mounted) setState(_clear);
  }

  @override
  Widget build(BuildContext context) {
    final PdfColorMode mode = _resolveColorMode(context, widget.colorMode);
    final double devicePixelRatio =
        MediaQuery.maybeDevicePixelRatioOf(context) ?? View.of(context).devicePixelRatio;
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: AspectRatio(
        aspectRatio: widget.document.pageSize(widget.pageIndex).aspectRatio,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            _update(constraints.biggest * devicePixelRatio, mode);
            if (_image case final ui.Image image) {
              return RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
            }
            final Object? error = _error;
            if (error != null && widget.errorBuilder != null) {
              return widget.errorBuilder!(context, error, _retry);
            }
            return widget.placeholder ?? ColoredBox(color: _paperColor(mode));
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
