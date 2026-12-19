@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_pdfview_rust/src/viewer/platform/platform_files_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('pdfview_test'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('reads paths and file URIs, escaped or not', () async {
    final File file = File('${directory.path}/a b#1.pdf')..writeAsBytesSync(<int>[1, 2]);
    for (final String path in <String>[
      file.path,
      Uri.file(file.path).toString(),
      'file://${file.path}',
      'file://localhost${file.path}',
    ]) {
      expect(await readDocumentFile(path), <int>[1, 2], reason: path);
    }
  });

  test('a literal percent sign is not an escape', () {
    expect(localPath('file:///tmp/100%.pdf'), '/tmp/100%.pdf');
  });

  test('says what is wrong with a path', () {
    expect(
      readDocumentFile('${directory.path}/none.pdf'),
      throwsA(predicate((Object e) => '$e'.contains('File not found at'))),
    );
    expect(
      readDocumentFile(directory.path),
      throwsA(predicate((Object e) => '$e'.contains('File not found at'))),
    );
    expect(
      readDocumentFile('https://example.com/a.pdf'),
      throwsA(predicate((Object e) => '$e'.contains('Only file paths'))),
    );
  });
}
