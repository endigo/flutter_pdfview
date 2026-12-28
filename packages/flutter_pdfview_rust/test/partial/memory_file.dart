import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// A file in memory that records what is read from it.
class MemoryFile implements PdfPartialFile {
  MemoryFile(this.bytes);

  final Uint8List bytes;
  final List<(int, int)> reads = <(int, int)>[];

  /// When set, reading fails with it.
  Object? error;

  /// When set, reading waits for it.
  Completer<void>? gate;

  @override
  int get length => bytes.length;

  /// How many bytes were read.
  int get total => reads.fold(0, (int sum, (int, int) read) => sum + read.$2 - read.$1);

  @override
  Future<Uint8List> read(int start, int end) async {
    reads.add((start, end));
    await gate?.future;
    if (error case final Object error) throw error;
    return Uint8List.sublistView(bytes, start, end);
  }
}
