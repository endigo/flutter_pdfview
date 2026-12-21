@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter_pdfview/src/download/download.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

Future<String> _read(String url) async {
  final web.Response response = await web.window.fetch(url.toJS).toDart;
  return (await response.text().toDart).toDart;
}

void main() {
  final Uri document = Uri.dataFromBytes(utf8.encode('%PDF-1.4 test'), mimeType: 'application/pdf');

  test('a download is readable through a blob URL until it is deleted', () async {
    final List<int> sizes = <int>[];
    final String path = await startDownloadToTemporaryFile(
      document,
      onProgress: (int received, int? total) => sizes.add(received),
    ).path;
    expect(sizes.last, utf8.encode('%PDF-1.4 test').length);
    expect(path, startsWith('blob:'));
    expect(await _read(path), '%PDF-1.4 test');

    await deleteDownloadedFile(path);
    await expectLater(_read(path), throwsA(anything));
  });

  test('a non-2xx response fails', () async {
    final Uri missing = Uri.base.resolve('/no-such-file-${DateTime.now().microsecond}.pdf');
    await expectLater(startDownloadToTemporaryFile(missing).path, throwsA(anything));
  });

  test('a cancelled download fails instead of completing', () async {
    final PdfDownload download = startDownloadToTemporaryFile(document);
    final Future<void> failed = expectLater(download.path, throwsA(anything));
    download.cancel();
    await failed;
  });
}
