import 'dart:io';

/// Downloads [url] to a new temporary file and returns its path.
///
/// Throws an [HttpException] for a non-2xx response; the partial file is
/// removed on any failure.
Future<String> downloadToTemporaryFile(Uri url, {Map<String, String>? headers}) async {
  final Directory dir = Directory('${Directory.systemTemp.path}/flutter_pdfview');
  await dir.create(recursive: true);
  final File file = File(
    '${dir.path}/download_${DateTime.now().microsecondsSinceEpoch}_${url.hashCode.toUnsigned(32)}.pdf',
  );
  final HttpClient client = HttpClient();
  try {
    final HttpClientRequest request = await client.getUrl(url);
    headers?.forEach(request.headers.set);
    final HttpClientResponse response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // Drain so the connection can close cleanly.
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode} while downloading the PDF', uri: url);
    }
    await response.pipe(file.openWrite());
    return file.path;
  } catch (_) {
    await deleteDownloadedFile(file.path);
    rethrow;
  } finally {
    client.close();
  }
}

/// Deletes a file returned by [downloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // Already gone, or never written.
  }
}
