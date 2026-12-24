import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// An in-flight temporary-file download that can be aborted via [cancel].
final class PdfDownload {
  PdfDownload._(this.path, this._cancel);

  /// Resolves to a `blob:` URL holding the downloaded document.
  final Future<String?> path;

  final void Function() _cancel;

  /// Aborts the download if it is still running.
  void cancel() => _cancel();
}

/// A response with another status than 2xx.
final class _HttpStatusException implements Exception {
  _HttpStatusException(this.statusCode, this._url);

  final int statusCode;
  final Uri _url;

  @override
  String toString() => 'Exception: HTTP $statusCode while downloading the PDF, uri = $_url';
}

/// Starts downloading [url] into memory, behind a `blob:` URL.
///
/// The browser applies its own rules: the server must allow the app's origin
/// (CORS), including any custom [headers].
PdfDownload startDownloadToTemporaryFile(
  Uri url, {
  Map<String, String>? headers,
  void Function(int received, int? total)? onProgress,
  void Function(Uri servedBy, String? Function(String name) header)? onHeaders,
  String? directory,
  Duration? connectionTimeout,
  Duration? idleTimeout,
}) {
  final web.AbortController abort = web.AbortController();
  return PdfDownload._(
    _download(url, headers, abort.signal, onProgress, onHeaders),
    () => abort.abort(),
  );
}

Future<String> _download(
  Uri url,
  Map<String, String>? headers,
  web.AbortSignal signal,
  void Function(int, int?)? onProgress,
  void Function(Uri servedBy, String? Function(String name) header)? onHeaders,
) async {
  final web.Headers requestHeaders = web.Headers();
  headers?.forEach((String name, String value) => requestHeaders.set(name, value));
  final web.Response response = await web.window
      .fetch(url.toString().toJS, web.RequestInit(headers: requestHeaders, signal: signal))
      .toDart;
  if (!response.ok) {
    throw _HttpStatusException(response.status, url);
  }
  onHeaders?.call(Uri.tryParse(response.url) ?? url, (String name) => response.headers.get(name));
  final web.Blob blob;
  final web.ReadableStream? body = response.body;
  if (onProgress == null || body == null) {
    blob = await response.blob().toDart;
  } else {
    int? total = _decodedLength(response);
    final web.ReadableStreamDefaultReader reader = web.ReadableStreamDefaultReader(body);
    final List<web.BlobPart> chunks = <web.BlobPart>[];
    int received = 0;
    try {
      while (true) {
        final web.ReadableStreamReadResult part = await reader.read().toDart;
        if (part.done) break;
        final JSUint8Array bytes = part.value! as JSUint8Array;
        chunks.add(bytes);
        received += bytes.toDart.length;
        // The length was of encoded bytes after all: stop claiming a total.
        if (total != null && received > total) total = null;
        onProgress(received, total);
      }
    } finally {
      reader.releaseLock();
    }
    blob = web.Blob(chunks.toJS, web.BlobPropertyBag(type: 'application/pdf'));
  }
  if (signal.aborted) {
    throw Exception('Download cancelled');
  }
  return web.URL.createObjectURL(blob);
}

/// The length of the decoded body, when the response proves it is not encoded.
///
/// `Content-Length` counts the bytes on the wire, while the reader counts them
/// after decompression. A cross-origin response may show `Content-Length`,
/// which CORS always exposes, and hide `Content-Encoding`, which it exposes only
/// when the server lists it. So a missing encoding header proves something only
/// for a same-origin (`basic`) response.
int? _decodedLength(web.Response response) {
  final int? length = int.tryParse(response.headers.get('content-length') ?? '');
  if (length == null || length <= 0) return null;
  final String? encoding = response.headers.get('content-encoding')?.trim().toLowerCase();
  if (encoding == null) return response.type == 'basic' ? length : null;
  return encoding == 'identity' ? length : null;
}

/// Releases a URL returned by [startDownloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async => web.URL.revokeObjectURL(path);

/// Whether the temporary download is still available.
Future<bool> downloadedFileExists(String path) async => true;

/// The same: this cannot fail on the web.
Future<void> deleteFile(String path) => deleteDownloadedFile(path);

/// The status the server refused a download with, or null if [error] is something else.
int? httpStatusOf(Object error) => error is _HttpStatusException ? error.statusCode : null;

/// Only saved documents are checked, and the web has none.
Future<bool> isPdfFile(String path) async => true;
