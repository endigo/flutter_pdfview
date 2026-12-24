part of '../flutter_pdfview.dart';

/// Controls a [PDFView] that has been created on the native side.
///
/// An instance is handed to [PDFView.onViewCreated] once the platform view is
/// ready. The controller becomes inert after [dispose] has been called, which
/// happens automatically when the owning [PDFView] leaves the tree or loads a
/// different document.
///
/// Every method forwards to the [PdfViewPlatformController] created by the
/// active [FlutterPdfViewPlatform].
class PDFViewController {
  PDFViewController._(
    this._platform,
    PDFView widget, {
    PdfColorMode resolvedColorMode = PdfColorMode.light,
    PdfViewSettings? creationSettings,
  }) {
    // Diff later updates against what the native view was actually created
    // with, when known; otherwise against the widget.
    _settings =
        creationSettings ?? _settingsFromWidget(widget, resolvedColorMode: resolvedColorMode);
    // The platform controller may have been built with callbacks captured on an
    // earlier build; re-point it at the widget this controller is created for.
    _platform.updateCallbacks(_callbacksFromWidget(widget));
  }

  /// Test-only constructor so unit tests can exercise the method channel
  /// without a real platform view.
  @visibleForTesting
  factory PDFViewController.test(
    int id,
    PDFView widget, {
    PdfColorMode resolvedColorMode = PdfColorMode.light,
  }) => PDFViewController._(
    MethodChannelPdfViewController(id, _callbacksFromWidget(widget)),
    widget,
    resolvedColorMode: resolvedColorMode,
  );

  final PdfViewPlatformController _platform;

  late PdfViewSettings _settings;

  /// Detaches the controller from the native view and stops delivering
  /// callbacks.
  ///
  /// Called automatically by [PDFView]; there is normally no need to call it
  /// directly.
  void dispose() => _platform.dispose();

  /// Returns the number of pages in the loaded document.
  Future<int?> getPageCount() => _platform.getPageCount();

  /// Returns the size, in points, of the page that is currently displayed.
  Future<Size> getCurrentPageSize() => _platform.getCurrentPageSize();

  /// Returns the current scroll offset of the document.
  ///
  /// Waits for any pending [setPosition] calls to settle first, so the returned
  /// value always reflects the latest requested position.
  Future<Offset> getPosition() => _platform.getPosition();

  /// Returns the current zoom scale of the document.
  ///
  /// A fitted page has scale 1, except with PDFKit on iOS, where this is its own
  /// scale: logical pixels per PDF point.
  ///
  /// Waits for any pending [setScale] calls to settle first, so the returned
  /// value always reflects the latest requested scale.
  Future<double> getScale() => _platform.getScale();

  /// The [getScale] of a page fitted to the view now, to zoom relative to it.
  ///
  /// 1, except with PDFKit on iOS, where it is its scale of a fitted page. That
  /// changes when the view is resized or rotated, so read it when it is needed:
  ///
  /// ```dart
  /// await controller.setScale(2 * await controller.getFitScale()); // 200%
  /// ```
  Future<double> getFitScale() async => switch (_platform) {
    final PdfZoomPlatformController platform => await platform.getFitScale(),
    _ => 1.0,
  };

  /// Scrolls the document to [position] and returns whether the native view
  /// accepted the new offset.
  Future<bool> setPosition(Offset position) => _platform.setPosition(position);

  /// Zooms the document to [scale] and returns whether the native view accepted
  /// the new scale.
  ///
  /// [scale] means the same as the value of [getScale], so zoom by a factor of it.
  Future<bool> setScale(double scale) => _platform.setScale(scale);

  /// Sets the minimum, middle and maximum zoom levels of the native view.
  ///
  /// Returns whether the limits were applied.
  Future<bool> setZoomLimits(double minZoom, double midZoom, double maxZoom) =>
      _platform.setZoomLimits(minZoom, midZoom, maxZoom);

  /// Captures the currently visible page and writes it to [fileName].
  ///
  /// Returns the path of the written image, or an empty string on failure.
  Future<String> getScreenshot(String fileName) => _platform.getScreenshot(fileName);

  /// Reopens the current document with [password] and returns whether it is now
  /// unlocked.
  ///
  /// The document is reloaded in place, so a wrong password can be retried
  /// without recreating the platform view; each failure reports
  /// [PDFPasswordFailure.incorrect] through [PDFView.onPasswordRequired].
  /// Resolves once the native viewer has finished reloading. An unencrypted
  /// document simply reloads and returns `true`.
  Future<bool> unlock(String password) => _platform.unlock(password);

  /// Reloads the current document and returns whether the reload succeeded.
  Future<bool> reload() => _platform.reload();

  /// Returns the zero-based index of the page that is currently displayed.
  Future<int?> getCurrentPage() => _platform.getCurrentPage();

  /// Jumps to the zero-based [page] and returns whether the jump succeeded.
  ///
  /// When [withAnimation] is true, the web, desktop, `flutter_pdfview_android_rust`,
  /// `flutter_pdfview_ios_rust` and `flutter_pdfview_android_pdfium` animate the scroll
  /// ([#251](https://github.com/endigo/flutter_pdfview/pull/251)). PDFKit and
  /// Android's default engine ignore the flag (instant jump). Defaults to
  /// `false` so existing callers keep the previous behaviour.
  Future<bool?> setPage(int page, {bool withAnimation = false}) =>
      _platform.setPage(page, withAnimation: withAnimation);

  /// Reports engine and device support, independent of the document contents
  /// and of settings such as [PDFView.enableTextSelection].
  Future<PdfCapabilities> getCapabilities() async {
    final PdfViewPlatformController platform = _platform;
    final Set<PdfLayoutFeature> layouts = switch (platform) {
      final PdfLayoutPlatformController p => await p.getLayoutFeatures(),
      _ => const <PdfLayoutFeature>{},
    };
    return PdfCapabilities._(
      await isTextLayerSupported(),
      await isOutlineSupported(),
      await isPagePositionSupported(),
      Set<PdfLayoutFeature>.unmodifiable(layouts),
    );
  }

  /// Whether this platform has a text layer at all.
  ///
  /// `true` on iOS, web and desktop, and on Android's default `androidx.pdf`
  /// engine where the device supports it. `false` with
  /// `flutter_pdfview_android_pdfium`: AndroidPdfViewer does not bind Pdfium's
  /// `FPDFText_*` API, so there is nothing to select or search
  /// ([#137](https://github.com/endigo/flutter_pdfview/issues/137),
  /// [#285](https://github.com/endigo/flutter_pdfview/issues/285)).
  ///
  /// Branch on this before offering search or selection UI — the text methods
  /// below throw [UnsupportedError] rather than quietly reporting no results.
  Future<bool> isTextLayerSupported() => _platform.isTextLayerSupported();

  /// Searches the document for [query] and returns every match, in document
  /// order.
  ///
  /// The first match becomes active: it is highlighted and scrolled into view,
  /// and [PDFView.onSearchResultChanged] fires. Each call replaces the previous
  /// search session; an empty [query] clears it and returns an empty list.
  ///
  /// An empty result means the document genuinely contains no match. Throws
  /// [UnsupportedError] where there is no text layer — see
  /// [isTextLayerSupported].
  Future<List<PdfTextMatch>> searchText(String query, {bool caseSensitive = false}) =>
      _platform.searchText(query, caseSensitive: caseSensitive);

  /// Activates the next match, wrapping to the first at the end.
  ///
  /// Returns the newly active match, or `null` when no search is active.
  /// Throws [UnsupportedError] where there is no text layer.
  Future<PdfTextMatch?> nextMatch() => _platform.nextMatch();

  /// Activates the previous match, wrapping to the last at the start.
  ///
  /// Returns the newly active match, or `null` when no search is active.
  /// Throws [UnsupportedError] where there is no text layer.
  Future<PdfTextMatch?> previousMatch() => _platform.previousMatch();

  /// Activates the match at [index] of the last [searchText] result.
  ///
  /// Returns the match, or `null` when [index] is out of range.
  /// Throws [UnsupportedError] where there is no text layer.
  Future<PdfTextMatch?> setCurrentMatch(int index) => _platform.setCurrentMatch(index);

  /// Clears search highlights and forgets the last [searchText] result.
  ///
  /// A no-op — never an error — where there is no text layer.
  Future<void> clearSearch() => _platform.clearSearch();

  /// Returns the selected text, or `null` when nothing is selected.
  ///
  /// Throws [UnsupportedError] where there is no text layer, so that `null`
  /// keeps meaning "nothing is selected".
  Future<String?> getSelectedText() => _platform.getSelectedText();

  /// Returns where the selected text is, one entry for each page it is on.
  ///
  /// The rectangles fit [PdfHighlight.rects], so this turns a selection into a
  /// highlight. The list is empty when nothing is selected. Throws
  /// [UnsupportedError] where there is no text layer.
  Future<List<PdfTextArea>> getSelectedTextAreas() async => switch (_platform) {
    final PdfSelectionPlatformController platform => platform.getSelectedTextAreas(),
    _ => throw UnsupportedError('This platform cannot tell where the selected text is.'),
  };

  /// Clears the current text selection, if any.
  ///
  /// A no-op — never an error — where there is no text layer.
  Future<void> clearSelection() => _platform.clearSelection();

  /// Whether this platform can read the outline of a document.
  ///
  /// `true` on iOS, web and desktop, and on Android with
  /// `flutter_pdfview_android_rust` or `flutter_pdfview_android_pdfium`. `false`
  /// on Android's default engine, which has no API for it.
  Future<bool> isOutlineSupported() async => switch (_platform) {
    final PdfOutlinePlatformController platform => platform.isOutlineSupported(),
    _ => false,
  };

  /// Returns the outline of the document: its bookmarks, or table of contents.
  ///
  /// The list is empty when the document has none. Jump to an entry with
  /// `setPage(entry.pageIndex!)`; a heading without a page has a null
  /// `pageIndex`.
  ///
  /// Call it once the document is open, that is after [PDFView.onRender]. Throws
  /// an [UnsupportedError] where [isOutlineSupported] is `false`.
  Future<List<PdfOutlineEntry>> getOutline() async => switch (_platform) {
    final PdfOutlinePlatformController platform => platform.getOutline(),
    _ => throw UnsupportedError('This platform cannot read PDF outlines.'),
  };

  /// Whether this platform can convert between places in the view and on a page.
  ///
  /// Branch on this before calling [viewToPage] or [pageToView].
  Future<bool> isPagePositionSupported() async {
    try {
      await viewToPage(Offset.zero);
      return true;
    } on UnsupportedError {
      return false;
    } on Exception {
      // A viewer that fails, for example while it has no document, does know how.
      return true;
    }
  }

  /// Returns the place on a page that is shown at [offset], in logical pixels from
  /// the top left corner of the [PDFView].
  ///
  /// Null between and outside pages, and while no document is shown. The place is
  /// the one [PDFView.onPageTap] reports for a tap at [offset].
  ///
  /// Waits for pending [setPosition] and [setScale] calls first. Throws an
  /// [UnsupportedError] where [isPagePositionSupported] is `false`.
  Future<PdfPagePosition?> viewToPage(Offset offset) async => switch (_platform) {
    final PdfCoordinatesPlatformController platform => platform.viewToPage(offset),
    _ => throw UnsupportedError('This platform cannot convert places in the view.'),
  };

  /// Returns where [position] is, in logical pixels from the top left corner of the
  /// [PDFView].
  ///
  /// The offset is outside the view when the place is scrolled out of it. It is
  /// only right until the view scrolls or zooms, which [PDFView.onDraw] reports.
  /// Null when the document that is shown has no such page.
  ///
  /// Waits for pending [setPosition] and [setScale] calls first. Throws an
  /// [UnsupportedError] where [isPagePositionSupported] is `false`.
  Future<Offset?> pageToView(PdfPagePosition position) async => switch (_platform) {
    final PdfCoordinatesPlatformController platform => platform.pageToView(position),
    _ => throw UnsupportedError('This platform cannot convert places on a page.'),
  };

  Future<void> _updateWidget(PDFView widget, {required PdfColorMode resolvedColorMode}) async {
    // Refresh callbacks even when no setting changed, so the native view never
    // dispatches into closures from a previous build.
    _platform.updateCallbacks(_callbacksFromWidget(widget));
    await _updateSettings(_settingsFromWidget(widget, resolvedColorMode: resolvedColorMode));
  }

  Future<void> _updateSettings(PdfViewSettings setting) async {
    final Map<String, dynamic> updateMap = _settings.updatesMap(setting);
    if (updateMap.isEmpty) {
      return;
    }
    _settings = setting;
    return _platform.updateSettings(updateMap);
  }
}

/// Features available to a viewer on this device.
@immutable
final class PdfCapabilities {
  const PdfCapabilities._(
    this.supportsSearch,
    this.supportsOutline,
    this.supportsPagePositions,
    this._layouts,
  );

  final Set<PdfLayoutFeature> _layouts;

  /// Whether the engine supports searching a text layer.
  final bool supportsSearch;

  /// Whether the engine supports selecting text.
  bool get supportsSelection => supportsSearch;

  /// Whether the engine can read an embedded table of contents.
  final bool supportsOutline;

  /// Whether [PDFViewController.viewToPage] and [PDFViewController.pageToView] work.
  final bool supportsPagePositions;

  /// Whether [PDFView.swipeHorizontal] can be enabled.
  bool get supportsHorizontalPaging => _layouts.contains(PdfLayoutFeature.horizontalPaging);

  /// Whether [PDFView.pageMode] can show two pages.
  bool get supportsDoublePage => _layouts.contains(PdfLayoutFeature.doublePage);

  /// Whether [PDFView.rtl] can reverse the reading order.
  bool get supportsRtl => _layouts.contains(PdfLayoutFeature.rtl);
}
