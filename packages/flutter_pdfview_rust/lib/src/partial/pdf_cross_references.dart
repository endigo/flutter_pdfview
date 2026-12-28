import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'block_reader.dart';
import 'inflate.dart';
import 'pdf_syntax.dart';

/// An indirect object with the bytes it consists of.
final class PdfIndirectObject {
  /// Creates an object from what was read.
  const PdfIndirectObject(
    this.number,
    this.generation,
    this.value, {
    required this.bytes,
    this.streamStart,
  });

  /// The object number.
  final int number;

  /// The generation.
  final int generation;

  /// The value; of a stream, its dictionary.
  final Object value;

  /// The whole object, from its number to `endobj`.
  final Uint8List bytes;

  /// Where the data of a stream starts in [bytes]. Null for other objects.
  final int? streamStart;
}

/// Finds the objects of a PDF file by their number.
///
/// Fails with a [FormatException] for a file it does not understand, instead of
/// searching it for objects: that would take the whole file.
class PdfCrossReferences {
  PdfCrossReferences._(this._file);

  /// Reads where the objects of [file] are.
  static Future<PdfCrossReferences> read(BlockReader file) async {
    final PdfCrossReferences references = PdfCrossReferences._(file);
    await references._read();
    return references;
  }

  static const int _maxObjects = 500000;
  static const int _maxSections = 256;
  static const int _maxDecoded = 16 << 20;
  static const int _maxCachedStreams = 32 << 20;

  final BlockReader _file;

  /// Where objects start, or -1 for those in [_compressed] and deleted ones.
  final Map<int, int> _offsets = <int, int>{};
  final Map<int, ({int stream, int index})> _compressed = <int, ({int stream, int index})>{};
  int _entries = 0;

  /// Where something starts in the file, in order.
  late final List<int> _starts;

  /// The dictionary at the end of the file.
  late final PdfDict trailer;

  final LinkedHashMap<int, _ObjectStream> _streams = LinkedHashMap<int, _ObjectStream>();

  /// Object streams are read one after the other, as they can grow a lot.
  Future<void> _lastStream = Future<void>.value();

  /// The highest object number.
  int get maxNumber => _offsets.keys.fold(0, math.max);

  Future<void> _read() async {
    final int length = _file.length;
    final Uint8List end = await _file.read(math.max(0, length - 2048), length);
    final int found = latin1.decode(end).lastIndexOf('startxref');
    if (found < 0) throw const FormatException('The file has no cross-references');
    final List<int> pending = <int>[PdfSyntax(end, found + 9).readInteger()];
    final Set<int> sections = <int>{};
    PdfDict? newest;
    while (pending.isNotEmpty) {
      final int start = pending.removeLast();
      if (!sections.add(start)) continue;
      if (sections.length > _maxSections) throw const FormatException('Too many sections');
      final PdfDict dict = await _readSection(start);
      newest ??= dict;
      if (dict['Prev'] case final int previous) pending.add(previous);
    }
    trailer = newest!;
    _starts = <int>[
      for (final int offset in _offsets.values)
        if (offset >= 0) offset,
      ...sections,
      length,
    ]..sort();
  }

  /// Reads from [start] with [parse], and more and more until it is enough.
  Future<T> _parse<T>(int start, T Function(Uint8List data) parse) async {
    int size = BlockReader.blockSize;
    while (true) {
      final int end = math.min(start + size, _file.length);
      final Uint8List data = await _file.read(start, end);
      try {
        return parse(data);
      } on PdfTruncated {
        if (end == _file.length) rethrow;
        size *= 4;
      }
    }
  }

  Future<PdfDict> _readSection(int start) async {
    final (PdfDict, Map<int, int>, int)? table = await _parse(start, (Uint8List data) {
      final PdfSyntax syntax = PdfSyntax(data);
      return syntax.skipKeyword('xref') ? _parseTable(syntax) : null;
    });
    if (table == null) return _readStream(start);
    final (PdfDict dict, Map<int, int> offsets, int entries) = table;
    _count(entries);
    // The table lists the objects of this stream as deleted, for old readers.
    if (dict['XRefStm'] case final int hybrid) await _readStream(hybrid);
    offsets.forEach((int number, int offset) => _offsets.putIfAbsent(number, () => offset));
    return dict;
  }

  void _count(int entries) {
    _entries += entries;
    if (_entries > _maxObjects) throw const FormatException('Too many objects');
  }

  /// The trailer, the offsets, and how many entries it lists.
  static (PdfDict, Map<int, int>, int) _parseTable(PdfSyntax syntax) {
    final Map<int, int> offsets = <int, int>{};
    int entries = 0;
    while (!syntax.skipKeyword('trailer')) {
      final int first = syntax.readInteger();
      final int count = syntax.readInteger();
      if (first < 0 || count < 0) throw const FormatException('Not a cross-reference');
      entries += count;
      if (entries > _maxObjects) throw const FormatException('Too many objects');
      syntax.skipSpace();
      final Uint8List data = syntax.data;
      final int start = syntax.position;
      if (start + count * 20 > data.length) throw const PdfTruncated();
      for (int i = 0; i < count; i++) {
        final int at = start + i * 20;
        int offset = 0;
        for (int digit = at; digit < at + 10; digit++) {
          final int value = data[digit] - 0x30;
          if (value < 0 || value > 9) throw const FormatException('Not a cross-reference');
          offset = offset * 10 + value;
        }
        offsets[first + i] = switch (data[at + 17]) {
          0x6E => offset,
          0x66 => -1,
          _ => throw const FormatException('Not a cross-reference'),
        };
      }
      syntax.position = start + count * 20;
    }
    final Object dict = syntax.readObject();
    if (dict is! PdfDict) throw const FormatException('The trailer is not a dictionary');
    return (dict, offsets, entries);
  }

  Future<PdfDict> _readStream(int start) async {
    final PdfIndirectObject object = await _parse(start, _parseIndirect);
    final Object dict = object.value;
    if (dict is! PdfDict || dict.nameOf('Type') != 'XRef') {
      throw const FormatException('Not a cross-reference stream');
    }
    final Object? length = dict['Length'];
    final Object? size = dict['Size'];
    final Object? widths = dict['W'];
    if (length is! int ||
        size is! int ||
        size > _maxObjects ||
        widths is! List<Object> ||
        widths.length < 3 ||
        widths.any((Object width) => width is! int || width < 0 || width > 6) ||
        widths.every((Object width) => width == 0)) {
      throw const FormatException('The cross-reference stream is not valid');
    }
    final int from = start + object.streamStart!;
    final Uint8List data = await _decode(dict, await _file.read(from, from + length));
    final int type = widths[0] as int;
    final int second = widths[1] as int;
    final int third = widths[2] as int;
    final int row = widths.cast<int>().fold(0, (int sum, int width) => sum + width);
    int at = 0;
    int field(int width, int missing) {
      if (width == 0) return missing;
      int value = 0;
      for (int i = 0; i < width; i++) {
        value = value * 256 + data[at++];
      }
      return value;
    }

    final List<Object> ranges = switch (dict['Index']) {
      final List<Object> index => index,
      _ => <Object>[0, size],
    };
    for (int range = 0; range + 1 < ranges.length; range += 2) {
      final Object first = ranges[range];
      final Object count = ranges[range + 1];
      if (first is! int || count is! int || first < 0 || count < 0 || first + count > size) {
        throw const FormatException('The cross-reference stream is not valid');
      }
      _count(count);
      if (at + count * row > data.length) {
        throw const FormatException('Cross-references are missing');
      }
      for (int i = 0; i < count; i++) {
        final int next = at + row;
        final int kind = field(type, 1);
        final int a = field(second, 0);
        final int b = field(third, 0);
        at = next;
        final int number = first + i;
        if (_offsets.containsKey(number)) continue;
        _offsets[number] = kind == 1 ? a : -1;
        if (kind == 2) _compressed[number] = (stream: a, index: b);
      }
    }
    return dict;
  }

  static PdfIndirectObject _parseIndirect(Uint8List data) {
    final PdfSyntax syntax = PdfSyntax(data);
    final int number = syntax.readInteger();
    final int generation = syntax.readInteger();
    if (!syntax.skipKeyword('obj')) throw const FormatException('Not an object');
    final Object value = syntax.readObject();
    int? streamStart;
    if (value is PdfDict && syntax.skipKeyword('stream')) {
      streamStart = syntax.position;
      if (streamStart + 2 > data.length) throw const PdfTruncated();
      if (data[streamStart] == 0x0D) streamStart++;
      if (data[streamStart] == 0x0A) streamStart++;
    }
    return PdfIndirectObject(number, generation, value, bytes: data, streamStart: streamStart);
  }

  Future<Uint8List> _decode(PdfDict dict, Uint8List data) async {
    Object? single(Object? value) => value is List<Object> && value.length == 1 ? value[0] : value;
    final Object? filter = single(dict['Filter']);
    if (filter == null) return data;
    if (filter is! PdfNameValue || filter.name.value != 'FlateDecode') {
      throw const FormatException('The compression is not supported');
    }
    final Uint8List bytes;
    try {
      bytes = await inflate(data, limit: _maxDecoded);
    } on Exception catch (error) {
      throw FormatException('The compressed data is not valid: $error');
    }
    final Object? parameters = single(dict['DecodeParms']);
    if (parameters is! PdfDict) return bytes;
    final Object predictor = parameters['Predictor'] ?? 1;
    if (predictor == 1) return bytes;
    final Object columns = parameters['Columns'] ?? 1;
    if (predictor is! int || predictor < 10 || columns is! int || columns < 1) {
      throw const FormatException('The compression is not supported');
    }
    return _undoPrediction(bytes, columns);
  }

  static Uint8List _undoPrediction(Uint8List data, int columns) {
    final int rows = data.length ~/ (columns + 1);
    final Uint8List out = Uint8List(rows * columns);
    for (int row = 0; row < rows; row++) {
      final int from = row * (columns + 1);
      final int kind = data[from];
      final int to = row * columns;
      for (int i = 0; i < columns; i++) {
        final int left = i > 0 ? out[to + i - 1] : 0;
        final int up = row > 0 ? out[to + i - columns] : 0;
        final int corner = i > 0 && row > 0 ? out[to + i - columns - 1] : 0;
        out[to + i] =
            data[from + 1 + i] +
            switch (kind) {
              0 => 0,
              1 => left,
              2 => up,
              3 => (left + up) ~/ 2,
              4 => _paeth(left, up, corner),
              _ => throw const FormatException('The compressed data is not valid'),
            };
      }
    }
    return out;
  }

  static int _paeth(int left, int up, int corner) {
    final int estimate = left + up - corner;
    final int toLeft = (estimate - left).abs();
    final int toUp = (estimate - up).abs();
    final int toCorner = (estimate - corner).abs();
    if (toLeft <= toUp && toLeft <= toCorner) return left;
    return toUp <= toCorner ? up : corner;
  }

  /// The object stream that object [number] is in, if any.
  int? streamOf(int number) => _compressed[number]?.stream;

  /// How many bytes object [number] takes in the file: none in an object stream.
  int sizeOf(int number) {
    final int start = _offsets[number] ?? -1;
    return start < 0 ? 0 : _endOf(start) - start;
  }

  int _endOf(int start) {
    int low = 0;
    int high = _starts.length - 1;
    while (low < high) {
      final int middle = (low + high) ~/ 2;
      if (_starts[middle] > start) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return _starts[low];
  }

  /// Object [number], or null if there is none.
  ///
  /// Fails if it has more than [limit] bytes.
  Future<PdfIndirectObject?> object(int number, {int? limit}) async {
    void check(int size) {
      if (limit != null && size > limit) throw FormatException('Object $number is too large');
    }

    check(sizeOf(number));
    if (_compressed[number] case (:final int stream, :final int index)) {
      return (await _objectStream(stream)).object(number, index, check);
    }
    final int start = _offsets[number] ?? -1;
    if (start < 0) return null;
    final PdfIndirectObject object = _parseIndirect(await _file.read(start, _endOf(start)));
    if (object.number != number) throw FormatException('Object $number is somewhere else');
    return object;
  }

  /// Requests objects [numbers], which are read later.
  void prefetch(Iterable<int> numbers) {
    for (final int number in numbers) {
      if (_streams.containsKey(number)) continue;
      final int start = _offsets[number] ?? -1;
      if (start >= 0) _file.prefetch(start, _endOf(start));
    }
  }

  /// [value], or the object it refers to.
  Future<Object?> resolve(Object? value, {int? limit}) async =>
      value is PdfReference ? (await object(value.number, limit: limit))?.value : value;

  Future<_ObjectStream> _objectStream(int number) async {
    if (sizeOf(number) > _maxDecoded) {
      throw const FormatException('Not an object stream');
    }
    final Future<void> previous = _lastStream;
    final Completer<void> done = Completer<void>();
    _lastStream = done.future;
    try {
      await previous;
      final _ObjectStream stream = _streams.remove(number) ?? await _readObjectStream(number);
      _streams[number] = stream;
      int size = _streams.values.fold(0, (int sum, _ObjectStream each) => sum + each.size);
      while (size > _maxCachedStreams && _streams.length > 1) {
        size -= _streams.remove(_streams.keys.first)!.size;
      }
      return stream;
    } finally {
      done.complete();
    }
  }

  Future<_ObjectStream> _readObjectStream(int number) async {
    // Anything else could lead back here.
    if (_compressed.containsKey(number)) throw const FormatException('Not an object stream');
    final PdfIndirectObject? object = await this.object(number);
    if (object?.value case final PdfDict dict when object!.streamStart != null) {
      Object? length = dict['Length'];
      if (length is PdfReference && !_compressed.containsKey(length.number)) {
        length = await resolve(length);
      }
      final Object? count = dict['N'];
      final Object? first = dict['First'];
      final int start = object.streamStart!;
      if (length is int && count is int && first is int && start + length <= object.bytes.length) {
        final Uint8List data = await _decode(
          dict,
          Uint8List.sublistView(object.bytes, start, start + length),
        );
        return _ObjectStream(data, count, first);
      }
    }
    throw const FormatException('Not an object stream');
  }
}

class _ObjectStream {
  _ObjectStream(this._data, int count, this._first) {
    final PdfSyntax header = PdfSyntax(Uint8List.sublistView(_data, 0, _first));
    for (int i = 0; i < count; i++) {
      _numbers.add(header.readInteger());
      // The last number can be right at the end.
      _offsets.add(i == count - 1 ? _lastInteger(header) : header.readInteger());
    }
  }

  final Uint8List _data;
  final int _first;

  /// How many bytes it has.
  int get size => _data.length;

  final List<int> _numbers = <int>[];
  final List<int> _offsets = <int>[];

  static int _lastInteger(PdfSyntax header) =>
      int.parse(latin1.decode(Uint8List.sublistView(header.data, header.position)).trim());

  /// Object [number], once [check] accepted its size.
  PdfIndirectObject? object(int number, int index, void Function(int size) check) {
    final int at = index < _numbers.length && _numbers[index] == number
        ? index
        : _numbers.indexOf(number);
    if (at < 0) return null;
    final PdfSyntax syntax = PdfSyntax(_data, _first + _offsets[at]);
    syntax.readObject();
    check(syntax.position - _first - _offsets[at]);
    // Read again from a copy, which does not hold on to the whole stream.
    final BytesBuilder bytes = BytesBuilder(copy: false)
      ..add(latin1.encode('$number 0 obj\n'))
      ..add(Uint8List.sublistView(_data, _first + _offsets[at], syntax.position))
      ..add(latin1.encode('\nendobj\n'));
    return PdfCrossReferences._parseIndirect(bytes.takeBytes());
  }
}
