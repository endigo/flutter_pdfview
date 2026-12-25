import 'dart:ui' show BlendMode, Color, ColorFilter;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// The settings a viewer currently runs with.
///
/// Built from the creation settings and changed in place by the runtime
/// updates the app-facing package sends.
class ViewerOptions {
  /// Reads the creation [settings], with `PDFView`'s defaults for absent ones.
  ViewerOptions(PdfViewSettings settings)
    : swipeHorizontal = settings.swipeHorizontal ?? false,
      showScrollIndicators = settings.showScrollIndicators ?? false,
      fitPolicy = settings.fitPolicy ?? FitPolicy.WIDTH,
      defaultPage = settings.defaultPage ?? 0,
      pageGap = _pageGap(settings),
      enableSwipe = settings.enableSwipe ?? true,
      pageFling = settings.pageFling ?? true,
      pageSnap = settings.pageSnap ?? true,
      pageAlignment = settings.pageAlignment ?? PageAlignment.center,
      preventLinkNavigation = settings.preventLinkNavigation ?? false,
      backgroundColor = settings.backgroundColor,
      pageMode = settings.pageMode,
      rtl = settings.rtl,
      enableDoubleTap = settings.enableDoubleTap,
      animatePageChanges = settings.animatePageChanges,
      colorMode = settings.colorMode,
      enableTextSelection = settings.enableTextSelection ?? true,
      enableCopy = settings.enableCopy ?? true,
      annotations = settings.annotations,
      selectionActions = settings.selectionActions,
      minZoom = _validZoom(settings.minZoom) ?? 1,
      maxZoom = _validZoom(settings.maxZoom) ?? 4 {
    if (maxZoom < minZoom) maxZoom = minZoom;
  }

  /// Whether pages are laid out side by side.
  final bool swipeHorizontal;

  /// Whether scroll bars are drawn.
  final bool showScrollIndicators;

  /// How each page is scaled to the viewport.
  final FitPolicy fitPolicy;

  /// The page shown first.
  final int defaultPage;

  /// The gap between two pages at zoom 1, in logical pixels.
  final double pageGap;

  /// Whether the user can scroll.
  bool enableSwipe;

  /// Whether a fling turns one page (horizontal layout only).
  bool pageFling;

  /// Whether scrolling comes to rest on a page (horizontal layout only).
  bool pageSnap;

  /// Where a document shorter than the viewport sits.
  PageAlignment pageAlignment;

  /// Whether links are only reported.
  bool preventLinkNavigation;

  /// The requested color behind the pages, if any.
  Color? backgroundColor;

  /// How many pages are shown side by side.
  PdfPageMode pageMode;

  /// Whether pages run from right to left.
  bool rtl;

  /// Whether a double tap zooms.
  bool enableDoubleTap;

  /// Whether pages slide when the reader turns them.
  bool animatePageChanges;

  /// The resolved color mode.
  PdfColorMode colorMode;

  /// Whether the user can select text.
  bool enableTextSelection;

  /// Whether selected text can be copied.
  bool enableCopy;

  /// The marks drawn on top of the pages, the last one uppermost.
  List<PdfAnnotation> annotations;

  /// The titles of the app's actions in the selection menu.
  List<String> selectionActions;

  /// The smallest zoom, relative to the fitted page.
  double minZoom;

  /// The largest zoom, relative to the fitted page.
  double maxZoom;

  /// Whether one page is shown at a time, as iOS does for horizontal flinging.
  bool get paged => swipeHorizontal && (pageFling || !animatePageChanges);

  /// Whether a swipe shows the next page at its end, without dragging it in.
  bool get swipeJumps => swipeHorizontal && !animatePageChanges;

  /// The number of pages side by side in a view of [width] logical pixels.
  int pagesPerRow(double width) => switch (pageMode) {
    PdfPageMode.single => 1,
    PdfPageMode.double => 2,
    PdfPageMode.auto => width >= kPdfDoublePageMinWidth ? 2 : 1,
  };

  /// Whether the engine draws pages inverted.
  bool get dark => colorMode == PdfColorMode.dark;

  /// The color of an empty page.
  Color get paperColor => switch (colorMode) {
    PdfColorMode.dark => const Color(0xFF000000),
    PdfColorMode.sepia => kPdfSepiaPaper,
    PdfColorMode.light || PdfColorMode.system => const Color(0xFFFFFFFF),
  };

  /// Tints what the engine drew, which is always light or dark.
  ColorFilter? get pageFilter => colorMode == PdfColorMode.sepia
      ? const ColorFilter.mode(kPdfSepiaPaper, BlendMode.modulate)
      : null;

  /// The color drawn behind the pages.
  Color get effectiveBackground => backgroundColor ?? paperColor;

  /// Applies a runtime update keyed like `PdfViewSettings.updatesMap`.
  ///
  /// A null value leaves the setting unchanged, and unknown keys are ignored:
  /// rejecting them would fail the rebuild that sent them. The password is not
  /// a display setting and is handled by the viewer.
  void apply(Map<String, dynamic> updates) {
    enableSwipe = _bool(updates['enableSwipe']) ?? enableSwipe;
    rtl = _bool(updates['rtl']) ?? rtl;
    enableDoubleTap = _bool(updates['enableDoubleTap']) ?? enableDoubleTap;
    animatePageChanges = _bool(updates['animatePageChanges']) ?? animatePageChanges;
    pageFling = _bool(updates['pageFling']) ?? pageFling;
    pageSnap = _bool(updates['pageSnap']) ?? pageSnap;
    preventLinkNavigation = _bool(updates['preventLinkNavigation']) ?? preventLinkNavigation;
    enableTextSelection = _bool(updates['enableTextSelection']) ?? enableTextSelection;
    enableCopy = _bool(updates['enableCopy']) ?? enableCopy;
    if (updates['colorMode'] case final String mode) {
      colorMode = PdfColorMode.values.asNameMap()[mode.split('.').last] ?? PdfColorMode.light;
    }
    if (updates['pageMode'] case final String mode) {
      pageMode = PdfPageMode.values.asNameMap()[mode] ?? pageMode;
    }
    if (updates['pageAlignment'] case final String alignment) {
      pageAlignment = alignment.split('.').last == PageAlignment.top.name
          ? PageAlignment.top
          : PageAlignment.center;
    }
    if (updates['annotations'] case final List<Object?> maps) {
      annotations = <PdfAnnotation>[
        for (final Object? map in maps) PdfAnnotation.fromMap(map! as Map<Object?, Object?>),
      ];
    }
    if (updates['selectionActions'] case final List<Object?> titles) {
      selectionActions = List<String>.unmodifiable(titles.cast<String>());
    }
    if (updates['backgroundColor'] case final int argb) {
      backgroundColor = Color(argb);
    }
    final double newMin = _validZoom(updates['minZoom']) ?? minZoom;
    final double newMax = _validZoom(updates['maxZoom']) ?? maxZoom;
    if (newMax >= newMin) {
      minZoom = newMin;
      maxZoom = newMax;
    }
  }

  static bool? _bool(Object? value) => value is bool ? value : null;

  static double? _validZoom(Object? value) =>
      value is num && value.isFinite && value > 0 ? value.toDouble() : null;

  static double _pageGap(PdfViewSettings settings) {
    if (!(settings.autoSpacing ?? true)) return 0;
    final int spacing = settings.spacing ?? 8;
    return spacing < 0 ? 0 : spacing.toDouble();
  }
}
