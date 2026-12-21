import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter/foundation.dart';

/// A mark the viewer draws on top of a page: a [PdfHighlight] or a [PdfMarker].
///
/// Marks belong to the app. They are not written into the document, and the
/// color mode of the pages does not change their colors.
///
/// Places are in PDF points from the top left corner of the page as it is shown,
/// with y growing downwards, like those `onPageTap` reports.
@immutable
abstract final class PdfAnnotation {
  const PdfAnnotation._({required this.id, required this.pageIndex, required this.color});

  /// Builds a mark from what [toMap] returned, also after a trip through JSON.
  ///
  /// Throws a [FormatException] when [map] does not describe one.
  factory PdfAnnotation.fromMap(Map<Object?, Object?> map) {
    if (map case {
      'id': final String id,
      'page': final int pageIndex,
      'color': final int color,
    } when pageIndex >= 0) {
      switch (map) {
        case {'type': 'highlight', 'rects': final List<Object?> rects}:
          return PdfHighlight(
            id: id,
            pageIndex: pageIndex,
            rects: <Rect>[for (final Object? rect in rects) _rectFrom(rect)],
            color: Color(color),
          );
        case {'type': 'marker', 'x': final num x, 'y': final num y, 'radius': final num radius}
            when radius > 0:
          return PdfMarker(
            id: id,
            pageIndex: pageIndex,
            position: Offset(x.toDouble(), y.toDouble()),
            color: Color(color),
            radius: radius.toDouble(),
          );
      }
    }
    throw FormatException('Not a PDF annotation', map);
  }

  /// Tells this mark from the others. Use a different one for each mark.
  final String id;

  /// The zero-based page the mark is on.
  final int pageIndex;

  /// The color to draw with, including how transparent it is.
  final Color color;

  /// Whether [position], a place on the same page, is at most [tolerance] points
  /// away from this mark.
  bool contains(Offset position, {double tolerance = 0});

  /// Serializes this mark. The result can be stored as JSON.
  Map<String, Object?> toMap();
}

/// Areas of a page filled with a color, usually the lines of a passage.
final class PdfHighlight extends PdfAnnotation {
  /// Creates a highlight.
  const PdfHighlight({
    required super.id,
    required super.pageIndex,
    required this.rects,
    super.color = const Color(0x66FFEB3B),
  }) : assert(pageIndex >= 0),
       super._();

  /// The areas to fill.
  final List<Rect> rects;

  @override
  bool contains(Offset position, {double tolerance = 0}) =>
      rects.any((Rect rect) => _distance(rect, position) <= tolerance);

  static double _distance(Rect rect, Offset position) {
    final Offset nearest = Offset(
      position.dx.clamp(rect.left, rect.right),
      position.dy.clamp(rect.top, rect.bottom),
    );
    return (position - nearest).distance;
  }

  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'type': 'highlight',
    'id': id,
    'page': pageIndex,
    'color': color.toARGB32(),
    'rects': <Object?>[for (final Rect rect in rects) _rectToList(rect)],
  };

  @override
  bool operator ==(Object other) =>
      other is PdfHighlight &&
      other.id == id &&
      other.pageIndex == pageIndex &&
      other.color == color &&
      listEquals(other.rects, rects);

  @override
  int get hashCode => Object.hash(id, pageIndex, color, Object.hashAll(rects));

  @override
  String toString() => 'PdfHighlight(id: $id, pageIndex: $pageIndex, rects: $rects, color: $color)';
}

/// A dot on a page, with a white edge.
final class PdfMarker extends PdfAnnotation {
  /// Creates a marker.
  const PdfMarker({
    required super.id,
    required super.pageIndex,
    required this.position,
    super.color = const Color(0xFFE53935),
    this.radius = 8,
  }) : assert(pageIndex >= 0),
       assert(radius > 0),
       super._();

  /// The middle of the dot.
  final Offset position;

  /// How large the dot is, in PDF points. It grows and shrinks with the page.
  final double radius;

  @override
  bool contains(Offset position, {double tolerance = 0}) =>
      (position - this.position).distance <= radius + tolerance;

  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'type': 'marker',
    'id': id,
    'page': pageIndex,
    'color': color.toARGB32(),
    'x': position.dx,
    'y': position.dy,
    'radius': radius,
  };

  @override
  bool operator ==(Object other) =>
      other is PdfMarker &&
      other.id == id &&
      other.pageIndex == pageIndex &&
      other.color == color &&
      other.position == position &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(id, pageIndex, color, position, radius);

  @override
  String toString() =>
      'PdfMarker(id: $id, pageIndex: $pageIndex, position: $position, color: $color, '
      'radius: $radius)';
}

/// Where selected text is on one page.
@immutable
class PdfTextArea {
  /// Creates an area.
  const PdfTextArea({required this.pageIndex, required this.rects});

  /// Builds the areas in the method-channel representation [areas].
  static List<PdfTextArea> listFrom(Object? areas) {
    if (areas is! List<Object?>) return const <PdfTextArea>[];
    return List<PdfTextArea>.unmodifiable(<PdfTextArea>[
      for (final Object? area in areas)
        if (area case {'page': final int page, 'rects': final List<Object?> rects})
          PdfTextArea(
            pageIndex: page,
            rects: <Rect>[for (final Object? rect in rects) _rectFrom(rect)],
          ),
    ]);
  }

  /// The zero-based page.
  final int pageIndex;

  /// The selected lines, in PDF points from the top left corner of the page as
  /// it is shown. They fit [PdfHighlight.rects].
  final List<Rect> rects;

  @override
  bool operator ==(Object other) =>
      other is PdfTextArea && other.pageIndex == pageIndex && listEquals(other.rects, rects);

  @override
  int get hashCode => Object.hash(pageIndex, Object.hashAll(rects));

  @override
  String toString() => 'PdfTextArea(pageIndex: $pageIndex, rects: $rects)';
}

/// Implemented by a `PdfViewPlatformController` that can tell where the selected
/// text is.
///
/// It is separate from that class, so that implementations written before it
/// keep working.
abstract interface class PdfSelectionPlatformController {
  /// Returns where the selected text is, one entry for each page it is on.
  ///
  /// The list is empty when nothing is selected. Throws an [UnsupportedError]
  /// where there is no text layer.
  Future<List<PdfTextArea>> getSelectedTextAreas();
}

/// Signature for the callback that is invoked when the user taps a mark.
typedef AnnotationTapCallback = void Function(PdfAnnotation annotation);

List<double> _rectToList(Rect rect) => <double>[rect.left, rect.top, rect.right, rect.bottom];

Rect _rectFrom(Object? rect) => switch (rect) {
  [final num left, final num top, final num right, final num bottom] => Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    right.toDouble(),
    bottom.toDouble(),
  ),
  _ => throw FormatException('Not a rectangle', rect),
};
