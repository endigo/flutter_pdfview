import 'dart:io';

int _nextDownloadId = 0;

/// An in-flight temporary-file download that can be aborted via [cancel].
final class PdfDownload {
  PdfDownload._(this.path, this._cancel);

  /// Resolves to the path of the downloaded file, or to null when the server
  /// answers that the document has not changed (304).
  final Future<String?> path;

  final void Function() _cancel;

  /// Aborts the download if it is still running.
  void cancel() => _cancel();
}

/// A response with another status than 2xx or 304.
final class _HttpStatusException extends HttpException {
  _HttpStatusException(this.statusCode, Uri uri)
    : super('HTTP $statusCode while downloading the PDF', uri: uri);

  final int statusCode;
}

/// The status the server refused a download with, or null if [error] is something else.
int? httpStatusOf(Object error) => error is _HttpStatusException ? error.statusCode : null;

/// Starts downloading [url] to a new file, in [directory] or a temporary folder.
///
/// Throws an [HttpException] for a non-2xx response; partial files are removed
/// on failure or cancellation.
PdfDownload startDownloadToTemporaryFile(
  Uri url, {
  Map<String, String>? headers,
  void Function(int received, int? total)? onProgress,
  void Function(Uri servedBy, String? Function(String name) header)? onHeaders,
  String? directory,
  Duration connectionTimeout = const Duration(seconds: 30),
  Duration? idleTimeout,
}) {
  final HttpClient client = HttpClient()..connectionTimeout = connectionTimeout;
  bool cancelled = false;
  final Future<String?> future = _download(
    client,
    url,
    headers: headers,
    onProgress: onProgress,
    onHeaders: onHeaders,
    directory: directory ?? '${Directory.systemTemp.path}/flutter_pdfview',
    idleTimeout: idleTimeout,
    isCancelled: () => cancelled,
  );
  return PdfDownload._(future, () {
    cancelled = true;
    client.close(force: true);
  });
}

Future<String?> _download(
  HttpClient client,
  Uri url, {
  Map<String, String>? headers,
  required void Function(int, int?)? onProgress,
  required void Function(Uri servedBy, String? Function(String name) header)? onHeaders,
  required String directory,
  required Duration? idleTimeout,
  required bool Function() isCancelled,
}) async {
  await Directory(directory).create(recursive: true);
  final int id = _nextDownloadId++;
  final File file = File(
    '$directory/download_${DateTime.now().microsecondsSinceEpoch}_${id}_${url.hashCode.toUnsigned(32)}.pdf',
  );
  try {
    final HttpClientRequest request = await client.getUrl(url);
    headers?.forEach(request.headers.set);
    final Future<HttpClientResponse> answer = request.close();
    final HttpClientResponse response = await (idleTimeout == null
        ? answer
        : answer.timeout(idleTimeout));
    final int status = response.statusCode;
    if (status != HttpStatus.notModified && (status < 200 || status >= 300)) {
      throw _HttpStatusException(status, url);
    }
    final Uri servedBy = response.redirects.fold(
      url,
      (Uri from, RedirectInfo redirect) => from.resolveUri(redirect.location),
    );
    onHeaders?.call(servedBy, (String name) => response.headers[name]?.join(','));
    if (status == HttpStatus.notModified) {
      return null;
    }
    final int? total =
        response.contentLength > 0 &&
            response.compressionState != HttpClientResponseCompressionState.decompressed
        ? response.contentLength
        : null;
    Stream<List<int>> data = idleTimeout == null ? response : response.timeout(idleTimeout);
    if (onProgress != null) {
      int received = 0;
      data = data.map((List<int> chunk) {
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
  } on _HttpStatusException {
    client.close(force: true);
    rethrow;
  } catch (_) {
    client.close(force: true);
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

/// Deletes the file at [path] if it exists. Throws if that fails.
Future<void> deleteFile(String path) async {
  try {
    await File(path).delete();
  } on PathNotFoundException {
    // Already gone.
  }
}

/// Whether the temporary download is still available.
Future<bool> downloadedFileExists(String path) async => File(path).exists();

/// Whether the file is a PDF, unlike the sign-in page of a public Wi-Fi.
///
/// Readers accept other bytes before the header, within the first 1024.
Future<bool> isPdfFile(String path) async {
  final RandomAccessFile file;
  try {
    file = await File(path).open();
  } on FileSystemException {
    return false;
  }
  try {
    final String start = String.fromCharCodes(await file.read(1024));
    final int header = start.indexOf(RegExp(r'%PDF-\d'));
    return header >= 0 && !start.substring(0, header).contains('<');
  } finally {
    await file.close();
  }
}
