import 'dart:io';

import 'package:flutter/foundation.dart';

/// Downloads a font file.
Future<Uint8List> downloadFont(Uri url, Map<String, String>? headers) async {
  final HttpClient client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final HttpClientRequest request = await client.getUrl(url);
    headers?.forEach(request.headers.set);
    final HttpClientResponse response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    return await consolidateHttpClientResponseBytes(response);
  } finally {
    client.close(force: true);
  }
}
