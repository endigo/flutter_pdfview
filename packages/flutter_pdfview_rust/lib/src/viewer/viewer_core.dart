import 'dart:async';
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../document/document_fonts.dart';
import '../engine/engine.dart';
import 'document_session.dart';
import 'link_handler.dart';
import 'page_content.dart';
import 'page_layout.dart';
import 'page_renderer.dart';
import 'text_layer.dart';
import 'viewer_options.dart';
import 'viewer_services.dart';
import 'viewport_model.dart';
import 'viewport_motion.dart';
import 'viewport_navigator.dart';

/// Ties the parts of one viewer together: it opens the document, lays it out,
/// keeps the renderer up to date and reports events.
class ViewerCore {
  /// Creates a viewer for [params]. Nothing is loaded until [start].
  ViewerCore({
    required PdfViewCreationParams params,
    required this._callbacks,
    required ViewerServices services,
    required TickerProvider vsync,
  }) : options = ViewerOptions(params.settings),
       pageWidgetsBuilder = ValueNotifier<PdfPageWidgetsBuilder?>(_callbacks?.pageWidgetsBuilder) {
    motion = ViewportMotion(vsync, viewport)..onDestinationChanged = _onDestinationChanged;
    navigator = ViewportNavigator(viewport: viewport, motion: motion, options: options);
    renderer = PageRenderer(decodePixels: services.decodePixels, onPageError: _onRenderError);
    content = PageContent(onPageError: _onPageError);
    text = TextLayer(
      content: content,
      navigator: navigator,
      options: options,
      callbacks: () => _callbacks,
    );
    links = LinkHandler(
      content: content,
      navigator: navigator,
      options: options,
      openUrl: services.openUrl,
      callbacks: () => _callbacks,
    );
    _session = DocumentSession(
      params: params,
      createEngine: services.createEngine,
      onOpened: _onOpened,
      onFailed: _onFailed,
    );
    viewport.setZoomLimits(options.minZoom, options.maxZoom);
    _lastZoom = viewport.zoom;
    viewport.addListener(_onViewportChanged);
    renderer.addListener(_scheduleUpdate);
    text.selection.addListener(_scheduleUpdate);
    repaint = Listenable.merge(<Listenable>[
      viewport,
      renderer,
      content,
      text.selection,
      text.search,
      _appearance,
    ]);
  }

  /// The live settings.
  final ViewerOptions options;

  /// The scroll offset and zoom.
  final ViewportModel viewport = ViewportModel();

  /// Animates the viewport.
  late final ViewportMotion motion;

  /// Moves through the document.
  late final ViewportNavigator navigator;

  /// Draws pages.
  late final PageRenderer renderer;

  /// Loads text and links.
  late final PageContent content;

  /// Selection and search.
  late final TextLayer text;

  /// Follows links.
  late final LinkHandler links;

  /// Notifies when the viewer looks different.
  late final Listenable repaint;

  /// Builds the app's widgets on a page. The app gives a new one whenever it
  /// rebuilds, as its widgets may have changed.
  final ValueNotifier<PdfPageWidgetsBuilder?> pageWidgetsBuilder;

  /// Notifies when settings or the layout changed.
  Listenable get appearance => _appearance;

  /// Device pixels per logical pixel.
  double devicePixelRatio = 1;

  late final DocumentSession _session;
  DocumentFonts? _fonts;

  /// The document while it is downloading.
  PdfGrowingDocument? _growing;
  final _Appearance _appearance = _Appearance();
  PdfViewCallbacks? _callbacks;

  List<Size>? _pageSizes;
  Size _size = Size.zero;

  /// The page to show as soon as there is a layout.
  int? _initialPage;

  /// How long a zoom must rest before pages are rendered for it.
  static const Duration _settleDelay = Duration(milliseconds: 150);
  Timer? _settleTimer;
  double _lastZoom = 1;

  bool _updateScheduled = false;
  bool _renderPending = false;
  bool _loadReported = false;
  bool _isUnreadable = false;

  /// What the opening render reported before [PdfViewCallbacks.onLoadComplete].
  final List<(int, Object)> _earlyErrors = <(int, Object)>[];
  int? _reportedPage;
  (Offset, double)? _drawn;
  bool _disposed = false;

  /// Whether the viewer is gone.
  bool get isDisposed => _disposed;

  /// The open document, if any.
  PdfEngineDocument? get document => _session.document;

  /// The size of every page in points, or null while no document is open.
  List<Size>? get pageSizes => _pageSizes;

  /// Whether the last layout had room to show something.
  bool get hasSize => _size.width > 1 && _size.height > 1;

  /// Replaces the callbacks; null stops reporting for good.
  set callbacks(PdfViewCallbacks? value) {
    if (_callbacks == null) return;
    _callbacks = value;
    // Without callbacks the viewer is on its way out: its widgets stay until then.
    if (value != null) pageWidgetsBuilder.value = value.pageWidgetsBuilder;
  }

  // -------------------------------------------------------------- document

  /// Opens the document, unless the app has already asked for that with a
  /// password of its own.
  void start(String? password) {
    if (!_session.hasStarted) unawaited(_session.open(password));
  }

  void _onOpened(PdfEngineDocument document) {
    final List<Size> sizes = _pageSizes = List<Size>.unmodifiable(document.pageSizes);
    renderer.attach(document, sizes);
    content.attach(document);
    text.pageCount = sizes.length;
    final int page = _initialPage ?? options.defaultPage;
    _initialPage = page < 0 || page >= sizes.length ? sizes.length - 1 : page;
    _renderPending = true;
    _configureLayout();
    _changed();
    if (document is PdfGrowingDocument) {
      document.addListener(_onDocumentGrew);
      _growing = document;
      text.search.isHeld = true;
      // It can have grown before this viewer got it.
      if (document.filePath != null) _onDocumentGrew();
    } else {
      _fonts = DocumentFonts(document, onChanged: _onFontsChanged);
      // The worker can paint while we wait for the first frame's callbacks.
      if (viewport.layout != null) _renderViewport(opening: true);
    }
  }

  void _onDocumentGrew() {
    final PdfGrowingDocument document = _growing!;
    renderer.forget(document.takeChangedPages());
    if (!listEquals(document.pageSizes, _pageSizes)) {
      final List<Size> sizes = _pageSizes = List<Size>.unmodifiable(document.pageSizes);
      renderer.attach(document, sizes);
      text.pageCount = sizes.length;
      _configureLayout();
      _appearance.changed();
    }
    if (document.whole case final PdfEngineDocument whole) {
      _stopGrowing();
      // Only the complete file has everything that some pages show, such as form fields.
      renderer.redraw();
      // Links between pages work only now.
      content
        ..detach()
        ..attach(document);
      _fonts = DocumentFonts(whole, onChanged: _onFontsChanged);
    } else if (document.failure case final String message) {
      _stopGrowing();
      // Set first, so that a callback can already reload.
      _isUnreadable = true;
      _onFailed(message, null);
    }
    _scheduleUpdate();
  }

  void _stopGrowing() {
    _growing?.removeListener(_onDocumentGrew);
    _growing = null;
    text.search.isHeld = false;
  }

  void _onFontsChanged() {
    _renderAgain();
    _changed();
  }

  void _renderAgain() {
    _earlyErrors.clear();
    renderer.reset();
  }

  void _onFailed(String message, PDFPasswordFailure? passwordFailure) {
    if (passwordFailure != null) _callbacks?.onPasswordRequired?.call(passwordFailure);
    _callbacks?.onError?.call(message);
  }

  void _onRenderError(int page, Object error) {
    if (_renderPending && !_loadReported) {
      _earlyErrors.add((page, error));
    } else {
      _onPageError(page, error);
    }
  }

  static bool _meansUnreadable(Object error) =>
      error is PdfEngineException && error.error == PdfEngineError.unreadable;

  void _onPageError(int page, Object error) {
    final bool becameUnreadable = !_isUnreadable && _meansUnreadable(error);
    // Set first, so that a callback can already reload.
    if (becameUnreadable) _isUnreadable = true;
    _callbacks?.onPageError?.call(page, error.toString());
    if (becameUnreadable) _onFailed('The file changed or can no longer be read.', null);
  }

  /// Reports a tap that is not part of a double tap, at the place [at] on a page.
  void reportTap(PagePoint? at) {
    _callbacks?.onTap?.call();
    if (at != null) _callbacks?.onPageTap?.call(at.page, at.point);
  }

  /// Reports that the user chose the app's selection action [title], at
  /// [index], with the selected text. With [clear], nothing is selected afterwards.
  Future<void> reportSelectionAction(int index, String title, {required bool clear}) async {
    final PdfEngineDocument? opened = document;
    final PdfSelection? selected = await text.takeSelection(clear: clear);
    if (selected == null || _disposed || document != opened) return;
    _callbacks?.onSelectionAction?.call(index, title, selected);
  }

  /// Tries [password]. A document that is already open only starts over, as on
  /// iOS, whatever the password is.
  Future<bool> unlock(String password) async {
    if (_disposed) return false;
    if (document == null) return _session.open(password);
    motion.stop();
    final int page = options.defaultPage;
    viewport.reset(page: page < 0 || page >= text.pageCount ? text.pageCount - 1 : page);
    _renderPending = true;
    _scheduleUpdate();
    return true;
  }

  /// Draws the document again from its first page. Tries to open it again if
  /// that failed before, or if its file became unreadable.
  Future<bool> reload() async {
    if (_disposed) return false;
    if (_isUnreadable || _earlyErrors.any((e) => _meansUnreadable(e.$2))) _closeDocument();
    if (document == null) return _session.open(_session.password);
    motion.stop();
    _renderAgain();
    viewport.reset(page: 0);
    _changed();
    return true;
  }

  void _closeDocument() {
    motion.stop();
    text
      ..clearSelection()
      ..clearSearch();
    _stopGrowing();
    _fonts?.close();
    renderer.detach();
    content.detach();
    _session.close();
    viewport.clearLayout();
    text.pageCount = 0;
    _pageSizes = null;
    _reportedPage = null;
    _initialPage = 0;
    _loadReported = _isUnreadable = false;
    _earlyErrors.clear();
  }

  /// Shows [page], or remembers it until the document is open.
  bool goToPage(int page, {required bool animate}) {
    if (_disposed || page < 0) return false;
    if (viewport.layout == null || _initialPage != null) {
      if (_pageSizes != null && page >= _pageSizes!.length) return false;
      _initialPage = page;
      return true;
    }
    if (page >= text.pageCount) return false;
    navigator.goToPage(page, animate: animate);
    if (!motion.isActive) settleZoom();
    return true;
  }

  // ---------------------------------------------------------------- layout

  /// Lays the pages out for a viewport of [size]. Called during layout.
  void layOut(Size size, double devicePixelRatio) {
    if (size == _size && devicePixelRatio == this.devicePixelRatio) return;
    this.devicePixelRatio = devicePixelRatio;
    final bool resized = size != _size;
    _size = size;
    if (resized) _configureLayout();
    _scheduleUpdate();
  }

  void _configureLayout() {
    final List<Size>? pageSizes = _pageSizes;
    if (pageSizes == null || !hasSize) return;
    viewport.setLayout(
      PageLayout(
        pageSizes: pageSizes,
        viewport: _size,
        fitPolicy: options.fitPolicy,
        horizontal: options.swipeHorizontal,
        paged: options.paged,
        alignment: options.pageAlignment,
        gap: options.pageGap,
        pagesPerRow: options.pagesPerRow(_size.width),
        rtl: options.rtl,
      ),
      alignTop: options.pageAlignment == PageAlignment.top,
    );
    motion.layoutChanged();
    final int? page = _initialPage;
    if (page != null) {
      _initialPage = null;
      viewport.reset(page: page, zoom: viewport.zoom, notify: false);
    }
  }

  // -------------------------------------------------------------- settings

  /// The updates that move the pages.
  static const List<String> _layoutSettings = <String>[
    'pageFling',
    'animatePageChanges',
    'pageAlignment',
    'pageMode',
    'rtl',
  ];

  /// Applies a runtime update. See [ViewerOptions.apply].
  void applySettings(Map<String, dynamic> updates) {
    if (_disposed) return;
    options.apply(updates);
    final Object? password = updates['password'];
    // Without a password nothing happens, as on iOS: an open document stays
    // open.
    if (password is String) unawaited(unlock(password));
    if (!options.enableSwipe) motion.stop();
    if (_layoutSettings.any(updates.containsKey)) _configureLayout();
    if (updates.containsKey('minZoom') || updates.containsKey('maxZoom')) {
      setZoomLimits(options.minZoom, options.maxZoom);
    }
    if (!options.enableTextSelection) text.clearSelection();
    _changed();
  }

  /// Sets the allowed zoom range.
  void setZoomLimits(double min, double max) {
    options.minZoom = min;
    options.maxZoom = max;
    motion.stop();
    viewport.setZoomLimits(min, max);
    settleZoom();
  }

  // --------------------------------------------------------------- updates

  void _changed() {
    _appearance.changed();
    _scheduleUpdate();
  }

  void _onViewportChanged() {
    if (viewport.zoom != _lastZoom) {
      _lastZoom = viewport.zoom;
      _settleTimer?.cancel();
      _settleTimer = Timer(_settleDelay, settleZoom);
    }
    _scheduleUpdate();
  }

  /// Renders for the current zoom now instead of waiting for it to rest.
  void settleZoom() {
    _settleTimer?.cancel();
    _settleTimer = null;
    // Let the worker start during the wait for vsync. Callbacks stay after paint.
    if (!_renderPending && !_disposed) _renderViewport();
    _scheduleUpdate();
  }

  /// Renders what a zoom leads to while it is still moving, so that the page is
  /// sharp when it gets there.
  void _onDestinationChanged() {
    if (motion.destination == null) {
      settleZoom();
    } else if (!_renderPending && !_disposed) {
      _renderViewport();
    }
  }

  /// Runs [_update] once after the next frame, however often things change.
  void _scheduleUpdate() {
    if (_updateScheduled || _disposed) return;
    _updateScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback(_update)
      ..ensureVisualUpdate();
  }

  void _update(Duration _) {
    _updateScheduled = false;
    if (_disposed || viewport.layout == null) return;
    _reportPage();
    // Any callback can reload, which closes an unreadable document.
    if (viewport.layout == null) return;
    final bool opening = _renderPending;
    if (_renderPending) {
      _renderPending = false;
      _drawn = (viewport.offset, viewport.zoom);
      _callbacks?.onRender?.call(text.pageCount);
      if (viewport.layout == null) return;
      if (!_loadReported) {
        _loadReported = true;
        _callbacks?.onLoadComplete?.call(text.pageCount);
      }
      // Any callback can reload, which clears the rest.
      while (_earlyErrors.isNotEmpty) {
        final (int page, Object error) = _earlyErrors.removeAt(0);
        _onPageError(page, error);
      }
    } else {
      _reportDraw();
    }
    if (viewport.layout == null) return;
    _renderViewport(opening: opening);
    _loadContent(linksToo: _settleTimer == null && !motion.isActive);
  }

  void _renderViewport({bool opening = false}) {
    if (_growing case final PdfGrowingDocument document) {
      final (:int first, :int last) = viewport.visiblePages();
      document.request(first, last);
    }
    final ViewportModel? destination = motion.destination;
    renderer.update(
      viewport: destination ?? viewport,
      leaving: destination == null ? null : viewport,
      devicePixelRatio: devicePixelRatio,
      dark: options.dark,
      settled: destination != null || _settleTimer == null,
      opening: opening,
    );
  }

  void _loadContent({required bool linksToo}) {
    final ({int first, int last}) pages = viewport.visiblePages();
    content.reserve(pages.first, pages.last);
    for (int page = pages.first; page <= pages.last; page++) {
      // Links are needed the moment the user taps or points at one.
      if (linksToo && content.linksOf(page) == null) unawaited(content.loadLinks(page));
      // "Select all" reaches pages whose text is only needed once they show up.
      if (text.selection.covers(page) && content.textOf(page) == null) {
        unawaited(content.loadText(page));
      }
    }
  }

  void _reportPage() {
    final int page = viewport.currentPage;
    if (page == _reportedPage) return;
    _reportedPage = page;
    _callbacks?.onPageChanged?.call(page, text.pageCount);
  }

  void _reportDraw() {
    final (Offset, double) state = (viewport.offset, viewport.zoom);
    if (state == _drawn) return;
    _drawn = state;
    final Offset position = this.position;
    _callbacks?.onDraw?.call(position.dx, position.dy, viewport.zoom);
  }

  /// Where the top left corner of the document is, relative to the viewport's.
  /// Subtracting from zero avoids reporting a negative zero.
  Offset get position => Offset(0 - viewport.offset.dx, 0 - viewport.offset.dy);

  /// Frees what is not on screen.
  void releaseMemory() => renderer.cache.removeWhere((key) => !renderer.cache.pinned.contains(key));

  /// Closes the document and stops everything. Idempotent.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _callbacks = null;
    _settleTimer?.cancel();
    motion.dispose();
    renderer.dispose();
    text.dispose();
    content.dispose();
    viewport.dispose();
    _appearance.dispose();
    pageWidgetsBuilder.dispose();
    _stopGrowing();
    _fonts?.close();
    _session.close();
  }
}

class _Appearance extends ChangeNotifier {
  void changed() => notifyListeners();
}
