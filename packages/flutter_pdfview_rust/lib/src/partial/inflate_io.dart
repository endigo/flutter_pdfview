import 'dart:convert' show ByteConversionSink;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Decompresses zlib [data] of at most [limit] bytes once decompressed.
Future<Uint8List> inflate(Uint8List data, {required int limit}) async {
  final _Output output = _Output(limit);
  final ByteConversionSink input = ZLibDecoder().startChunkedConversion(output);
  // In small steps, as a few bytes can expand to a thousand times as many.
  const int step = 4096;
  for (int at = 0; at < data.length; at += step) {
    input.add(Uint8List.sublistView(data, at, math.min(at + step, data.length)));
  }
  input.close();
  return output.bytes.takeBytes();
}

class _Output extends ByteConversionSink {
  _Output(this.limit);

  final int limit;
  final BytesBuilder bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    bytes.add(chunk);
    if (bytes.length > limit) throw const FormatException('Too much compressed data');
  }

  @override
  void close() {}
}
