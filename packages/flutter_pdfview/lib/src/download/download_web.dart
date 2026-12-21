import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// An in-flight temporary-file download that can be aborted via [cancel].
final class PdfDownload {
  PdfDownload._(this.path, this._cancel);

  /// Resolves to a `blob:` URL holding the downloaded document.
  final Future<String> path;

  final void Function() _cancel;

  /// Aborts the download if it is still running.
  void cancel() => _cancel();
}

/// Starts downloading [url] into memory, behind a `blob:` URL.
///
/// The browser applies its own rules: the server must allow the app's origin
/// (CORS), including any custom [headers].
PdfDownload startDownloadToTemporaryFile(
  Uri url, {
  Map<String, String>? headers,
  void Function(int received, int? total)? onProgress,
  void Function(String?)? onCacheControl,
}) {
  final web.AbortController abort = web.AbortController();
  return PdfDownload._(
    _download(url, headers, abort.signal, onProgress, onCacheControl),
    () => abort.abort(),
  );
}

Future<String> _download(
  Uri url,
  Map<String, String>? headers,
  web.AbortSignal signal,
  void Function(int, int?)? onProgress,
  void Function(String?)? onCacheControl,
) async {
  final web.Headers requestHeaders = web.Headers();
  headers?.forEach((String name, String value) => requestHeaders.set(name, value));
  final web.Response response = await web.window
      .fetch(url.toString().toJS, web.RequestInit(headers: requestHeaders, signal: signal))
      .toDart;
  if (!response.ok) {
    throw Exception('HTTP ${response.status} while downloading the PDF, uri = $url');
  }
  onCacheControl?.call(response.headers.get('cache-control'));
  final web.Blob blob;
  final web.ReadableStream? body = response.body;
  if (onProgress == null || body == null) {
    blob = await response.blob().toDart;
  } else {
    final int length = int.tryParse(response.headers.get('content-length') ?? '') ?? 0;
    final int? total = length > 0 && response.headers.get('content-encoding') == null
        ? length
        : null;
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

/// Releases a URL returned by [startDownloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async => web.URL.revokeObjectURL(path);

/// Whether the temporary download is still available.
Future<bool> downloadedFileExists(String path) async => true;
