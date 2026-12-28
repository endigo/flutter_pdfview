part of '../flutter_pdfview.dart';

/// A widget that renders a PDF document using the platform's native viewer.
///
/// Give it exactly one document: a [source] (an asset, a file, a URI, bytes or
/// a URL — see [PdfSource]), or the older [filePath] / [pdfData] parameters,
/// which keep working.
///
/// ```dart
/// PDFView(source: PdfSource.asset('assets/manual.pdf'))
/// ```
///
/// Changing the document recreates the underlying platform view so that the
/// new document is loaded. Changing any other setting is forwarded to the
/// native view over the method channel without recreating it.
class PDFView extends StatefulWidget {
  /// Creates a widget that displays a PDF document.
  ///
  /// Exactly one of [source], [filePath] and [pdfData] must be non-null.
  const PDFView({
    super.key,
    this.source,
    this.filePath,
    this.pdfData,
    this.placeholder,
    this.onDownloadProgress,
    this.loadingBuilder,
    this.errorBuilder,
    this.onViewCreated,
    this.onRender,
    this.onPageChanged,
    this.onError,
    this.onPageError,
    this.onPasswordRequired,
    this.onLinkHandler,
    this.onLoadComplete,
    this.onDraw,
    this.onTap,
    this.onPageTap,
    this.onAnnotationTap,
    this.onTextSelectionChanged,
    this.onSearchResultChanged,
    this.gestureRecognizers,
    this.enableSwipe = true,
    this.swipeHorizontal = false,
    this.pageMode = PdfPageMode.single,
    this.rtl = false,
    this.enableDoubleTap = true,
    this.animatePageChanges = true,
    this.showScrollIndicators = false,
    this.password,
    this.colorMode = PdfColorMode.system,
    this.autoSpacing = true,
    this.spacing,
    this.pageFling = true,
    this.pageSnap = true,
    this.enableAntialiasing = true,
    this.useBestQuality = true,
    this.enableRenderDuringScale = true,
    this.thumbnailRatio = 0.8,
    this.defaultPage = 0,
    this.fitPolicy = FitPolicy.WIDTH,
    this.pageAlignment = PageAlignment.center,
    this.preventLinkNavigation = false,
    this.backgroundColor,
    this.maxZoom = 4.0,
    this.minZoom = 1.0,
    this.enableTextSelection = true,
    this.enableCopy = true,
    this.annotations = const <PdfAnnotation>[],
    this.pageWidgetsBuilder,
    this.selectionActions = const <PdfSelectionAction>[],
  }) : assert(
         (source != null ? 1 : 0) + (filePath != null ? 1 : 0) + (pdfData != null ? 1 : 0) == 1,
         'Give PDFView exactly one of source, filePath and pdfData.',
       ),
       assert(maxZoom > 0, 'maxZoom must be greater than 0'),
       assert(minZoom > 0, 'minZoom must be greater than 0'),
       assert(maxZoom >= minZoom, 'maxZoom must be >= minZoom'),
       assert(spacing == null || spacing >= 0, 'spacing must be >= 0'),
       assert(
         thumbnailRatio == null || (thumbnailRatio > 0 && thumbnailRatio <= 1),
         'thumbnailRatio must be within (0, 1]',
       );

  /// If not null invoked once the PDFView is created.
  final PDFViewCreatedCallback? onViewCreated;

  /// Returns the PDF page count as a parameter.
  final RenderCallback? onRender;

  /// Returns the current page and the page count as parameters.
  final PageChangedCallback? onPageChanged;

  /// Invoked for download errors and errors reported by the viewer.
  final ErrorCallback? onError;

  /// Invoked when a page cannot be rendered or something else goes wrong.
  final PageErrorCallback? onPageError;

  /// Invoked when the document is encrypted and [password] did not open it.
  ///
  /// Prompt the user and pass what they type to [PDFViewController.unlock], or
  /// rebuild with the new [password]. [onError] also fires.
  final PasswordRequiredCallback? onPasswordRequired;

  /// Used with `preventLinkNavigation: true`. Helpful to customize link
  /// navigation.
  final LinkHandlerCallback? onLinkHandler;

  /// Invoked once the document has finished loading, with its page count.
  final LoadCompleteCallback? onLoadComplete;

  /// Invoked while the document is drawn, with the current offsets and scale.
  final DrawCallback? onDraw;

  /// Invoked when the user single-taps the PDF (native-side detection).
  ///
  /// This is the recommended way to react to taps. Using a [TapGestureRecognizer]
  /// in [gestureRecognizers] is unreliable on platform views — the Flutter gesture
  /// arena often loses the tap to the embedded native PDF control
  /// ([#133](https://github.com/endigo/flutter_pdfview/issues/133)).
  ///
  /// Double-tap zoom and link handling still work; the native side reports the
  /// single tap without consuming the event for those features.
  final TapCallback? onTap;

  /// Invoked together with [onTap] when the tap is on a page, with the page and
  /// the place on it.
  ///
  /// The place is in PDF points from the top left corner of the page as it is
  /// shown, whatever the zoom: on an unrotated A4 page the bottom right corner is
  /// `Offset(595, 842)`. A tap beside or between the pages only reports [onTap].
  final PageTapCallback? onPageTap;

  /// Invoked instead of [onPageTap] when the tap is on one of the [annotations].
  /// [onTap] is called as well.
  ///
  /// On Android and iOS, a tap within 8 points of a mark counts too.
  ///
  /// Where several overlap, it is the uppermost one.
  final AnnotationTapCallback? onAnnotationTap;

  /// Invoked when the user changes the text selection, with the selected string
  /// or `null` when the selection is cleared.
  ///
  /// Only delivered while [enableTextSelection] is `true`, and only on platforms
  /// with a text layer — see [PDFViewController.isTextLayerSupported].
  final TextSelectionChangedCallback? onTextSelectionChanged;

  /// Invoked when the active search match changes, after
  /// [PDFViewController.searchText], [PDFViewController.nextMatch],
  /// [PDFViewController.previousMatch] or [PDFViewController.setCurrentMatch].
  ///
  /// The index is `-1` and the total `0` when the search is cleared.
  final SearchResultChangedCallback? onSearchResultChanged;

  /// Which gestures should be consumed by the pdf view.
  ///
  /// It is possible for other gesture recognizers to be competing with the pdf view on pointer
  /// events, e.g if the pdf view is inside a [ListView] the [ListView] will want to handle
  /// vertical drags. The pdf view will claim gestures that are recognized by any of the
  /// recognizers on this list.
  ///
  /// When this set is empty or null, the pdf view will only handle pointer events for gestures that
  /// were not claimed by any other gesture recognizer.
  ///
  /// **Tap detection:** prefer [onTap] instead of adding a [TapGestureRecognizer]
  /// here. Platform-view gesture arenas frequently drop Flutter-side `onTap`
  /// callbacks ([#133](https://github.com/endigo/flutter_pdfview/issues/133)). Use
  /// this set for parent-scroll conflicts (e.g. [EagerGestureRecognizer]).
  final Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers;

  /// Where to load the document from: an asset, a file, a URI, bytes or a
  /// URL. See [PdfSource].
  final PdfSource? source;

  /// The path of the document to load from disk.
  ///
  /// Equivalent to `source: PdfSource.file(filePath)`.
  final String? filePath;

  /// The binary data of a PDF document.
  ///
  /// Equivalent to `source: PdfSource.bytes(pdfData)`.
  final Uint8List? pdfData;

  /// Shown while the document source is being prepared, which today means
  /// while a [PdfSource.network] document downloads. Defaults to an empty box.
  ///
  /// Once the native view exists, loading and rendering are reported through
  /// [onLoadComplete] and [onRender] instead.
  final Widget? placeholder;

  /// Bytes downloaded from the network and the total, if known.
  /// Cache hits do not download bytes and therefore do not call this.
  final void Function(int received, int? total)? onDownloadProgress;

  /// Replaces [placeholder] during a network download, until a
  /// [NetworkPdfSource.progressive] one shows pages. Progress is a fraction
  /// from 0 to 1, or null before the total is known.
  final Widget Function(BuildContext context, double? progress)? loadingBuilder;

  /// Replaces [placeholder] after a failed network download. [onError] still
  /// fires. Retry starts another request for the same source. Viewer errors
  /// (including password prompts) do not tear down the native view.
  final Widget Function(BuildContext context, Object error, VoidCallback retry)? errorBuilder;

  /// Indicates whether or not the user can swipe to change pages in the PDF document. If set to
  /// true, swiping is enabled.
  final bool enableSwipe;

  /// Indicates whether or not the user can swipe horizontally to change pages in the PDF document.
  /// If set to true, horizontal swiping is enabled.
  ///
  /// On Android this needs `flutter_pdfview_android_rust` or
  /// `flutter_pdfview_android_pdfium`; the default
  /// `androidx.pdf` engine scrolls vertically only and ignores it, as it does
  /// [pageFling] and [pageSnap]. Every other platform supports it.
  final bool swipeHorizontal;

  /// Whether one page or two pages side by side are shown.
  ///
  /// Defaults to [PdfPageMode.single]. [PdfPageMode.auto] shows two while the
  /// view is at least 600 logical pixels wide, and follows resizing, rotation
  /// and folding. Pages are paired from the start of the document, an odd last
  /// page stands alone, and [fitPolicy] fits the pair.
  ///
  /// After scrolling or swiping, the current page is the first page of the pair.
  /// [PDFViewController.setPage], [defaultPage] and search make the page they go
  /// to current, until the reader moves to another pair.
  ///
  /// Not supported by `flutter_pdfview_android_pdfium`, which always shows one
  /// page. Before iOS 27, pairs do not slide with [swipeHorizontal]; they change
  /// as with [animatePageChanges] `false`.
  final PdfPageMode pageMode;

  /// Whether pages run from right to left, as in Arabic, Hebrew or Japanese
  /// books.
  ///
  /// Defaults to `false`, and does not follow the ambient [Directionality].
  /// With [swipeHorizontal], the first page is at the right and the next one
  /// comes in from the left. When two pages are shown, the earlier one is on the
  /// right, also when scrolling vertically. Page indexes do not change.
  ///
  /// No effect on Android's default engine, nor with
  /// `flutter_pdfview_android_pdfium`.
  final bool rtl;

  /// Whether a double tap zooms in, and back out.
  ///
  /// Defaults to `true`. When `false`, a double tap does nothing; pinching still
  /// zooms, and double-clicking with a mouse still selects a word on the web and
  /// desktop.
  final bool enableDoubleTap;

  /// Whether pages slide when the reader swipes to another one.
  ///
  /// Defaults to `true`. When `false`, the next page replaces the current one at
  /// the end of the swipe, one page (or pair of pages) per swipe, whatever
  /// [pageFling] says. A zoomed page can still be panned, and turns once it is
  /// swiped at its edge.
  ///
  /// Only for [swipeHorizontal], and so without effect on Android's default
  /// engine. [PDFViewController.setPage] has its own `withAnimation`.
  final bool animatePageChanges;

  /// Indicates whether or not the PDF viewer should show scroll indicators - scroll handles on
  /// Android and scrollbars elsewhere.
  ///
  /// NB: with PDFKit on iOS, if [pageFling] is set to true, scroll indicators will not show.
  final bool showScrollIndicators;

  /// The password for a password-protected PDF document. It can be nullable.
  ///
  /// Changing it reopens the document without recreating the platform view.
  /// [onPasswordRequired] reports when it did not open the document.
  ///
  /// Clearing it back to `null` at runtime differs by platform: Android
  /// reopens the document without a password (so an encrypted file asks
  /// again), while iOS ignores the change and keeps an unlocked document open.
  final String? password;

  /// Color theme for page content and the gutter.
  ///
  /// [PdfColorMode.sepia] tints pages like warm paper; it is never chosen by
  /// [PdfColorMode.system].
  ///
  /// Defaults to [PdfColorMode.system], which follows the app [Theme] brightness
  /// (or [MediaQuery] platform brightness when no [Theme] ancestor exists).
  /// [Theme] is `package:material_ui`'s; a `Theme` from the deprecated
  /// `package:flutter/material.dart` is a different type and is not seen, so an
  /// app that has not migrated gets the platform brightness.
  /// `system` is resolved in Dart to `light` or `dark` before being sent to the
  /// native view.
  final PdfColorMode colorMode;

  /// Whether the viewer adds spacing (page breaks) between pages.
  ///
  /// This only controls gaps between pages. It does **not**
  /// change initial zoom or [fitPolicy] — that was a historical iOS bug (#150).
  final bool autoSpacing;

  /// Gap between pages when [autoSpacing] is true.
  ///
  /// Units are points on iOS and logical pixels elsewhere.
  /// `null` (the default) keeps each platform's historical gap:
  /// - Android: `0` with centered [pageAlignment], or `8` with [PageAlignment.top]
  /// - iOS: `4` top+bottom with centered alignment, or `8` bottom-only with top
  /// - Web and desktop: `8`
  ///
  /// Creation-time only (like [autoSpacing]): changing it after the view is
  /// created requires remounting the [PDFView]. See
  /// [#335](https://github.com/endigo/flutter_pdfview/pull/335).
  final int? spacing;

  /// Indicates whether or not the user can "fling" pages in the PDF document. If set to true, page
  /// flinging is enabled.
  final bool pageFling;

  /// Indicates whether or not the viewer snaps to a page after the user has scrolled to it.
  ///
  /// If set to true, snapping is enabled. No effect with PDFKit on iOS.
  final bool pageSnap;

  /// Controls whether the PDF renderer uses anti-aliasing when compositing
  /// page bitmaps (default `true`).
  ///
  /// Only `flutter_pdfview_android_pdfium` uses it. See the README "Render quality"
  /// section and [#158](https://github.com/endigo/flutter_pdfview/issues/158).
  final bool enableAntialiasing;

  /// Uses full-color ARGB_8888 page bitmaps instead of RGB_565 (default
  /// `true`).
  ///
  /// This improves color fidelity and text edges slightly. It does **not**
  /// increase spatial resolution — AndroidPdfViewer still rasterizes at view
  /// pixel size. Prefer raising [thumbnailRatio] for sharper low-res previews.
  /// Only `flutter_pdfview_android_pdfium` uses it.
  final bool useBestQuality;

  /// Re-rasterizes page tiles while the user pinches to zoom (default `true`).
  ///
  /// Without this, zoomed regions stay blurry until the gesture ends. Costs
  /// more CPU/GPU during the pinch. Only `flutter_pdfview_android_pdfium` uses it.
  final bool enableRenderDuringScale;

  /// Full-page preview scale used by AndroidPdfViewer while high-res tiles
  /// load.
  ///
  /// Library default inside AndroidPdfViewer is `0.3`; this plugin defaults to
  /// `0.8` for a sharper first paint. Must be within `(0, 1]` when non-null.
  /// `1.0` is sharpest but uses more memory (one full-page bitmap per cached
  /// page). Only `flutter_pdfview_android_pdfium` uses it.
  final double? thumbnailRatio;

  /// The page to display when the PDF document is loaded.
  final int defaultPage;

  /// How each page is scaled to the viewport on load and when the view resizes.
  ///
  /// - [FitPolicy.WIDTH]: scale so the page width fills the viewport width.
  /// - [FitPolicy.HEIGHT]: scale so the page height fills the viewport height.
  /// - [FitPolicy.BOTH]: scale so the entire page is visible (letterbox if needed).
  final FitPolicy fitPolicy;

  /// How a document that is shorter than the viewport is placed inside it.
  ///
  /// Defaults to [PageAlignment.center] (historical behavior of AndroidPdfViewer
  /// and PDFKit). Use [PageAlignment.top] so free space sits below the page —
  /// typical for single-page PDFs ([#250](https://github.com/endigo/flutter_pdfview/issues/250),
  /// [#272](https://github.com/endigo/flutter_pdfview/issues/272)).
  final PageAlignment pageAlignment;

  /// Indicates whether or not clicking on links in the PDF document will open the link in a new
  /// page. If set to true, link navigation is prevented and [onLinkHandler] is called instead.
  final bool preventLinkNavigation;

  /// The background color drawn behind the document.
  ///
  /// When changed at runtime, the new color is pushed to the native view. Setting
  /// this back to `null` after a non-null value leaves the previous color on
  /// screen (the key is omitted from the settings diff).
  final Color? backgroundColor;

  /// Maximum zoom level. Defaults to 4.0.
  final double maxZoom;

  /// Minimum zoom level. Defaults to 1.0 (fit to page).
  final double minZoom;

  /// Whether the user may select text in the document, by long-pressing or, on
  /// the web and desktop, by dragging with the mouse.
  ///
  /// Defaults to `true`.
  ///
  /// - **iOS**: maps to PDFKit's built-in selection
  ///   ([#285](https://github.com/endigo/flutter_pdfview/issues/285)). Setting it
  ///   to `false` disables the long-press recognizers and clears any selection,
  ///   which is the supported way to stop users copying text out of a document
  ///   ([#108](https://github.com/endigo/flutter_pdfview/issues/108)).
  /// - **Android** (default `androidx.pdf` engine): `false` clears any selection
  ///   and drops new ones as they appear, at runtime.
  /// - **Web, desktop, `flutter_pdfview_android_rust` and `flutter_pdfview_ios_rust`**: `false`
  ///   clears any selection and prevents new ones.
  /// - **Android with `flutter_pdfview_android_pdfium`**: no selection UI, so
  ///   `false` only suppresses the long-press callback, applied on the next
  ///   document load.
  final bool enableTextSelection;

  /// Whether the system edit menu offers copy / share / look-up for a selection.
  ///
  /// Defaults to `true`. Set both this and [enableTextSelection] to `false` to
  /// stop text leaving the document entirely.
  ///
  /// On Android's default `androidx.pdf` engine it removes Copy, Copy link and
  /// smart actions from the selection menu. On the web and desktop, and
  /// with `flutter_pdfview_android_rust` and `flutter_pdfview_ios_rust`, it disables
  /// the copy shortcut and removes Copy from the menu. No effect with
  /// `flutter_pdfview_android_pdfium`, which has no selection.
  final bool enableCopy;

  /// Highlights and markers to draw on top of the pages, the last one uppermost.
  ///
  /// They are kept by your app and not written into the document. Pass a list
  /// with other contents to change them while the document is open.
  ///
  /// To highlight selected text, pass what
  /// [PDFViewController.getSelectedTextAreas] returns to a [PdfHighlight]. To place
  /// a [PdfMarker], use the position of [onPageTap].
  final List<PdfAnnotation> annotations;

  /// Builds widgets to show on a page, such as form fields or buttons, each at a
  /// place on the page given by a [PdfPageWidget].
  ///
  /// Called only for pages on or near the screen, and again when this widget is
  /// rebuilt. A page without widgets returns an empty list.
  ///
  /// The widgets move and zoom with their page. They take taps, text and the
  /// focus, while a drag or a pinch that starts on them still scrolls and zooms
  /// the document, unless the widget handles that gesture itself. Their state
  /// survives zooming, and scrolling as long as the page stays near the screen.
  ///
  /// Only on the web and the desktop, and with `flutter_pdfview_android_rust`
  /// and `flutter_pdfview_ios_rust`: the native viewers of Android and iOS
  /// ignore it. Ask [arePageWidgetsSupported] first.
  final PdfPageWidgetsBuilder? pageWidgetsBuilder;

  /// Your own actions for selected text, shown in the selection menu after
  /// Copy and Select all.
  ///
  /// They also show when [enableCopy] is `false`, which only removes Copy: an
  /// action then still receives the selected text, and what it does with it is
  /// up to your app.
  ///
  /// The list can change while the document is open. Implementations without a
  /// selection menu (`flutter_pdfview_android_pdfium`) and native builds older
  /// than this setting do not show them.
  final List<PdfSelectionAction> selectionActions;

  /// Whether the viewer shows the widgets of [pageWidgetsBuilder].
  ///
  /// `true` on the web and the desktop, and with `flutter_pdfview_android_rust`
  /// and `flutter_pdfview_ios_rust`. `false` with the native viewers of Android
  /// and iOS, which ignore the builder.
  static bool arePageWidgetsSupported() =>
      FlutterPdfViewPlatform.instance is PdfPageWidgetsPlatform;

  @override
  State<PDFView> createState() => _PDFViewState();
}

class _PDFViewState extends State<PDFView> {
  Completer<PDFViewController> _controller = Completer<PDFViewController>();

  /// Bumped when the native platform view must be recreated (new document).
  int _viewGeneration = 0;

  /// Settings the native view of the current generation was created with.
  ///
  /// Captured on the first build of each generation: UiKitView and
  /// PlatformViewLink both send the creation params of that first build, while
  /// UiKitView reports creation through the *latest* build's callback. Diffing
  /// later updates against this snapshot (not against the widget at creation
  /// time) keeps changes made in between from being dropped.
  PdfViewSettings? _creationSettings;
  int _creationSettingsGeneration = -1;

  /// Whether the first [didChangeDependencies] has already been observed.
  ///
  /// The initial dependency pass must not schedule an [updateSettings] (there is
  /// no controller yet, and creation params already carry the resolved mode).
  bool _dependenciesReady = false;

  /// The document source [widget] asks for, whichever parameter it used.
  static PdfSource _sourceOf(PDFView widget) {
    return widget.source ??
        (widget.filePath != null
            ? PdfSource.file(widget.filePath!)
            : PdfSource.bytes(widget.pdfData!));
  }

  _DownloadedPdf? _downloaded;

  /// Shows pages of a [PdfSource.network] document before it is [_downloaded].
  PdfPartialDocument? _partial;
  Object? _downloadError;
  double? _progress;

  /// The in-flight download, cancelled when the source changes or the view disposes.
  PdfDownload? _activeDownload;

  /// Bumped to orphan an in-flight download.
  int _downloadToken = 0;

  void _prepareSource() {
    _discardDownload();
    final PdfSource source = _sourceOf(widget);
    if (source is NetworkPdfSource) unawaited(_download(source));
  }

  Future<void> _openPartial(PdfPartialFile file, PdfPartialDocumentPlatform platform) async {
    final int token = _downloadToken;
    final PdfPartialDocument? document = await platform.openPartialDocument(
      file,
      page: widget.defaultPage,
    );
    if (document == null) return;
    if (!mounted || token != _downloadToken || _downloaded != null || _downloadError != null) {
      unawaited(document.close());
      return;
    }
    setState(() => _partial = document);
  }

  Future<void> _download(NetworkPdfSource source) async {
    final int token = _downloadToken;
    bool isCurrent() => mounted && token == _downloadToken;
    void progress(int received, int? total) {
      if (!isCurrent()) return;
      final double? value = total == null ? null : (received / total).clamp(0.0, 1.0);
      if (_progress != value) {
        _progress = value;
        if (widget.loadingBuilder != null) setState(() {});
      }
      widget.onDownloadProgress?.call(received, total);
    }

    final FlutterPdfViewPlatform platform = FlutterPdfViewPlatform.instance;
    try {
      final _DownloadedPdf pdf = await _loadPdf(
        source,
        onStart: (PdfDownload download) {
          if (isCurrent()) {
            _activeDownload = download;
          } else {
            download.cancel();
          }
        },
        isCurrent: isCurrent,
        onProgress: widget.onDownloadProgress == null && widget.loadingBuilder == null
            ? null
            : progress,
        onPartial: source.progressive && platform is PdfPartialDocumentPlatform
            ? (PdfPartialFile file) {
                if (isCurrent()) {
                  unawaited(_openPartial(file, platform as PdfPartialDocumentPlatform));
                }
              }
            : null,
      );
      if (!isCurrent()) {
        unawaited(pdf.release());
        return;
      }
      _partial?.complete(pdf.path);
      setState(() => _downloaded = pdf);
    } catch (error) {
      if (!isCurrent()) return;
      if (_partial != null) {
        _releasePartial();
        _remountPlatformView();
      }
      setState(() => _downloadError = error);
      widget.onError?.call(error);
    } finally {
      if (isCurrent()) _activeDownload = null;
    }
  }

  /// Closes the document of [_partial] once no viewer shows it any more.
  void _releasePartial() {
    final PdfPartialDocument? document = _partial;
    _partial = null;
    if (document == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(document.close()));
  }

  void _discardDownload() {
    _downloadToken++;
    _activeDownload?.cancel();
    _activeDownload = null;
    _downloaded?.release();
    _downloaded = null;
    _releasePartial();
    _downloadError = null;
    _progress = null;
  }

  @override
  void initState() {
    super.initState();
    _prepareSource();
  }

  /// Coalesces didUpdateWidget + didChangeDependencies in one frame: both schedule
  /// through the same [_controller] future and re-read [widget]/theme at callback
  /// time so the first send carries the union and a second sees an empty diff.
  void _scheduleSettingsUpdate() {
    _controller.future.then((PDFViewController controller) {
      if (!mounted) {
        return;
      }
      controller._updateWidget(
        widget,
        resolvedColorMode: _resolveColorMode(context, widget.colorMode),
      );
    });
  }

  void _remountPlatformView() {
    if (!mounted) {
      return;
    }
    // Dispose the previous controller so native resources are released (#261).
    // Bump generation first so any late creation callback from the old platform
    // view is ignored and disposes its controller instead of completing the
    // new Completer (stale onPlatformViewCreated race).
    final Completer<PDFViewController> previous = _controller;
    _viewGeneration++;
    if (previous.isCompleted) {
      previous.future.then((PDFViewController c) => c.dispose());
    }
    setState(() {
      _controller = Completer<PDFViewController>();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Theme may change without didUpdateWidget (e.g. a const PDFView under a
    // new ThemeMode). Skip the first pass — creation params already include the
    // resolved mode from build().
    if (_dependenciesReady) {
      _scheduleSettingsUpdate();
    } else {
      _dependenciesReady = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Resolve here (not only in didChangeDependencies) so Theme/MediaQuery
    // dependencies register correctly: StatefulElement.performRebuild clears
    // _dependencies before build().
    final PdfColorMode resolvedColorMode = _resolveColorMode(context, widget.colorMode);

    String? filePath;
    String? assetPath;
    Uint8List? pdfData;
    switch (_sourceOf(widget)) {
      case FilePdfSource(:final String path):
        filePath = path;
      case UriPdfSource(:final Uri uri):
        filePath = uri.toString();
      case AssetPdfSource(:final String name):
        assetPath = name;
      case BytesPdfSource(:final Uint8List data):
        pdfData = data;
      case NetworkPdfSource():
        final String? downloaded = _downloaded?.path;
        if (downloaded == null && _partial == null) {
          // No native view yet: nothing to create until the file exists.
          final Object? error = _downloadError;
          final int token = _downloadToken;
          if (error != null && widget.errorBuilder != null) {
            return widget.errorBuilder!(context, error, () {
              if (mounted && token == _downloadToken) setState(_prepareSource);
            });
          }
          return widget.loadingBuilder?.call(context, _progress) ??
              widget.placeholder ??
              const SizedBox.expand();
        }
        filePath = downloaded;
    }

    // Capture generation at build time so platform-view creation callbacks
    // from a previous mount cannot complete the current Completer.
    final int generation = _viewGeneration;
    final PdfViewSettings settings = _settingsFromWidget(
      widget,
      resolvedColorMode: resolvedColorMode,
    );
    if (_creationSettingsGeneration != generation) {
      _creationSettingsGeneration = generation;
      _creationSettings = settings;
    }
    return FlutterPdfViewPlatform.instance.buildView(
      key: ValueKey<int>(generation),
      creationParams: PdfViewCreationParams(
        filePath: filePath,
        assetPath: assetPath,
        pdfData: pdfData,
        partialDocument: _partial,
        settings: settings,
      ),
      callbacks: _callbacksFromWidget(widget),
      gestureRecognizers: widget.gestureRecognizers,
      layoutDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      onPlatformViewCreated: (PdfViewPlatformController platformController) {
        _onPlatformViewCreated(
          platformController,
          generation: generation,
          resolvedColorMode: resolvedColorMode,
        );
      },
    );
  }

  void _onPlatformViewCreated(
    PdfViewPlatformController platformController, {
    required int generation,
    required PdfColorMode resolvedColorMode,
  }) {
    final PDFViewController controller = PDFViewController._(
      platformController,
      widget,
      resolvedColorMode: resolvedColorMode,
      creationSettings: generation == _creationSettingsGeneration ? _creationSettings : null,
    );
    // Ignore late callbacks from a remounted/disposed platform view so they
    // cannot complete the new Completer with a stale controller.
    if (!mounted || generation != _viewGeneration) {
      controller.dispose();
      return;
    }
    if (_controller.isCompleted) {
      controller.dispose();
      return;
    }
    _controller.complete(controller);
    widget.onViewCreated?.call(controller);
    // The widget may have been rebuilt with different settings between the
    // build that created the native view and now; push that difference. A
    // no-op (no channel call) when nothing changed.
    _scheduleSettingsUpdate();
  }

  @override
  void didUpdateWidget(PDFView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // #181: a new document source must load a new document. Settings-only
    // updates go through the method channel; document changes remount the view.
    final bool documentChanged = _sourceOf(widget) != _sourceOf(oldWidget);
    if (documentChanged) {
      _remountPlatformView();
      _prepareSource();
      return;
    }
    _scheduleSettingsUpdate();
  }

  @override
  void dispose() {
    _discardDownload();
    // Invalidate in-flight creation callbacks before tearing down the controller.
    _viewGeneration++;
    if (_controller.isCompleted) {
      _controller.future.then((PDFViewController controller) => controller.dispose());
    }
    super.dispose();
  }
}
