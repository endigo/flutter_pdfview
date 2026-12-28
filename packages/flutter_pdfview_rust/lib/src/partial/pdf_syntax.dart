import 'dart:convert';
import 'dart:typed_data';

/// A name such as `/Type`, without the slash and as it is written.
extension type const PdfName(String value) {}

/// A reference to an indirect object. Generations do not matter here.
final class PdfReference {
  /// Creates a reference to object [number].
  const PdfReference(this.number, this.generation);

  /// The object number.
  final int number;

  /// The generation, as written.
  final int generation;
}

/// A value that is only copied: a string, a real number, a boolean or null.
final class PdfToken {
  /// Creates a token from its [bytes].
  const PdfToken(this.bytes);

  /// The token as it is written.
  final Uint8List bytes;
}

/// The data ends in the middle of an object.
final class PdfTruncated extends FormatException {
  /// Creates the exception.
  const PdfTruncated() : super('The object is not complete');
}

/// Reads PDF objects.
///
/// They become an [int], a [PdfDict], a `List<Object>`, a [PdfReference], a
/// [PdfNameValue] or a [PdfToken].
class PdfSyntax {
  /// Reads [data] from [position] on.
  PdfSyntax(this.data, [this.position = 0]);

  /// The bytes to read.
  final Uint8List data;

  /// Where the next object starts.
  int position;

  static const int _maxDepth = 64;

  static bool _isSpace(int byte) =>
      byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0;

  static bool _isDelimiter(int byte) => switch (byte) {
    0x28 || 0x29 || 0x3C || 0x3E || 0x5B || 0x5D || 0x7B || 0x7D || 0x2F || 0x25 => true,
    _ => false,
  };

  static bool _isDigit(int byte) => byte >= 0x30 && byte <= 0x39;

  int get _byte => position < data.length ? data[position] : throw const PdfTruncated();

  /// Moves past white space and comments.
  void skipSpace() {
    while (position < data.length) {
      if (data[position] == 0x25) {
        while (position < data.length && data[position] != 0x0A && data[position] != 0x0D) {
          position++;
        }
      } else if (_isSpace(data[position])) {
        position++;
      } else {
        return;
      }
    }
  }

  /// Moves past [keyword] if it is next.
  bool skipKeyword(String keyword) {
    skipSpace();
    if (position + keyword.length > data.length) return false;
    for (int i = 0; i < keyword.length; i++) {
      if (data[position + i] != keyword.codeUnitAt(i)) return false;
    }
    position += keyword.length;
    return true;
  }

  /// Reads a non-negative integer.
  int readInteger() {
    skipSpace();
    final int start = position;
    int value = 0;
    while (_isDigit(_byte)) {
      if (position - start == 15) throw const FormatException('The number is too large');
      value = value * 10 + _byte - 0x30;
      position++;
    }
    if (position == start) throw const FormatException('A number is missing');
    return value;
  }

  /// Reads the object at [position].
  Object readObject([int depth = 0]) {
    if (depth > _maxDepth) throw const FormatException('Objects are nested too deeply');
    skipSpace();
    final int start = position;
    switch (_byte) {
      case 0x2F:
        position++;
        return PdfNameValue(PdfName(_readWord()));
      case 0x28:
        _skipString();
        return _token(start);
      case 0x5B:
        position++;
        final List<Object> items = <Object>[];
        while (true) {
          skipSpace();
          if (_byte == 0x5D) break;
          items.add(readObject(depth + 1));
        }
        position++;
        return items;
      case 0x3C:
        position++;
        if (_byte == 0x3C) {
          position++;
          return _readDict(depth);
        }
        while (_byte != 0x3E) {
          position++;
        }
        position++;
        return _token(start);
    }
    final String word = _readWord();
    if (word.isEmpty) throw FormatException('Unexpected character', null, position);
    if (word.codeUnits.every(_isDigit) && word.length <= 15) {
      return _readReference(int.parse(word)) ?? int.parse(word);
    }
    return _token(start);
  }

  PdfDict _readDict(int depth) {
    final PdfDict dict = PdfDict();
    while (true) {
      skipSpace();
      if (_byte == 0x3E) {
        position++;
        if (_byte != 0x3E) throw const FormatException('The dictionary has no end');
        position++;
        return dict;
      }
      if (_byte != 0x2F) throw const FormatException('The dictionary has a value without a key');
      position++;
      final PdfName key = PdfName(_readWord());
      dict.entries[key] = readObject(depth + 1);
    }
  }

  PdfReference? _readReference(int number) {
    final int start = position;
    skipSpace();
    int generation = 0;
    final int digits = position;
    while (position < data.length && _isDigit(data[position]) && position - digits < 5) {
      generation = generation * 10 + data[position++] - 0x30;
    }
    if (position > digits) {
      skipSpace();
      if (position < data.length && data[position] == 0x52) {
        final int next = position + 1;
        if (next == data.length || _isSpace(data[next]) || _isDelimiter(data[next])) {
          position = next;
          return PdfReference(number, generation);
        }
      }
    }
    position = start;
    return null;
  }

  String _readWord() {
    final int start = position;
    while (position < data.length && !_isSpace(data[position]) && !_isDelimiter(data[position])) {
      position++;
    }
    return latin1.decode(Uint8List.sublistView(data, start, position));
  }

  void _skipString() {
    int open = 0;
    do {
      switch (_byte) {
        case 0x28:
          open++;
        case 0x29:
          open--;
        case 0x5C:
          position++;
      }
      position++;
    } while (open > 0);
  }

  PdfToken _token(int start) => PdfToken(Uint8List.sublistView(data, start, position));
}

/// A name used as a value.
final class PdfNameValue {
  /// Creates the value [name].
  const PdfNameValue(this.name);

  /// The name.
  final PdfName name;
}

/// A dictionary.
final class PdfDict {
  /// The entries, in the order they are written.
  final Map<PdfName, Object> entries = <PdfName, Object>{};

  /// The value of [key].
  Object? operator [](String key) => entries[PdfName(key)];

  /// The name that [key] has as its value.
  String? nameOf(String key) => switch (this[key]) {
    PdfNameValue(:final PdfName name) => name.value,
    _ => null,
  };
}

/// Writes [value], as [PdfSyntax.readObject] returned it, to [out].
void writePdfObject(BytesBuilder out, Object value) {
  switch (value) {
    case PdfNameValue(:final PdfName name):
      out.add(latin1.encode('/${name.value} '));
    case PdfToken(:final Uint8List bytes):
      out
        ..add(bytes)
        ..addByte(0x20);
    case PdfReference(:final int number, :final int generation):
      out.add(latin1.encode('$number $generation R '));
    case PdfDict(:final Map<PdfName, Object> entries):
      out.add(latin1.encode('<<'));
      for (final MapEntry<PdfName, Object>(:PdfName key, :Object value) in entries.entries) {
        out.add(latin1.encode('/${key.value} '));
        writePdfObject(out, value);
      }
      out.add(latin1.encode('>>'));
    case final List<Object> items:
      out.add(latin1.encode('['));
      for (final Object item in items) {
        writePdfObject(out, item);
      }
      out.add(latin1.encode(']'));
    default:
      out.add(latin1.encode('$value '));
  }
}
