import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('fetch')
external JSPromise<_Response> _fetch(String url, _Options options);

extension type _Options._(JSObject _) implements JSObject {
  external factory _Options({JSAny? headers, JSObject signal});
}

@JS('AbortController')
extension type _AbortController._(JSObject _) implements JSObject {
  external factory _AbortController();
  external JSObject get signal;
  external void abort();
}

extension type _Response._(JSObject _) implements JSObject {
  external bool get ok;
  external int get status;
  external _Stream get body;
}

extension type _Stream._(JSObject _) implements JSObject {
  external _Reader getReader();
}

extension type _Reader._(JSObject _) implements JSObject {
  external JSPromise<_Part> read();
}

extension type _Part._(JSObject _) implements JSObject {
  external bool get done;
  external JSUint8Array? get value;
}

/// Downloads a font file of at most [maxBytes].
Future<Uint8List> downloadFont(
  Uri url,
  Map<String, String>? headers, {
  required int maxBytes,
  required Duration limit,
}) async {
  final _AbortController request = _AbortController();
  final Timer timer = Timer(limit, () => request.abort());
  try {
    final _Response response = await _fetch(
      '$url',
      _Options(headers: (headers ?? const <String, String>{}).jsify(), signal: request.signal),
    ).toDart;
    if (!response.ok) throw Exception('HTTP ${response.status}, uri = $url');
    final _Reader reader = response.body.getReader();
    final BytesBuilder bytes = BytesBuilder(copy: false);
    while (true) {
      final _Part part = await reader.read().toDart;
      if (part.done) return bytes.takeBytes();
      bytes.add(part.value!.toDart);
      if (bytes.length > maxBytes) throw Exception('The font is too large, uri = $url');
    }
  } finally {
    timer.cancel();
    request.abort();
  }
}
