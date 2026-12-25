import 'dart:ui' show Color, Rect;

import 'package:flutter/foundation.dart' show listEquals;

import 'pdf_annotation.dart';
import 'types.dart';

/// A snapshot of the mutable settings of a PDF view.
///
/// Used both to build the creation parameters for the native view and to compute
/// the delta that has to be pushed to it when the owning widget is rebuilt with
/// different settings. The key names produced by [toMap] and [updatesMap] are the
/// wire format shared by every platform implementation.
///
/// [colorMode] is always a **resolved** mode, never [PdfColorMode.system]: the
/// app-facing package resolves that one from the ambient theme before a
/// settings snapshot is taken.
class PdfViewSettings {
  /// Creates a settings snapshot.
  PdfViewSettings({
    this.enableSwipe,
    this.swipeHorizontal,
    this.pageMode = PdfPageMode.single,
    this.rtl = false,
    this.enableDoubleTap = true,
    this.animatePageChanges = true,
    this.showScrollIndicators,
    this.password,
    this.nightMode,
    this.colorMode = PdfColorMode.light,
    this.autoSpacing,
    this.spacing,
    this.pageFling,
    this.pageSnap,
    this.enableAntialiasing,
    this.useBestQuality,
    this.enableRenderDuringScale,
    this.thumbnailRatio,
    this.defaultPage,
    this.fitPolicy,
    this.pageAlignment,
    this.preventLinkNavigation,
    this.backgroundColor,
    this.maxZoom,
    this.minZoom,
    this.enableTextSelection,
    this.enableCopy,
    List<PdfAnnotation> annotations = const <PdfAnnotation>[],
    List<String> selectionActions = const <String>[],
  }) : annotations = List<PdfAnnotation>.unmodifiable(annotations.map(_snapshot)),
       selectionActions = List<String>.unmodifiable(selectionActions),
       assert(
         colorMode != PdfColorMode.system,
         'system must be resolved to light or dark before building settings',
       );

  /// Whether the user can swipe to change pages.
  final bool? enableSwipe;

  /// Whether swiping changes pages horizontally rather than vertically.
  final bool? swipeHorizontal;

  /// How many pages are shown side by side.
  ///
  /// An implementation that can show only one page ignores it.
  final PdfPageMode pageMode;

  /// Whether pages run from right to left.
  ///
  /// Mirrors the order of horizontal paging, and of the two pages of a pair.
  /// Page indexes stay those of the document. An implementation that cannot
  /// mirror its layout ignores it.
  final bool rtl;

  /// Whether a double tap zooms in, and back out.
  final bool enableDoubleTap;

  /// Whether pages slide when the reader swipes to another one horizontally.
  ///
  /// When `false`, the next page replaces the current one at the end of the
  /// swipe. An implementation that only scrolls vertically ignores it.
  final bool animatePageChanges;

  /// Whether the native viewer shows scroll indicators.
  final bool? showScrollIndicators;

  /// The password used to open an encrypted document.
  final String? password;

  /// Legacy night-mode flag, kept for native builds that predate [colorMode].
  final bool? nightMode;

  /// Resolved color mode; never [PdfColorMode.system].
  final PdfColorMode colorMode;

  /// Whether the viewer adds spacing (page breaks) between pages.
  final bool? autoSpacing;

  /// Gap between pages in density-independent pixels (Android) / points (iOS).
  ///
  /// Applied only when [autoSpacing] is true. `null` keeps each platform's
  /// historical default (Android: 0, or 8 with [PageAlignment.top]; iOS: 4pt
  /// top+bottom, or 8pt bottom-only with top alignment). Creation-time only —
  /// not included in [updatesMap].
  final int? spacing;

  /// Whether pages can be flung.
  final bool? pageFling;

  /// Whether the viewer snaps to a page after scrolling.
  final bool? pageSnap;

  /// Whether page bitmaps are composited with anti-aliasing (Android only).
  final bool? enableAntialiasing;

  /// Whether full-color ARGB_8888 page bitmaps are used (Android only).
  final bool? useBestQuality;

  /// Whether page tiles are re-rasterized during a pinch (Android only).
  final bool? enableRenderDuringScale;

  /// Full-page preview scale used while high-res tiles load (Android only).
  final double? thumbnailRatio;

  /// The zero-based page displayed when the document is loaded.
  final int? defaultPage;

  /// How each page is scaled to the viewport.
  final FitPolicy? fitPolicy;

  /// How a document shorter than the viewport is placed inside it.
  final PageAlignment? pageAlignment;

  /// Whether tapping a link reports it instead of opening it.
  final bool? preventLinkNavigation;

  /// The background color drawn behind the document.
  final Color? backgroundColor;

  /// Maximum zoom level.
  final double? maxZoom;

  /// Minimum zoom level.
  final double? minZoom;

  /// Whether the user may select text in the native viewer.
  final bool? enableTextSelection;

  /// Whether the copy / share actions are offered for selected text.
  final bool? enableCopy;

  /// The marks drawn on top of the pages, the last one uppermost.
  ///
  /// A copy of the list that was given, so that a later change to that one is
  /// seen as a difference.
  final List<PdfAnnotation> annotations;

  /// The titles of the app's own actions, which the selection menu shows after
  /// Copy and Select all, also when [enableCopy] is `false`.
  ///
  /// Choosing one reports its index and title through `PdfViewCallbacks.onSelectionAction`.
  /// An implementation without a selection menu ignores them.
  final List<String> selectionActions;

  /// Serializes settings into the creation-parameter wire format.
  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'enableSwipe': enableSwipe,
      'swipeHorizontal': swipeHorizontal,
      'pageMode': pageMode.name,
      'rtl': rtl,
      'enableDoubleTap': enableDoubleTap,
      'animatePageChanges': animatePageChanges,
      'showScrollIndicators': showScrollIndicators,
      'password': password,
      // Kept for older native builds that only understand nightMode.
      if (nightMode != null) 'nightMode': nightMode,
      'colorMode': colorMode.name,
      'autoSpacing': autoSpacing,
      'spacing': spacing,
      'pageFling': pageFling,
      'pageSnap': pageSnap,
      'enableAntialiasing': enableAntialiasing,
      'useBestQuality': useBestQuality,
      'enableRenderDuringScale': enableRenderDuringScale,
      'thumbnailRatio': thumbnailRatio,
      'defaultPage': defaultPage,
      'fitPolicy': fitPolicy.toString(),
      'pageAlignment': pageAlignment.toString(),
      'preventLinkNavigation': preventLinkNavigation,
      'backgroundColor': backgroundColor?.toARGB32(),
      'maxZoom': maxZoom,
      'minZoom': minZoom,
      'enableTextSelection': enableTextSelection,
      'enableCopy': enableCopy,
      'annotations': _annotationMaps,
      'selectionActions': selectionActions,
    };
  }

  /// [annotation] as it is now. A highlight keeps the list of rects it was given,
  /// which the app may change in place; a copy lets the next settings see that.
  static PdfAnnotation _snapshot(PdfAnnotation annotation) => switch (annotation) {
    PdfHighlight() => PdfHighlight(
      id: annotation.id,
      pageIndex: annotation.pageIndex,
      rects: List<Rect>.unmodifiable(annotation.rects),
      color: annotation.color,
    ),
    _ => annotation,
  };

  List<Object?> get _annotationMaps => <Object?>[
    for (final PdfAnnotation annotation in annotations) annotation.toMap(),
  ];

  /// Returns only the settings that differ between `this` and [newSettings].
  ///
  /// Settings that the native side cannot update in place are deliberately left
  /// out of the diff.
  ///
  /// [backgroundColor] is omitted from the map when the new value is `null`
  /// (clearing back to null at runtime leaves the last color on screen).
  Map<String, dynamic> updatesMap(PdfViewSettings newSettings) {
    final Map<String, dynamic> updates = <String, dynamic>{};
    if (enableSwipe != newSettings.enableSwipe) {
      updates['enableSwipe'] = newSettings.enableSwipe;
    }
    if (colorMode != newSettings.colorMode) {
      updates['colorMode'] = newSettings.colorMode.name;
    }
    if (pageMode != newSettings.pageMode) {
      updates['pageMode'] = newSettings.pageMode.name;
    }
    if (rtl != newSettings.rtl) {
      updates['rtl'] = newSettings.rtl;
    }
    if (enableDoubleTap != newSettings.enableDoubleTap) {
      updates['enableDoubleTap'] = newSettings.enableDoubleTap;
    }
    if (animatePageChanges != newSettings.animatePageChanges) {
      updates['animatePageChanges'] = newSettings.animatePageChanges;
    }
    if (pageFling != newSettings.pageFling) {
      updates['pageFling'] = newSettings.pageFling;
    }
    if (pageSnap != newSettings.pageSnap) {
      updates['pageSnap'] = newSettings.pageSnap;
    }
    if (preventLinkNavigation != newSettings.preventLinkNavigation) {
      updates['preventLinkNavigation'] = newSettings.preventLinkNavigation;
    }
    if (pageAlignment != newSettings.pageAlignment) {
      updates['pageAlignment'] = newSettings.pageAlignment.toString();
    }
    if (password != newSettings.password) {
      updates['password'] = newSettings.password;
    }
    if (maxZoom != newSettings.maxZoom) {
      updates['maxZoom'] = newSettings.maxZoom;
    }
    if (minZoom != newSettings.minZoom) {
      updates['minZoom'] = newSettings.minZoom;
    }
    if (backgroundColor != newSettings.backgroundColor) {
      final Color? bg = newSettings.backgroundColor;
      if (bg != null) {
        updates['backgroundColor'] = bg.toARGB32();
      }
      // Present-with-null is omitted; natives keep the previous color.
    }
    if (enableTextSelection != newSettings.enableTextSelection) {
      updates['enableTextSelection'] = newSettings.enableTextSelection;
    }
    if (enableCopy != newSettings.enableCopy) {
      updates['enableCopy'] = newSettings.enableCopy;
    }
    if (!listEquals(annotations, newSettings.annotations)) {
      updates['annotations'] = newSettings._annotationMaps;
    }
    if (!listEquals(selectionActions, newSettings.selectionActions)) {
      updates['selectionActions'] = newSettings.selectionActions;
    }
    return updates;
  }
}
