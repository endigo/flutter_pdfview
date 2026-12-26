import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../engine/engine.dart';

/// How far from a word, in points, it can still be selected.
const double wordSlop = 3;

/// Where a caret goes in the text of one page.
extension PageTextCaret on PdfTextPage {
  /// The position between two characters nearest to [point].
  int caretAt(Offset point) {
    int? nearest;
    double nearestDistance = double.infinity;
    for (int i = 0; i < boxes.length; i++) {
      final Rect box = boxes[i];
      if (box.isEmpty) continue;
      final double dx = math.max(0, math.max(box.left - point.dx, point.dx - box.right));
      final double dy = math.max(0, math.max(box.top - point.dy, point.dy - box.bottom));
      // Past the end of a line the caret belongs on that line, not on a longer
      // neighbor, so vertical distance weighs far more.
      final double distance = dx + dy * 20;
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearest = i;
      }
    }
    if (nearest == null) return 0;
    final bool rightHalf = point.dx > boxes[nearest].center.dx;
    return rightHalf != _isRightToLeft(nearest) ? _after(nearest) : nearest;
  }

  /// The line a caret at [offset] draws: at the start of the text after it, or
  /// at the end of the text before it. Null on a page without text.
  ({Offset top, Offset bottom})? caretLine(int offset, {required bool atStart}) {
    int? before;
    int? after;
    for (int i = 0; i < boxes.length; i++) {
      if (boxes[i].isEmpty) continue;
      if (i < offset) {
        before = i;
      } else {
        after = i;
        break;
      }
    }
    final int? index = atStart ? after ?? before : before ?? after;
    if (index == null) return null;
    final bool leading = index == after;
    final Rect box = boxes[index];
    final double x = leading != _isRightToLeft(index) ? box.left : box.right;
    return (top: Offset(x, box.top), bottom: Offset(x, box.bottom));
  }

  bool _isRightToLeft(int index) {
    final Rect box = boxes[index];
    bool sameLine(Rect other) =>
        !other.isEmpty && other != box && other.top < box.bottom && other.bottom > box.top;
    if (index + 1 < boxes.length && sameLine(boxes[index + 1])) {
      return boxes[index + 1].center.dx < box.center.dx;
    }
    if (index > 0 && sameLine(boxes[index - 1])) {
      return boxes[index - 1].center.dx > box.center.dx;
    }
    return false;
  }

  int _after(int index) {
    final int next = index + 1;
    final bool splitsPair = next < text.length && (text.codeUnitAt(next) & 0xFC00) == 0xDC00;
    return splitsPair ? next + 1 : next;
  }
}
