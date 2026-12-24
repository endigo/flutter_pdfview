@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter_pdfview/src/download/download.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

final String _compressible = '%PDF-1.4 ${List<String>.filled(4000, 'compressible text ').join()}';

/// A VM-side server that answers with a gzip body and its compressed length.
final String _gzipServer =
    '''
import 'dart:io';
import 'package:stream_channel/stream_channel.dart';

Future<void> hybridMain(StreamChannel<dynamic> channel) async {
  final List<int> body = gzip.encode('$_compressible'.codeUnits);
  final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.autoCompress = false;
  server.listen((HttpRequest request) {
    request.response
      ..headers.set('access-control-allow-origin', '*')
      ..headers.set('content-type', 'application/pdf')
      ..headers.set('content-encoding', 'gzip')
      ..contentLength = body.length
      ..add(body)
      ..close();
  });
  channel.sink.add(server.port);
  channel.sink.add(body.length);
  await channel.stream.drain<void>();
  await server.close(force: true);
}
''';

Future<String> _read(String url) async {
  final web.Response response = await web.window.fetch(url.toJS).toDart;
  return (await response.text().toDart).toDart;
}

void main() {
  final Uri document = Uri.dataFromBytes(utf8.encode('%PDF-1.4 test'), mimeType: 'application/pdf');

  test('a download is readable through a blob URL until it is deleted', () async {
    final List<int> sizes = <int>[];
    final String path = (await startDownloadToTemporaryFile(
      document,
      onProgress: (int received, int? total) => sizes.add(received),
    ).path)!;
    expect(sizes.last, utf8.encode('%PDF-1.4 test').length);
    expect(path, startsWith('blob:'));
    expect(await _read(path), '%PDF-1.4 test');

    await deleteDownloadedFile(path);
    await expectLater(_read(path), throwsA(anything));
  });

  test('a same-origin download reports its length as the total', () async {
    final Uint8List bytes = Uint8List.fromList(List<int>.generate(70000, (int i) => i % 251));
    final String source = web.URL.createObjectURL(
      web.Blob(<JSUint8Array>[bytes.toJS].toJS, web.BlobPropertyBag(type: 'application/pdf')),
    );
    final List<(int, int?)> progress = <(int, int?)>[];
    final String path = (await startDownloadToTemporaryFile(
      Uri.parse(source),
      onProgress: (int received, int? total) => progress.add((received, total)),
    ).path)!;
    web.URL.revokeObjectURL(source);
    await deleteDownloadedFile(path);
    expect(progress, isNotEmpty);
    expect(progress.map(((int, int?) p) => p.$2).toSet(), <int?>{bytes.length});
    expect(progress.last.$1, bytes.length);
  });

  test('a compressed cross-origin download reports no total', () async {
    // Another port is another origin. The server lets CORS read the body and
    // Content-Length, as every browser does, but not Content-Encoding.
    final server = spawnHybridCode(_gzipServer);
    final StreamIterator<dynamic> messages = StreamIterator<dynamic>(server.stream);
    await messages.moveNext();
    // Numbers cross the channel as JSON: doubles under Wasm.
    final int port = (messages.current as num).toInt();
    await messages.moveNext();
    final int compressed = (messages.current as num).toInt();
    final List<(int, int?)> progress = <(int, int?)>[];
    final String path = (await startDownloadToTemporaryFile(
      Uri.parse('http://127.0.0.1:$port/doc.pdf'),
      onProgress: (int received, int? total) => progress.add((received, total)),
    ).path)!;
    final String text = await _read(path);
    await deleteDownloadedFile(path);
    unawaited(server.sink.close());
    unawaited(messages.cancel());
    expect(text, _compressible);
    expect(progress.last.$1, _compressible.length, reason: 'decoded bytes are counted');
    expect(progress.last.$1, greaterThan(compressed * 4));
    expect(progress.map(((int, int?) p) => p.$2).toSet(), <int?>{null});
  });

  test('a non-2xx response fails', () async {
    final Uri missing = Uri.base.resolve('/no-such-file-${DateTime.now().microsecond}.pdf');
    await expectLater(
      startDownloadToTemporaryFile(missing).path,
      throwsA(predicate((Object error) => httpStatusOf(error) == 404)),
    );
  });

  test('a cancelled download fails instead of completing', () async {
    final PdfDownload download = startDownloadToTemporaryFile(document);
    final Future<void> failed = expectLater(download.path, throwsA(anything));
    download.cancel();
    await failed;
  });
}
