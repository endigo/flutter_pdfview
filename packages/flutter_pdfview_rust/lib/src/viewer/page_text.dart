import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../engine/engine.dart';

final RegExp _wordCharacter = RegExp(r'[\p{L}\p{N}\p{M}_]', unicode: true);

/// How far from a word, in points, it can still be selected.
const double wordSlop = 3;

/// Hit testing and geometry on the text of one page.
extension PageTextGeometry on PdfPageText {
  /// The character whose box is within [slop] points of [point], if any.
  int? characterAt(Offset point, {double slop = 1}) {
    for (int i = 0; i < boxes.length; i++) {
      final Rect box = boxes[i];
      if (!box.isEmpty && box.inflate(slop).contains(point)) return i;
    }
    return null;
  }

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
    return rightHalf != _isRightToLeft(nearest) ? _after(nearest) : _before(nearest);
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

  bool _isTrailSurrogate(int index) =>
      index > 0 && index < text.length && (text.codeUnitAt(index) & 0xFC00) == 0xDC00;

  int _before(int index) => _isTrailSurrogate(index) ? index - 1 : index;

  int _after(int index) => _isTrailSurrogate(index + 1) ? index + 2 : index + 1;

  /// The word around the character at [index], or that character alone.
  ({int start, int end}) wordAt(int index) {
    final int first = _before(index);
    if (!_isWord(first)) return (start: first, end: _after(first));
    int start = first;
    while (start > 0 && _isWord(_before(start - 1))) {
      start = _before(start - 1);
    }
    int end = _after(first);
    while (end < text.length && _isWord(end)) {
      end = _after(end);
    }
    return (start: start, end: end);
  }

  bool _isWord(int index) {
    final String character = text.substring(index, _after(index));
    if (_wordCharacter.hasMatch(character)) return true;
    // An apostrophe belongs to the word when letters surround it.
    return (character == "'" || character == '\u{2019}') &&
        index > 0 &&
        index + 1 < text.length &&
        _wordCharacter.hasMatch(text[index - 1]) &&
        _wordCharacter.hasMatch(text[index + 1]);
  }

  /// One rectangle per line covered by the characters [start]..[end].
  List<Rect> lineRects(int start, int end) {
    final List<Rect> lines = <Rect>[];
    Rect? line;
    final int stop = math.min(end, boxes.length);
    for (int i = math.max(0, start); i < stop; i++) {
      final Rect box = boxes[i];
      if (box.isEmpty) continue;
      if (line == null) {
        line = box;
        continue;
      }
      final double height = math.min(line.height, box.height);
      final double overlap = math.min(line.bottom, box.bottom) - math.max(line.top, box.top);
      final double gap = math.max(box.left - line.right, line.left - box.right);
      if (overlap > height / 2 && gap < height * 2) {
        line = line.expandToInclude(box);
      } else {
        lines.add(line);
        line = box;
      }
    }
    if (line != null) lines.add(line);
    return lines;
  }
}
