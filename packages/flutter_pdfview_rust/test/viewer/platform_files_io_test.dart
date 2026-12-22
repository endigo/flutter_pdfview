@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/services.dart';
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

  group('a content URI', () {
    const MethodChannel channel = MethodChannel('plugins.endigo.io/pdfview_android_rust');
    final TestDefaultBinaryMessenger messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('is read from a copy, which is deleted', () async {
      final File copy = File('${directory.path}/copy.pdf')..writeAsBytesSync(<int>[3, 4]);
      final List<Object?> asked = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        asked.add(call.arguments);
        return copy.path;
      });
      expect(await readContentUri('content://files/1'), <int>[3, 4]);
      expect(asked, <String>['content://files/1']);
      expect(copy.existsSync(), isFalse);
    });

    test('the temporary file lasts through a failed native open', () async {
      final File copy = File('${directory.path}/copy.pdf')..writeAsBytesSync(<int>[3, 4]);
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async => copy.path);
      await expectLater(
        withContentPath<void>('content://files/1', (String path) async {
          expect(await File(path).exists(), isTrue);
          throw const FormatException();
        }),
        throwsFormatException,
      );
      expect(copy.existsSync(), isFalse);
    });

    test('that cannot be opened says why', () {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'content_error', message: 'Permission Denial'),
      );
      expect(
        readContentUri('content://files/1'),
        throwsA(predicate((Object e) => '$e'.contains('Permission Denial'))),
      );
    });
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
