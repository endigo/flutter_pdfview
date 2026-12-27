import 'dart:js_interop';
import 'dart:typed_data';

@JS('fetch')
external JSPromise<_Response> _fetch(String url, _Options options);

extension type _Options._(JSObject _) implements JSObject {
  external factory _Options({JSAny? headers});
}

extension type _Response._(JSObject _) implements JSObject {
  external bool get ok;
  external int get status;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

/// Downloads a font file.
Future<Uint8List> downloadFont(Uri url, Map<String, String>? headers) async {
  final _Response response = await _fetch(
    '$url',
    _Options(headers: (headers ?? const <String, String>{}).jsify()),
  ).toDart;
  if (!response.ok) throw Exception('HTTP ${response.status}, uri = $url');
  return (await response.arrayBuffer().toDart).toDart.asUint8List();
}
