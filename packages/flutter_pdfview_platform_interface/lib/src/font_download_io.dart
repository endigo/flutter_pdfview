import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Downloads a font file of at most [maxBytes].
Future<Uint8List> downloadFont(
  Uri url,
  Map<String, String>? headers, {
  required int maxBytes,
  required Duration limit,
}) async {
  final HttpClient client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  final Timer timer = Timer(limit, () => client.close(force: true));
  try {
    final HttpClientRequest request = await client.getUrl(url);
    headers?.forEach(request.headers.set);
    final HttpClientResponse response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    final BytesBuilder bytes = BytesBuilder(copy: false);
    await for (final List<int> chunk in response) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) throw HttpException('The font is too large', uri: url);
    }
    return bytes.takeBytes();
  } finally {
    timer.cancel();
    client.close(force: true);
  }
}
