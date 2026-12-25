part of '../flutter_pdfview.dart';

/// Builds the settings snapshot the platform interface consumes from [widget].
///
/// [resolvedColorMode] must never be [PdfColorMode.system]; see
/// [_resolveColorMode].
PdfViewSettings _settingsFromWidget(PDFView widget, {required PdfColorMode resolvedColorMode}) {
  assert(
    resolvedColorMode != PdfColorMode.system,
    'system must be resolved before building settings',
  );
  return PdfViewSettings(
    enableSwipe: widget.enableSwipe,
    swipeHorizontal: widget.swipeHorizontal,
    pageMode: widget.pageMode,
    rtl: widget.rtl,
    enableDoubleTap: widget.enableDoubleTap,
    animatePageChanges: widget.animatePageChanges,
    showScrollIndicators: widget.showScrollIndicators,
    password: widget.password,
    colorMode: resolvedColorMode,
    autoSpacing: widget.autoSpacing,
    spacing: widget.spacing,
    pageFling: widget.pageFling,
    pageSnap: widget.pageSnap,
    enableAntialiasing: widget.enableAntialiasing,
    useBestQuality: widget.useBestQuality,
    enableRenderDuringScale: widget.enableRenderDuringScale,
    thumbnailRatio: widget.thumbnailRatio,
    defaultPage: widget.defaultPage,
    fitPolicy: widget.fitPolicy,
    pageAlignment: widget.pageAlignment,
    preventLinkNavigation: widget.preventLinkNavigation,
    backgroundColor: widget.backgroundColor,
    maxZoom: widget.maxZoom,
    minZoom: widget.minZoom,
    enableTextSelection: widget.enableTextSelection,
    enableCopy: widget.enableCopy,
    annotations: widget.annotations,
    selectionActions: <String>[
      for (final PdfSelectionAction action in widget.selectionActions) action.title,
    ],
  );
}

/// How far beside a mark a tap still counts, in PDF points.
double get _annotationTapSlop => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia => 8,
  TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.windows => 0,
};

/// The uppermost of [annotations] at [position], or else the uppermost near it.
PdfAnnotation? _annotationAt(List<PdfAnnotation> annotations, int pageIndex, Offset position) {
  PdfAnnotation? near;
  for (final PdfAnnotation annotation in annotations.reversed) {
    if (annotation.pageIndex != pageIndex) continue;
    if (annotation.contains(position)) return annotation;
    if (near == null && annotation.contains(position, tolerance: _annotationTapSlop)) {
      near = annotation;
    }
  }
  return near;
}

/// Bundles the event callbacks declared on [widget] for the platform interface.
///
/// Rebuilt whenever the widget changes so a platform controller never dispatches
/// to a stale closure.
PdfViewCallbacks _callbacksFromWidget(PDFView widget) {
  return PdfViewCallbacks(
    onRender: widget.onRender,
    onPageChanged: widget.onPageChanged,
    onError: widget.onError,
    onPageError: widget.onPageError,
    onPasswordRequired: widget.onPasswordRequired,
    onLinkHandler: widget.onLinkHandler,
    onLoadComplete: widget.onLoadComplete,
    onDraw: widget.onDraw,
    onTap: widget.onTap,
    onPageTap: widget.onAnnotationTap == null
        ? widget.onPageTap
        : (int pageIndex, Offset position) {
            final PdfAnnotation? annotation = _annotationAt(
              widget.annotations,
              pageIndex,
              position,
            );
            if (annotation != null) {
              widget.onAnnotationTap!(annotation);
            } else {
              widget.onPageTap?.call(pageIndex, position);
            }
          },
    onTextSelectionChanged: widget.onTextSelectionChanged,
    onSearchResultChanged: widget.onSearchResultChanged,
    onSelectionAction: (int index, String title, PdfSelection selection) {
      final List<PdfSelectionAction> actions = widget.selectionActions;
      // The menu may be open since before the actions changed places.
      final PdfSelectionAction? chosen = actions.elementAtOrNull(index)?.title == title
          ? actions[index]
          : actions.where((PdfSelectionAction action) => action.title == title).firstOrNull;
      chosen?.onPressed(selection);
    },
    pageWidgetsBuilder: widget.pageWidgetsBuilder,
  );
}

/// Resolves [PdfColorMode.system] to [PdfColorMode.light] or
/// [PdfColorMode.dark]; other modes are returned as they are.
///
/// Call it from `build` so [Theme]/[MediaQuery] dependencies stick.
PdfColorMode _resolveColorMode(BuildContext context, PdfColorMode mode) {
  if (mode != PdfColorMode.system) return mode;
  // Prefer Theme when a Theme widget is actually an ancestor. Theme.of alone
  // returns ThemeData.fallback() (light) when none is present, which would
  // hide platform dark mode.
  final bool hasTheme = context.findAncestorWidgetOfExactType<Theme>() != null;
  return _resolveBrightness(
    mode,
    hasTheme ? Theme.of(context).brightness : MediaQuery.platformBrightnessOf(context),
  );
}

PdfColorMode _resolveBrightness(PdfColorMode mode, Brightness brightness) => switch (mode) {
  PdfColorMode.system => brightness == Brightness.dark ? PdfColorMode.dark : PdfColorMode.light,
  _ => mode,
};
