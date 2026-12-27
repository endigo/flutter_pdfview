import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfPartialFile;

/// An in-flight temporary-file download that can be aborted via [cancel].
final class PdfDownload {
  PdfDownload._(this.path);

  /// Resolves to the downloaded temporary file path.
  final Future<String?> path;

  /// Aborts the download if it is still running.
  void cancel() {}
}

/// Starts downloading [url] to a new temporary file.
///
/// Unavailable without `dart:io` or a browser.
PdfDownload startDownloadToTemporaryFile(
  Uri url, {
  Map<String, String>? headers,
  void Function(int received, int? total)? onProgress,
  void Function(Uri servedBy, String? Function(String name) header)? onHeaders,
  void Function(PdfPartialFile file)? onPartial,
  String? directory,
  Duration? connectionTimeout,
  Duration? idleTimeout,
}) {
  return PdfDownload._(
    Future<String>.error(UnsupportedError('PdfSource.network is not supported on this platform.')),
  );
}

/// Deletes a file returned by [startDownloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async {}

/// Whether the temporary download is still available.
Future<bool> downloadedFileExists(String path) async => true;

/// Deletes the file at [path] if it exists. Throws if that fails.
Future<void> deleteFile(String path) async {}

/// The status the server refused a download with, or null if [error] is something else.
int? httpStatusOf(Object error) => null;

/// Whether the file starts like a PDF.
Future<bool> isPdfFile(String path) async => true;
