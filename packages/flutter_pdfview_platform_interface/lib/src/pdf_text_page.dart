import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';

final RegExp _wordCharacter = RegExp(r'[\p{L}\p{N}\p{M}_]', unicode: true);

/// The text of one page and where each character is.
///
/// Places are in PDF points from the top left corner of the page as it is shown,
/// with y growing downwards, like those `onPageTap` reports.
@immutable
final class PdfTextPage {
  /// Creates a page's text.
  const PdfTextPage({required this.text, required this.boxes});

  /// Creates a page's text from the [edges] of its boxes: left, top, right and
  /// bottom of each in turn.
  ///
  /// This is the compact form to send between isolates and over a method channel.
  /// Throws a [FormatException] unless there are four edges for every UTF-16 code
  /// unit of [text].
  factory PdfTextPage.packed({required String text, required Float32List edges}) {
    if (edges.length != text.length * 4) {
      throw FormatException('${edges.length} edges for ${text.length} code units');
    }
    return PdfTextPage(text: text, boxes: _PackedBoxes(edges));
  }

  /// The text, in the order the document stores it. Lines end in `\n`.
  final String text;

  /// One box per UTF-16 code unit of [text], so `boxes.length == text.length`.
  ///
  /// Characters that draw nothing, such as line ends, have an empty box, and so
  /// have those the engine cannot place. Each half of a surrogate pair has the box
  /// of the whole character.
  final List<Rect> boxes;

  /// Where the characters from [start] up to [end] are, one rectangle per line.
  ///
  /// They fit `PdfHighlight.rects`. Characters outside the text are ignored.
  List<Rect> rectsOf(int start, int end) {
    final List<Rect> lines = <Rect>[];
    Rect? line;
    Rect last = Rect.zero;
    bool downwards = false;
    bool lineEnded = false;
    final int stop = math.min(end, boxes.length);
    for (int i = math.max(0, start); i < stop; i++) {
      final Rect box = boxes[i];
      if (box.isEmpty) {
        lineEnded = lineEnded || text[i] == '\n';
        continue;
      }
      if (line == null) {
        line = box;
      } else {
        final bool beside = !downwards && _isBeside(line, box);
        if (!lineEnded && (beside || _isBeside(_transpose(last), _transpose(box)))) {
          downwards = !beside;
          line = line.expandToInclude(box);
        } else {
          lines.add(line);
          line = box;
          downwards = false;
        }
      }
      last = box;
      lineEnded = false;
    }
    if (line != null) lines.add(line);
    return lines;
  }

  static bool _isBeside(Rect line, Rect box) {
    final double height = math.min(line.height, box.height);
    final double overlap = math.min(line.bottom, box.bottom) - math.max(line.top, box.top);
    final double gap = math.max(box.left - line.right, line.left - box.right);
    return overlap > height / 2 && gap < height * 2;
  }

  static Rect _transpose(Rect rect) => Rect.fromLTRB(rect.top, rect.left, rect.bottom, rect.right);

  /// The index in [text] of the character at [position], or null when there is none
  /// within [slop] points.
  int? characterAt(Offset position, {double slop = 1}) {
    int? nearest;
    double nearestDistance = slop;
    for (int i = 0; i < boxes.length; i++) {
      final Rect box = boxes[i];
      if (box.isEmpty) continue;
      if (box.contains(position)) return i;
      final double distance = math.max(
        math.max(box.left - position.dx, position.dx - box.right),
        math.max(box.top - position.dy, position.dy - box.bottom),
      );
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearest = i;
      }
    }
    return nearest;
  }

  /// The range in [text] of the word at [position], or null when there is no
  /// character within [slop] points.
  ///
  /// A word is a run of letters and digits; any other character is on its own.
  /// Chinese, Japanese and Thai do not mark where words end, so there the range is
  /// the whole run.
  ({int start, int end})? wordAt(Offset position, {double slop = 1}) {
    final int? character = characterAt(position, slop: slop);
    if (character == null) return null;
    final int first = _characterStart(character);
    if (!_isInWord(first)) return (start: first, end: _characterEnd(first));
    int start = first;
    while (start > 0 && _isInWord(_characterStart(start - 1))) {
      start = _characterStart(start - 1);
    }
    int end = _characterEnd(first);
    while (end < text.length && _isInWord(end)) {
      end = _characterEnd(end);
    }
    return (start: start, end: end);
  }

  bool _isInWord(int index) {
    final String character = text.substring(index, _characterEnd(index));
    if (_wordCharacter.hasMatch(character)) return true;
    // An apostrophe belongs to the word when letters surround it.
    return (character == "'" || character == '\u{2019}') &&
        index > 0 &&
        index + 1 < text.length &&
        _wordCharacter.hasMatch(text[index - 1]) &&
        _wordCharacter.hasMatch(text[index + 1]);
  }

  bool _isTrailSurrogate(int index) =>
      index > 0 && index < text.length && (text.codeUnitAt(index) & 0xFC00) == 0xDC00;

  int _characterStart(int index) => _isTrailSurrogate(index) ? index - 1 : index;

  int _characterEnd(int index) => _isTrailSurrogate(index + 1) ? index + 2 : index + 1;
}

/// Boxes in 16 bytes each, a third of what a list of rectangles takes.
class _PackedBoxes extends ListBase<Rect> {
  _PackedBoxes(this._edges);

  final Float32List _edges;

  @override
  int get length => _edges.length ~/ 4;

  @override
  set length(int value) => throw UnsupportedError('The boxes of a page cannot change.');

  @override
  Rect operator [](int index) {
    final int at = index * 4;
    return Rect.fromLTRB(_edges[at], _edges[at + 1], _edges[at + 2], _edges[at + 3]);
  }

  @override
  void operator []=(int index, Rect value) =>
      throw UnsupportedError('The boxes of a page cannot change.');
}

/// Implemented by a `PdfPlatformDocument` that can read the text of its pages.
///
/// It is separate from that class, so that implementations written before it
/// keep working. A document that does not implement it has no text support.
abstract interface class PdfTextPlatformDocument {
  /// Reads the text of the page at the zero-based [pageIndex] without blocking the
  /// UI thread.
  ///
  /// Fails with a `PdfDocumentException` when the document is closed or the page
  /// does not exist, and with an [UnsupportedError] when the engine turns out not
  /// to read text.
  Future<PdfTextPage> pageText(int pageIndex);
}

/// A place on a page.
@immutable
final class PdfPagePosition {
  /// Creates a position.
  const PdfPagePosition({required this.pageIndex, required this.position});

  /// The zero-based page.
  final int pageIndex;

  /// The place in PDF points from the top left corner of the page as it is shown,
  /// with y growing downwards.
  final Offset position;

  @override
  bool operator ==(Object other) =>
      other is PdfPagePosition && other.pageIndex == pageIndex && other.position == position;

  @override
  int get hashCode => Object.hash(pageIndex, position);

  @override
  String toString() => 'PdfPagePosition(pageIndex: $pageIndex, position: $position)';
}

/// Implemented by a `PdfViewPlatformController` that can convert between places on
/// the screen and on a page.
///
/// It is separate from that class, so that implementations written before it
/// keep working.
///
/// Offsets are logical pixels from the top left corner of the viewer. Both methods
/// throw an [UnsupportedError] where the engine cannot convert.
abstract interface class PdfCoordinatesPlatformController {
  /// Returns the place on a page that is shown at [offset], or null between and
  /// outside pages.
  Future<PdfPagePosition?> viewToPage(Offset offset);

  /// Returns where [position] is in the viewer, also when it is scrolled out of
  /// view. Null when the document that is shown has no such page.
  Future<Offset?> pageToView(PdfPagePosition position);
}
