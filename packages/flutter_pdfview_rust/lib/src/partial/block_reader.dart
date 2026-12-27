import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// Reads a file in blocks and keeps the recent ones, so that the many small
/// objects of a page need few requests.
class BlockReader {
  /// Creates a reader of [_file].
  BlockReader(this._file);

  /// The size of a block in bytes.
  static const int blockSize = 64 << 10;

  /// Blocks this close to each other are requested together.
  static const int _maxGap = 1;
  static const int _maxBlocks = 512;

  final PdfPartialFile _file;
  final LinkedHashMap<int, Completer<Uint8List>> _blocks =
      LinkedHashMap<int, Completer<Uint8List>>();
  final SplayTreeMap<int, Completer<Uint8List>> _missing =
      SplayTreeMap<int, Completer<Uint8List>>();

  /// The size of the file in bytes.
  int get length => _file.length;

  /// The bytes from [start] up to [end].
  Future<Uint8List> read(int start, int end) async {
    if (start < 0 || end > length || start >= end) {
      throw FormatException('No bytes from $start to $end');
    }
    final int first = start ~/ blockSize;
    final int last = (end - 1) ~/ blockSize;
    final List<Uint8List> blocks = await Future.wait(<Future<Uint8List>>[
      for (int block = first; block <= last; block++) _block(block),
    ]);
    final int offset = first * blockSize;
    if (blocks.length == 1) {
      return Uint8List.sublistView(blocks.single, start - offset, end - offset);
    }
    final Uint8List bytes = Uint8List(end - start);
    for (final (int i, Uint8List block) in blocks.indexed) {
      final int at = offset + i * blockSize - start;
      final int skipped = math.max(0, -at);
      final int until = math.min(block.length, bytes.length - at);
      bytes.setRange(at + skipped, at + until, block, skipped);
    }
    return bytes;
  }

  /// Requests the bytes from [start] up to [end], which are read later.
  void prefetch(int start, int end) {
    for (int block = start ~/ blockSize; block * blockSize < math.min(end, length); block++) {
      _block(block).ignore();
    }
  }

  Future<Uint8List> _block(int block) {
    final Completer<Uint8List> found = _blocks.remove(block) ?? _missing[block] ?? _request(block);
    _blocks[block] = found;
    while (_blocks.length > _maxBlocks) {
      _blocks.remove(_blocks.keys.first);
    }
    return found.future;
  }

  Completer<Uint8List> _request(int block) {
    // What else is asked for now goes into the same request if it is nearby.
    if (_missing.isEmpty) scheduleMicrotask(_requestMissing);
    return _missing[block] = Completer<Uint8List>();
  }

  void _requestMissing() {
    final List<(int, Completer<Uint8List>)> missing = <(int, Completer<Uint8List>)>[
      for (final MapEntry<int, Completer<Uint8List>> entry in _missing.entries)
        (entry.key, entry.value),
    ];
    _missing.clear();
    int from = 0;
    for (int i = 1; i <= missing.length; i++) {
      if (i < missing.length && missing[i].$1 - missing[i - 1].$1 <= _maxGap + 1) continue;
      unawaited(_fetch(missing.sublist(from, i)));
      from = i;
    }
  }

  Future<void> _fetch(List<(int, Completer<Uint8List>)> blocks) async {
    final int start = blocks.first.$1 * blockSize;
    final int end = math.min((blocks.last.$1 + 1) * blockSize, length);
    try {
      final Uint8List bytes = await _file.read(start, end);
      if (bytes.length != end - start) throw const FormatException('Bytes are missing');
      for (final (int block, Completer<Uint8List> waiting) in blocks) {
        final int at = block * blockSize - start;
        waiting.complete(Uint8List.sublistView(bytes, at, math.min(at + blockSize, bytes.length)));
      }
    } on Object catch (error, stack) {
      for (final (int block, Completer<Uint8List> waiting) in blocks) {
        if (identical(_blocks[block], waiting)) _blocks.remove(block);
        waiting.completeError(error, stack);
      }
    }
  }
}
