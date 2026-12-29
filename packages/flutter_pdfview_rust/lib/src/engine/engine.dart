import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfFont, PdfFonts, PdfOutlineEntry, PdfScript, PdfTextPage;

export 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfTextPage;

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

/// An engine that can own a viewer's private download through password retries.
abstract interface class PdfBufferEngine implements PdfEngine {
  /// Takes ownership of the bytes. The caller must not access them again.
  PdfFileSnapshot snapshotBytes(Uint8List bytes);
}

/// Native engines can read a path without staging the document in Dart.
abstract interface class PdfFileEngine implements PdfEngine {
  /// Reads a private snapshot for one or more password attempts.
  Future<PdfFileSnapshot> snapshotFile(String path);

  /// Opens a file or a supported local URI.
  Future<PdfEngineDocument> openFile(String path, {String? password});
}

/// A private copy, independent of the original path.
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
  Future<PdfTextPage> pageText(int pageIndex);

  /// The links on the page at [pageIndex].
  Future<List<PdfPageLink>> pageLinks(int pageIndex);

  /// The outline, empty when the document has none.
  Future<List<PdfOutlineEntry>> outline();

  /// Releases the document. Idempotent.
  Future<void> close();
}

/// A document with disposable render state outside the Flutter image cache.
abstract interface class PdfRenderCache implements PdfEngineDocument {
  /// Asks the renderer to release its cached images, commands and fonts.
  Future<void> trimMemory();
}

/// A document that postpones idle work while the viewer paints cached tiles.
abstract interface class PdfViewActivity {
  /// Restarts the quiet period, even when no new renders are needed.
  void deferIdleWork();
}

/// A document that can draw with fonts that the app supplies.
///
/// Scripts are bits: `1 << index` of a [PdfScript].
abstract interface class PdfFontDocument implements PdfEngineDocument {
  /// The scripts that it needs one of the supplied fonts for.
  int get missingFonts;

  /// Makes [font] available for [scripts] to every document of the engine.
  Future<void> addFont(Uint8List font, int scripts);

  /// Draws with the fonts added since, and updates [missingFonts].
  Future<void> refreshFonts();
}

/// A document that is still downloading, whose pages become available one by one.
///
/// It notifies when a page did, when [pageSizes] changed, and when it is
/// complete or failed.
abstract interface class PdfGrowingDocument implements PdfEngineDocument, Listenable {
  /// Whether the page at [pageIndex] can be drawn now.
  bool isAvailable(int pageIndex);

  /// Asks for the pages from [first] to [last], instead of those asked for before.
  void request(int first, int last);

  /// The pages that have another size or look different since the last call.
  Set<int> takeChangedPages();

  /// The document with all of its pages, or null while it downloads.
  PdfEngineDocument? get whole;

  /// The path of the complete file, or null while it downloads.
  String? get filePath;

  /// Why the complete file could not be opened.
  String? get failure;
}

/// The scripts, as in [PdfFontDocument], that the app registered fonts for.
int get offeredFonts => PdfFonts.registered.fold(0, (int bits, PdfFont font) => bits | font.bits);

/// The scripts of a font as bits.
extension PdfFontBits on PdfFont {
  /// See [PdfFontDocument].
  int get bits => scripts.fold(0, (int bits, PdfScript script) => bits | script.bit);
}

/// A script as a bit.
extension PdfScriptBit on PdfScript {
  /// See [PdfFontDocument].
  int get bit => 1 << index;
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
    this.background = false,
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

  /// Whether this speculative draw can wait behind other requests.
  final bool background;

  /// Multiplied with every pixel, as in `PdfColorMode.sepia`.
  final Color? tint;
}

/// A render in progress.
abstract interface class PdfRenderTask {
  /// `width * height * 4` bytes of premultiplied RGBA, or null when cancelled.
  Future<Uint8List?> get pixels;

  /// Gives a queued background render the priority of a visible page.
  void promote();

  /// Drops the render if it has not started yet. Safe to call at any time.
  void cancel();
}

/// A render that can lend its buffer to a single image decoder.
abstract interface class PdfUploadTask implements PdfRenderTask {
  /// Use instead of [pixels]. The view is valid only until [releasePixels].
  Future<Uint8List?> takePixels();

  /// Called once the decoder has finished, including on cancellation or error.
  void releasePixels();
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
