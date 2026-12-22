import 'dart:typed_data';
import 'dart:ui' show Size;

import 'types.dart';

/// Names a document to open without a viewer.
///
/// Exactly one of [filePath], [assetPath] and [pdfData] is set, with the same
/// meaning as in `PdfViewCreationParams`.
final class PdfDocumentParams {
  /// Creates the parameters of one document.
  const PdfDocumentParams({this.filePath, this.assetPath, this.pdfData, String? password})
    : password = password == '' ? null : password;

  /// The path or URI of a file.
  final String? filePath;

  /// The key of a Flutter asset.
  final String? assetPath;

  /// The bytes of the document.
  final Uint8List? pdfData;

  /// The password, or null when none or an empty one was given.
  final String? password;

  /// The arguments of the method channel's `open`.
  Map<String, Object?> toMap() => <String, Object?>{
    'filePath': filePath,
    'assetPath': assetPath,
    'pdfData': pdfData,
    'password': password,
  };
}

/// A region of a page to draw.
///
/// The page is scaled by [scale] pixels per point; the region is then [width]
/// by [height] pixels starting at ([x], [y]). Pixels outside the page have the
/// color of the paper.
///
/// A region has at most [maxSide] pixels on a side and [maxPixels] in all.
/// Larger ones fail with [PdfDocumentError.invalidArgument]: draw them in parts.
final class PdfPageRenderParams {
  /// Creates a render request.
  const PdfPageRenderParams({
    required this.pageIndex,
    required this.scale,
    required this.width,
    required this.height,
    this.x = 0,
    this.y = 0,
    this.colorMode = PdfColorMode.light,
  });

  /// The longest side of a region, in pixels.
  static const int maxSide = 8192;

  /// The most pixels of a region, 64 MB of them.
  static const int maxPixels = 16 * 1024 * 1024;

  /// Zero-based page index.
  final int pageIndex;

  /// Pixels per point.
  final double scale;

  /// Left edge of the region, in pixels.
  final int x;

  /// Top edge of the region, in pixels.
  final int y;

  /// Width of the region, in pixels.
  final int width;

  /// Height of the region, in pixels.
  final int height;

  /// Never [PdfColorMode.system].
  final PdfColorMode colorMode;

  /// The arguments of the method channel's `render`.
  Map<String, Object?> toMap() => <String, Object?>{
    'pageIndex': pageIndex,
    'scale': scale,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'colorMode': colorMode.name,
  };
}

/// A document opened without a viewer.
///
/// Implementations should extend this class, so that new members do not break
/// them. Every method completes with a [PdfDocumentException] after [close].
abstract class PdfPlatformDocument {
  /// The size of every page in points, as shown: cropped and rotated.
  List<Size> get pageSizes;

  /// Starts drawing a region of a page.
  PdfPlatformRender render(PdfPageRenderParams params);

  /// Releases the document and cancels its renders. Idempotent.
  Future<void> close();
}

/// A render in progress.
abstract class PdfPlatformRender {
  /// `width * height * 4` bytes of premultiplied RGBA, or null when cancelled.
  Future<Uint8List?> get pixels;

  /// Drops the render if it is not finished. Safe to call at any time.
  void cancel();
}

/// Why a document could not be opened or drawn.
enum PdfDocumentError {
  /// The source cannot be read.
  notFound,

  /// The data is not a PDF that can be read.
  invalid,

  /// The document is encrypted and no password was given.
  passwordMissing,

  /// The password does not open the document.
  passwordIncorrect,

  /// The engine of this platform cannot do this.
  unsupported,

  /// The document is closed, or a page or region is out of range.
  invalidArgument,

  /// The engine failed unexpectedly.
  internal,
}

/// A failure to open or draw a document.
final class PdfDocumentException implements Exception {
  /// Creates an exception for [error].
  const PdfDocumentException(this.error, [this.message]);

  /// What went wrong.
  final PdfDocumentError error;

  /// Details for a developer.
  final String? message;

  @override
  String toString() => 'PdfDocumentException(${error.name}${message == null ? '' : ': $message'})';
}
