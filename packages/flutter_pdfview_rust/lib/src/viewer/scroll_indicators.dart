import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'viewport_model.dart';

/// Where the scroll bars are drawn and what dragging them does.
class ScrollIndicators {
  /// Measures the indicators for the current state of [viewport].
  ///
  /// As on iOS there are none while one page is shown at a time.
  ScrollIndicators(ViewportModel viewport) {
    final Offset max = viewport.maxOffset;
    if (viewport.layout?.paged ?? true) return;
    final Rect view = Offset.zero & viewport.size;
    if (max.dy > 0) {
      final double length = _thumbLength(view.height, viewport.contentSize.height);
      _verticalTravel = view.height - length;
      vertical = Rect.fromLTWH(
        view.right - _thickness - _margin,
        _verticalTravel * viewport.offset.dy / max.dy,
        _thickness,
        length,
      );
    }
    if (max.dx > 0) {
      final double length = _thumbLength(view.width, viewport.contentSize.width);
      _horizontalTravel = view.width - length;
      horizontal = Rect.fromLTWH(
        _horizontalTravel * viewport.offset.dx / max.dx,
        view.bottom - _thickness - _margin,
        length,
        _thickness,
      );
    }
    _max = max;
  }

  static const double _thickness = 6;
  static const double _margin = 2;

  /// The vertical thumb, if the document is taller than the viewport.
  Rect? vertical;

  /// The horizontal thumb, if the document is wider than the viewport.
  Rect? horizontal;

  double _verticalTravel = 0;
  double _horizontalTravel = 0;
  Offset _max = Offset.zero;

  static double _thumbLength(double view, double content) =>
      math.min(view, math.max(32, view * view / content));

  /// Whether [position] can grab the vertical thumb. The target is wider than
  /// what is drawn.
  bool hitsVertical(Offset position) => vertical?.inflate(5).contains(position) ?? false;

  /// Whether [position] can grab the horizontal thumb.
  bool hitsHorizontal(Offset position) => horizontal?.inflate(5).contains(position) ?? false;

  /// The change in scroll offset for dragging a thumb by [delta].
  Offset scrollDelta(Offset delta, {required bool vertical}) {
    if (vertical) {
      return _verticalTravel <= 0 ? Offset.zero : Offset(0, delta.dy * _max.dy / _verticalTravel);
    }
    return _horizontalTravel <= 0 ? Offset.zero : Offset(delta.dx * _max.dx / _horizontalTravel, 0);
  }
}
