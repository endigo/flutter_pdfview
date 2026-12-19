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
PdfDownload startDownloadToTemporaryFile(Uri url, {Map<String, String>? headers}) {
  final web.AbortController abort = web.AbortController();
  return PdfDownload._(_download(url, headers, abort.signal), () => abort.abort());
}

Future<String> _download(Uri url, Map<String, String>? headers, web.AbortSignal signal) async {
  final web.Headers requestHeaders = web.Headers();
  headers?.forEach((String name, String value) => requestHeaders.set(name, value));
  final web.Response response = await web.window
      .fetch(url.toString().toJS, web.RequestInit(headers: requestHeaders, signal: signal))
      .toDart;
  if (!response.ok) {
    throw Exception('HTTP ${response.status} while downloading the PDF, uri = $url');
  }
  final web.Blob blob = await response.blob().toDart;
  if (signal.aborted) {
    throw Exception('Download cancelled');
  }
  return web.URL.createObjectURL(blob);
}

/// Releases a URL returned by [startDownloadToTemporaryFile]; never throws.
Future<void> deleteDownloadedFile(String path) async => web.URL.revokeObjectURL(path);
