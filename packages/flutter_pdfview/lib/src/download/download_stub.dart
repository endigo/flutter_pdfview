/// Downloads [url] to a new temporary file and returns its path.
///
/// Unavailable without `dart:io`: PDFView has no native viewer there either.
Future<String> downloadToTemporaryFile(Uri url, {Map<String, String>? headers}) {
  return Future<String>.error(
    UnsupportedError('PdfSource.network is not supported on this platform.'),
  );
}

/// Deletes a file returned by [downloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async {}
