import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfPartialFile;

import 'slow_download.dart';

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
/// If it is a slow one, [onPartial] gets the file while it is downloading.
///
/// Throws an [HttpException] for a non-2xx response; partial files are removed
/// on failure or cancellation.
PdfDownload startDownloadToTemporaryFile(
  Uri url, {
  Map<String, String>? headers,
  void Function(int received, int? total)? onProgress,
  void Function(Uri servedBy, String? Function(String name) header)? onHeaders,
  void Function(PdfPartialFile file)? onPartial,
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
    onPartial: onPartial,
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
  required void Function(PdfPartialFile file)? onPartial,
  required String directory,
  required Duration? idleTimeout,
  required bool Function() isCancelled,
}) async {
  Future<T> inTime<T>(Future<T> step) => idleTimeout == null ? step : step.timeout(idleTimeout);
  await Directory(directory).create(recursive: true);
  final int id = _nextDownloadId++;
  final File file = File(
    '$directory/download_${DateTime.now().microsecondsSinceEpoch}_${id}_${url.hashCode.toUnsigned(32)}.pdf',
  );
  try {
    final HttpClientRequest request = await inTime(client.getUrl(url));
    headers?.forEach(request.headers.set);
    final HttpClientResponse response = await inTime(request.close());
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
    final String? version = onPartial == null ? null : _versionOf(response);
    final SlowDownload? slow =
        onPartial == null || total == null || version == null || status != HttpStatus.ok
        ? null
        : SlowDownload(
            total,
            () => onPartial(_PartialFile(client, url, headers, file, total, version)),
          );
    if (onProgress != null || slow != null) {
      int received = 0;
      data = data.map((List<int> chunk) {
        received += chunk.length;
        onProgress?.call(received, total);
        slow?.update(received);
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
    // Also ends requests for parts.
    client.close(force: true);
  }
}

/// What the server calls the version of the document it sent.
String? _versionOf(HttpClientResponse response) {
  String? single(String name) => switch (response.headers[name]) {
    [final String value] => value,
    _ => null,
  };
  return versionOf(
    etag: single(HttpHeaders.etagHeader),
    lastModified: single(HttpHeaders.lastModifiedHeader),
  );
}

/// A download in progress. What has not arrived yet comes from requests of its own.
class _PartialFile implements PdfPartialFile {
  _PartialFile(this._client, this._url, this._headers, this._file, this.length, this._version);

  final HttpClient _client;
  final Uri _url;
  final Map<String, String>? _headers;
  final File _file;
  final String _version;

  static const Duration _patience = Duration(seconds: 30);

  /// Whether the server does not send parts of this document.
  bool _isRefused = false;

  @override
  final int length;

  @override
  Future<Uint8List> read(int start, int end) async {
    if (await _file.length() >= end) {
      final RandomAccessFile file = await _file.open();
      try {
        await file.setPosition(start);
        return await file.read(end - start);
      } finally {
        await file.close();
      }
    }
    if (_isRefused) throw const HttpException('The server does not send parts');
    final HttpClientRequest request = await _client.getUrl(_url).timeout(_patience);
    _headers?.forEach(request.headers.set);
    request.headers
      ..set(HttpHeaders.rangeHeader, 'bytes=$start-${end - 1}')
      ..set(HttpHeaders.acceptEncodingHeader, 'identity');
    final HttpClientResponse response = await request.close().timeout(
      _patience,
      onTimeout: () {
        request.abort();
        throw const HttpException('The server does not answer');
      },
    );
    if (response.statusCode != HttpStatus.partialContent ||
        response.headers.value(HttpHeaders.contentRangeHeader) !=
            'bytes $start-${end - 1}/$length' ||
        _versionOf(response) != _version) {
      _isRefused = true;
      unawaited(response.listen(null).cancel());
      throw const HttpException('The server did not send the part');
    }
    final Uint8List bytes = Uint8List(end - start);
    int received = 0;
    await for (final List<int> chunk in response.timeout(_patience)) {
      if (received + chunk.length > bytes.length) throw const HttpException('Too many bytes');
      bytes.setAll(received, chunk);
      received += chunk.length;
    }
    if (received != bytes.length) throw const HttpException('Bytes are missing');
    return bytes;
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
