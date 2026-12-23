import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfOutlineEntry;

/// Opens PDF documents. The viewer only talks to the engine through this file.
///
/// All page geometry is in PDF points (1/72 inch) after page rotation, with
/// the origin at the top left of the page's crop box and y growing downwards.
abstract interface class PdfEngine {
  /// Opens the document in [bytes].
  ///
  /// Throws a [PdfEngineException] when it cannot be opened.
  Future<PdfEngineDocument> open(Uint8List bytes, {String? password});
}

/// Native engines can read a path without staging the document in Dart.
abstract interface class PdfFileEngine implements PdfEngine {
  /// Reads a private snapshot for one or more password attempts.
  Future<PdfFileSnapshot> snapshotFile(String path);

  /// Opens a file or a supported local URI.
  Future<PdfEngineDocument> openFile(String path, {String? password});
}

/// A private native copy, independent of the original path.
abstract interface class PdfFileSnapshot {
  /// Tries a password without reading the source again.
  Future<PdfEngineDocument> open({String? password});

  /// Releases the snapshot. Open documents remain usable.
  Future<void> close();
}

/// An open document.
///
/// Every method completes with a [PdfEngineException] after [close].
abstract interface class PdfEngineDocument {
  /// The size of every page, in points.
  List<Size> get pageSizes;

  /// Starts rendering part of a page without blocking the UI thread.
  PdfRenderTask render(PdfRenderRequest request);

  /// The text of the page at [pageIndex], with one box per character.
  Future<PdfPageText> pageText(int pageIndex);

  /// The links on the page at [pageIndex].
  Future<List<PdfPageLink>> pageLinks(int pageIndex);

  /// The outline, empty when the document has none.
  Future<List<PdfOutlineEntry>> outline();

  /// Releases the document. Idempotent.
  Future<void> close();
}

/// A region of a page to draw.
///
/// The page is scaled by [scale] device pixels per point; the region is then
/// [width] by [height] device pixels starting at ([x], [y]). Pixels outside
/// the page are the page background.
final class PdfRenderRequest {
  /// Creates a render request.
  const PdfRenderRequest({
    required this.pageIndex,
    required this.scale,
    required this.width,
    required this.height,
    this.x = 0,
    this.y = 0,
    this.dark = false,
    this.tint,
  });

  /// Zero-based page index.
  final int pageIndex;

  /// Device pixels per point.
  final double scale;

  /// Left edge of the region, in device pixels.
  final int x;

  /// Top edge of the region, in device pixels.
  final int y;

  /// Width of the region, in device pixels.
  final int width;

  /// Height of the region, in device pixels.
  final int height;

  /// Whether to invert luminance and keep hue, as in `PdfColorMode.dark`.
  final bool dark;

  /// Multiplied with every pixel, as in `PdfColorMode.sepia`.
  final Color? tint;
}

/// A render in progress.
abstract interface class PdfRenderTask {
  /// `width * height * 4` bytes of premultiplied RGBA, or null when cancelled.
  Future<Uint8List?> get pixels;

  /// Drops the render if it has not started yet. Safe to call at any time.
  void cancel();
}

/// The text of one page, in reading order as stored in the document.
final class PdfPageText {
  /// Creates a page's text.
  const PdfPageText(this.text, this.boxes);

  /// The page's text. Lines end in `\n`.
  final String text;

  /// One box per UTF-16 code unit of [text], so `boxes.length == text.length`.
  ///
  /// Code units that draw nothing (inserted spaces, newlines) have an empty
  /// box, and each half of a surrogate pair has the box of the whole glyph.
  final List<Rect> boxes;
}

/// A link on a page: exactly one of [uri] and [pageIndex] is set.
final class PdfPageLink {
  /// Creates a link.
  const PdfPageLink({required this.rect, this.uri, this.pageIndex, this.target});

  /// The area that reacts to a tap.
  final Rect rect;

  /// The external target.
  final String? uri;

  /// The zero-based target page of an internal link.
  final int? pageIndex;

  /// The point on the target page to scroll to, when the link names one.
  final Offset? target;
}

/// Why the engine failed.
enum PdfEngineError {
  /// The data is not a PDF that can be read.
  invalid,

  /// The document is encrypted and no password was given.
  passwordMissing,

  /// The password does not open the document.
  passwordIncorrect,

  /// The document uses encryption the engine does not support.
  unsupportedEncryption,

  /// The engine library could not be loaded on this platform.
  unavailable,

  /// The document is closed, or a page or region is out of range.
  invalidArgument,

  /// The file cannot be read, or it changed while it was open.
  unreadable,

  /// The engine failed unexpectedly.
  internal,
}

/// A failure reported by the engine.
final class PdfEngineException implements Exception {
  /// Creates an engine exception.
  const PdfEngineException(this.error, [this.message]);

  /// What went wrong.
  final PdfEngineError error;

  /// Details for a developer.
  final String? message;

  @override
  String toString() => 'PdfEngineException(${error.name}${message == null ? '' : ': $message'})';
}
