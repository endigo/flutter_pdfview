import 'dart:io';

int _nextDownloadId = 0;

/// An in-flight temporary-file download that can be aborted via [cancel].
final class PdfDownload {
  PdfDownload._(this.path, this._cancel);

  /// Resolves to the downloaded temporary file path.
  final Future<String> path;

  final void Function() _cancel;

  /// Aborts the download if it is still running.
  void cancel() => _cancel();
}

/// Starts downloading [url] to a new temporary file.
///
/// Throws an [HttpException] for a non-2xx response; partial files are removed
/// on failure or cancellation.
PdfDownload startDownloadToTemporaryFile(
  Uri url, {
  Map<String, String>? headers,
  void Function(int received, int? total)? onProgress,
  void Function(String?)? onCacheControl,
}) {
  final HttpClient client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  bool cancelled = false;
  final Future<String> future = _download(
    client,
    url,
    headers: headers,
    onProgress: onProgress,
    onCacheControl: onCacheControl,
    isCancelled: () => cancelled,
  );
  return PdfDownload._(future, () {
    cancelled = true;
    client.close(force: true);
  });
}

Future<String> _download(
  HttpClient client,
  Uri url, {
  Map<String, String>? headers,
  required void Function(int, int?)? onProgress,
  required void Function(String?)? onCacheControl,
  required bool Function() isCancelled,
}) async {
  final Directory dir = Directory('${Directory.systemTemp.path}/flutter_pdfview');
  await dir.create(recursive: true);
  final int id = _nextDownloadId++;
  final File file = File(
    '${dir.path}/download_${DateTime.now().microsecondsSinceEpoch}_${id}_${url.hashCode.toUnsigned(32)}.pdf',
  );
  try {
    final HttpClientRequest request = await client.getUrl(url);
    headers?.forEach(request.headers.set);
    final HttpClientResponse response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode} while downloading the PDF', uri: url);
    }
    onCacheControl?.call(response.headers[HttpHeaders.cacheControlHeader]?.join(','));
    final int? total =
        response.contentLength > 0 &&
            response.compressionState != HttpClientResponseCompressionState.decompressed
        ? response.contentLength
        : null;
    Stream<List<int>> data = response;
    if (onProgress != null) {
      int received = 0;
      data = response.map((List<int> chunk) {
        received += chunk.length;
        onProgress(received, total);
        return chunk;
      });
    }
    await data.pipe(file.openWrite());
    if (isCancelled()) {
      await deleteDownloadedFile(file.path);
      throw const HttpException('Download cancelled');
    }
    return file.path;
  } catch (_) {
    await deleteDownloadedFile(file.path);
    rethrow;
  } finally {
    client.close();
  }
}

/// Deletes a file returned by [startDownloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // Already gone, or never written.
  }
}

/// Whether the temporary download is still available.
Future<bool> downloadedFileExists(String path) async => File(path).exists();
