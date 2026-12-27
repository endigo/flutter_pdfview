import 'dart:typed_data';

import 'package:flutter_pdfview_rust/src/partial/block_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'memory_file.dart';

void main() {
  const int block = BlockReader.blockSize;
  late MemoryFile file;
  late BlockReader reader;

  setUp(() {
    file = MemoryFile(
      Uint8List.fromList(List<int>.generate(block * 10 + 100, (int i) => i * 7 ~/ 5 % 251)),
    );
    reader = BlockReader(file);
  });

  Future<void> check(int start, int end) async =>
      expect(await reader.read(start, end), file.bytes.sublist(start, end));

  test('reads any part, once', () async {
    await check(10, 20);
    await check(block - 5, block + 5);
    await check(block * 3 + 1, block * 6 + 2);
    await check(block * 10 + 1, block * 10 + 100);
    await check(0, file.length);
    expect(file.total, file.length);
  });

  test('joins what is asked for at the same time', () async {
    await Future.wait(<Future<void>>[
      check(block * 4, block * 4 + 9),
      check(5, 9),
      check(block * 2, block * 2 + 9),
      check(block * 9, block * 9 + 9),
    ]);
    expect(file.reads, <(int, int)>[(0, block * 5), (block * 9, block * 10)]);
  });

  test('a failure reaches everyone who waits, and is not kept', () async {
    file.error = StateError('offline');
    await Future.wait(<Future<void>>[
      expectLater(reader.read(0, block * 3), throwsStateError),
      expectLater(reader.read(5, 6), throwsStateError),
    ]);
    file.error = null;
    await check(0, block * 3);
  });

  test('answers everyone when more is asked for than it keeps', () async {
    const int count = 600;
    reader = BlockReader(file = MemoryFile(Uint8List(block * count)));
    await Future.wait(<Future<void>>[
      for (int i = 0; i < count; i++) check(block * i, block * i + 1),
      check(0, 1),
    ]).timeout(const Duration(seconds: 5));
  });

  test('rejects what is outside of the file', () async {
    for (final (int start, int end) in <(int, int)>[(-1, 5), (5, 5), (0, file.length + 1)]) {
      await expectLater(reader.read(start, end), throwsFormatException);
    }
  });
}
