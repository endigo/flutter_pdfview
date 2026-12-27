import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfPartialFile;
import 'package:web/web.dart' as web;

import 'slow_download.dart';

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
///
/// If it is a slow one, [onPartial] gets the file while it is downloading.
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
  final web.AbortController abort = web.AbortController();
  return PdfDownload._(
    _download(url, headers, abort.signal, onProgress, onHeaders, onPartial),
    () => abort.abort(),
  );
}

Future<String> _download(
  Uri url,
  Map<String, String>? headers,
  web.AbortSignal signal,
  void Function(int, int?)? onProgress,
  void Function(Uri servedBy, String? Function(String name) header)? onHeaders,
  void Function(PdfPartialFile file)? onPartial,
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
  if ((onProgress == null && onPartial == null) || body == null) {
    blob = await response.blob().toDart;
  } else {
    int? total = _decodedLength(response);
    final web.ReadableStreamDefaultReader reader = web.ReadableStreamDefaultReader(body);
    final List<web.BlobPart> chunks = <web.BlobPart>[];
    int received = 0;
    SlowDownload? slow;
    _PartialFile? partial;
    if (_plainLength(response) case final int length
        when onPartial != null && response.status == 200) {
      slow = SlowDownload(length, () {
        onPartial(
          partial = _PartialFile(
            url,
            requestHeaders,
            signal,
            length,
            _versionOf(response),
            <Uint8List>[for (final web.BlobPart chunk in chunks) (chunk as JSUint8Array).toDart],
          ),
        );
      });
    }
    try {
      while (true) {
        final web.ReadableStreamReadResult part = await reader.read().toDart;
        if (part.done) break;
        final JSUint8Array bytes = part.value! as JSUint8Array;
        chunks.add(bytes);
        received += bytes.toDart.length;
        partial?.add(bytes.toDart);
        slow?.update(received);
        // The length was of encoded bytes after all: stop claiming a total.
        if (total != null && received > total) total = null;
        onProgress?.call(received, total);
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

/// The length of the body, unless the response is known to be encoded.
///
/// Unlike [_decodedLength] this can be wrong for a cross-origin response. Then
/// its parts make no PDF either.
int? _plainLength(web.Response response) {
  final String? encoding = response.headers.get('content-encoding')?.trim().toLowerCase();
  if (encoding != null && encoding != 'identity') return null;
  return int.tryParse(response.headers.get('content-length') ?? '');
}

/// What the server calls the version of the document it sent, if the browser tells.
String? _versionOf(web.Response response) =>
    response.headers.get('etag') ?? response.headers.get('last-modified');

/// A download in progress. What has not arrived yet comes from requests of its own.
class _PartialFile implements PdfPartialFile {
  _PartialFile(
    this._url,
    this._headers,
    this._signal,
    this.length,
    this._version,
    List<Uint8List> chunks,
  ) {
    chunks.forEach(add);
  }

  final Uri _url;
  final web.Headers _headers;
  final web.AbortSignal _signal;
  final String? _version;
  final List<Uint8List> _chunks = <Uint8List>[];
  int _received = 0;

  /// Whether the server does not send parts of this document.
  bool _isRefused = false;

  @override
  final int length;

  /// Takes the next bytes of the download.
  void add(Uint8List chunk) {
    _chunks.add(chunk);
    _received += chunk.length;
  }

  @override
  Future<Uint8List> read(int start, int end) async {
    if (_received >= end) return _readReceived(start, end);
    if (_isRefused) throw Exception('The server does not send parts');
    final web.Headers headers = web.Headers(_headers)..set('range', 'bytes=$start-${end - 1}');
    final web.Response response = await web.window
        .fetch(
          _url.toString().toJS,
          // The cache would let this wait for the download.
          web.RequestInit(headers: headers, signal: _signal, cache: 'no-store'),
        )
        .toDart;
    final String? range = response.headers.get('content-range');
    if (response.status != 206 ||
        (range != null && range != 'bytes $start-${end - 1}/$length') ||
        _versionOf(response) != _version) {
      _isRefused = true;
      response.body?.cancel().toDart.ignore();
      throw Exception('The server did not send the part');
    }
    final Uint8List bytes = (await response.arrayBuffer().toDart).toDart.asUint8List();
    if (bytes.length != end - start) throw Exception('Bytes are missing');
    return bytes;
  }

  Uint8List _readReceived(int start, int end) {
    final Uint8List bytes = Uint8List(end - start);
    int at = -start;
    for (final Uint8List chunk in _chunks) {
      if (at >= bytes.length) break;
      final int skipped = at < 0 ? -at : 0;
      if (skipped < chunk.length) {
        final int until = at + chunk.length < bytes.length ? at + chunk.length : bytes.length;
        bytes.setRange(at + skipped, until, chunk, skipped);
      }
      at += chunk.length;
    }
    return bytes;
  }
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
