import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Decompresses zlib [data] of at most [limit] bytes once decompressed.
Future<Uint8List> inflate(Uint8List data, {required int limit}) async {
  final web.DecompressionStream stream = web.DecompressionStream('deflate');
  final web.WritableStreamDefaultWriter writer = stream.writable.getWriter();
  // Failures reach the reader as well.
  unawaited(writer.write(data.toJS).toDart.then<void>((_) {}, onError: (Object _) {}));
  unawaited(writer.close().toDart.then<void>((_) {}, onError: (Object _) {}));
  final web.ReadableStreamDefaultReader reader = web.ReadableStreamDefaultReader(stream.readable);
  final BytesBuilder bytes = BytesBuilder(copy: false);
  while (true) {
    final web.ReadableStreamReadResult part = await reader.read().toDart;
    if (part.done) return bytes.takeBytes();
    bytes.add((part.value! as JSUint8Array).toDart);
    if (bytes.length > limit) {
      reader.cancel().toDart.ignore();
      throw const FormatException('Too much compressed data');
    }
  }
}
