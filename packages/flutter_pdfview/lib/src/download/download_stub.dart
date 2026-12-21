/// An in-flight temporary-file download that can be aborted via [cancel].
final class PdfDownload {
  PdfDownload._(this.path);

  /// Resolves to the downloaded temporary file path.
  final Future<String> path;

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
  void Function(String?)? onCacheControl,
}) {
  return PdfDownload._(
    Future<String>.error(UnsupportedError('PdfSource.network is not supported on this platform.')),
  );
}

/// Deletes a file returned by [startDownloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async {}

/// Whether the temporary download is still available.
Future<bool> downloadedFileExists(String path) async => true;
