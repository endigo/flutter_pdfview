import 'dart:convert';
import 'dart:typed_data';

import 'block_reader.dart';
import 'pdf_cross_references.dart';
import 'pdf_syntax.dart';

/// Takes single pages out of a PDF file, reading only what they need.
class PdfPageExtractor {
  PdfPageExtractor._(this._objects, this._layers, this._root, this.pageCount)
    : _firstFreeNumber = _objects.maxNumber + 1;

  /// Reads how [file] is organized.
  ///
  /// Fails with a [FormatException] if this is not possible for this file.
  static Future<PdfPageExtractor> open(BlockReader file) async {
    final PdfCrossReferences objects = await PdfCrossReferences.read(file);
    if (objects.trailer['Encrypt'] != null) throw const FormatException('The file is encrypted');
    final Object? catalog = await objects.resolve(objects.trailer['Root'], limit: _maxNodeBytes);
    if (catalog is! PdfDict) throw const FormatException('The file has no catalog');
    final Object? root = await objects.resolve(catalog['Pages'], limit: _maxNodeBytes);
    if (root is! PdfDict) throw const FormatException('The file has no pages');
    final Object? count = await objects.resolve(root['Count'], limit: _maxNodeBytes);
    if (count is! int || count < 1 || count > _maxPages) {
      throw const FormatException('The number of pages is not valid');
    }
    return PdfPageExtractor._(objects, catalog['OCProperties'], root, count);
  }

  static const int _maxPages = 100000;

  /// A page that needs more than this waits for the whole file.
  static const int _maxPageBytes = 16 << 20;

  /// The catalog, the page tree and lists of annotations have no larger objects.
  static const int _maxNodeBytes = 2 << 20;

  static const List<String> _inherited = <String>['Resources', 'MediaBox', 'CropBox', 'Rotate'];

  final PdfCrossReferences _objects;

  /// Which layers of the document are visible.
  final Object? _layers;
  final PdfDict _root;
  final int _firstFreeNumber;

  /// The number of pages.
  final int pageCount;

  /// A PDF with nothing but page [index].
  ///
  /// Its links to other pages lead nowhere.
  Future<Uint8List> extract(int index) async {
    final (PdfIndirectObject page, Map<String, Object> inherited) = await _findPage(index);
    final Map<int, PdfIndirectObject> objects = <int, PdfIndirectObject>{page.number: page};
    final _Links links = _Links();
    for (final MapEntry<PdfName, Object>(:PdfName key, :Object value)
        in (page.value as PdfDict).entries.entries) {
      switch (key.value) {
        case 'Parent' || 'B' || 'Thumb' || 'AA' || 'Metadata' || 'PieceInfo':
          break;
        case 'Annots':
          final Object? annotations = await _objects.resolve(value, limit: _maxNodeBytes);
          if (value is PdfReference) links.addAll(value);
          if (annotations is List<Object>) annotations.forEach(links.addAnnotation);
        default:
          links.addAll(value);
      }
    }
    inherited.values.forEach(links.addAll);
    if (_layers case final Object layers) links.addAll(layers);

    final Set<int> seen = <int>{page.number};
    final Set<int> streams = <int>{};
    int size = 0;
    void add(int bytes) {
      size += bytes;
      if (size > _maxPageBytes) throw const FormatException('The page is too large');
    }

    void take(PdfIndirectObject? object, {required bool isAnnotation}) {
      if (object == null || _isStructure(object.value)) return;
      objects[object.number] = object;
      isAnnotation ? links.addAnnotation(object.value) : links.addAll(object.value);
    }

    add(page.bytes.length);
    while (links.isNotEmpty) {
      final List<(int, bool)> direct = <(int, bool)>[];
      final Map<int, List<(int, bool)>> compressed = <int, List<(int, bool)>>{};
      for (final (int, bool) link in links.take(seen)) {
        final int? stream = _objects.streamOf(link.$1);
        if (stream == null || streams.add(stream)) add(_objects.sizeOf(stream ?? link.$1));
        (stream == null ? direct : compressed[stream] ??= <(int, bool)>[]).add(link);
      }
      _objects.prefetch(compressed.keys);
      final List<PdfIndirectObject?> found = await Future.wait(<Future<PdfIndirectObject?>>[
        for (final (int number, _) in direct) _objects.object(number),
      ]);
      for (final (int i, PdfIndirectObject? object) in found.indexed) {
        take(object, isAnnotation: direct[i].$2);
      }
      // One after the other, as only now it shows how large they are.
      for (final (int number, bool isAnnotation) in <(int, bool)>[
        for (final List<(int, bool)> links in compressed.values) ...links,
      ]) {
        final PdfIndirectObject? object = await _objects.object(number);
        add(object?.bytes.length ?? 0);
        take(object, isAnnotation: isAnnotation);
      }
    }
    return _write(page, inherited, objects.values);
  }

  static bool _isStructure(Object value) =>
      value is PdfDict && const <String>{'Page', 'Pages', 'Catalog'}.contains(value.nameOf('Type'));

  Future<(PdfIndirectObject, Map<String, Object>)> _findPage(int index) async {
    final Map<String, Object> inherited = <String, Object>{};
    PdfDict node = _root;
    int remaining = index;
    for (int depth = 0; depth < 64; depth++) {
      for (final String key in _inherited) {
        if (node[key] case final Object value) inherited[key] = value;
      }
      final Object? kids = await _objects.resolve(node['Kids'], limit: _maxNodeBytes);
      final Object? count = await _objects.resolve(node['Count'], limit: _maxNodeBytes);
      if (kids is! List<Object> || count is! int) break;
      final (PdfIndirectObject? kid, int before) = await _findKid(kids, remaining, count);
      final Object? value = kid?.value;
      if (value is! PdfDict) break;
      if (value['Kids'] == null) return (kid!, inherited);
      node = value;
      remaining -= before;
    }
    throw FormatException('Page $index is missing');
  }

  /// The one of [kids] that page [index] is in, and how many pages are before it.
  Future<(PdfIndirectObject?, int)> _findKid(List<Object> kids, int index, int count) async {
    Future<PdfIndirectObject?> read(Object kid) async {
      if (kid is! PdfReference) return null;
      try {
        return await _objects.object(kid.number, limit: _maxNodeBytes);
      } on FormatException {
        // It matters only if the page is not before it.
        return null;
      }
    }

    // Usually these are all pages. An empty branch can make it look like that.
    if (count == kids.length && index < count) {
      final PdfIndirectObject? kid = await read(kids[index]);
      if (kid?.value case final PdfDict page when page['Kids'] == null) return (kid, index);
    }
    int before = 0;
    const int step = 16;
    for (int from = 0; from < kids.length; from += step) {
      final List<PdfIndirectObject?> group = await Future.wait(
        kids.skip(from).take(step).map(read),
      );
      for (final PdfIndirectObject? kid in group) {
        final Object? value = kid?.value;
        if (value is! PdfDict) throw const FormatException('A page is missing');
        final Object? count = value['Kids'] == null
            ? 1
            : await _objects.resolve(value['Count'], limit: _maxNodeBytes);
        if (count is! int) throw const FormatException('The number of pages is not valid');
        if (index < before + count) return (kid, before);
        before += count;
      }
    }
    return (null, before);
  }

  Uint8List _write(
    PdfIndirectObject page,
    Map<String, Object> inherited,
    Iterable<PdfIndirectObject> objects,
  ) {
    final BytesBuilder out = BytesBuilder(copy: false);
    final List<(int, int, int)> table = <(int, int, int)>[];
    void add(String text) => out.add(latin1.encode(text));
    add('%PDF-1.7\n');
    for (final PdfIndirectObject object in objects) {
      table.add((object.number, object.generation, out.length));
      out.add(object.bytes);
      add('\n');
    }
    final int root = _firstFreeNumber;
    final int pages = root + 1;
    table.add((root, 0, out.length));
    add('$root 0 obj\n<</Type/Catalog/Pages $pages 0 R');
    if (_layers case final Object layers) {
      add('/OCProperties ');
      writePdfObject(out, layers);
    }
    add('>>\nendobj\n');
    table.add((pages, 0, out.length));
    add('$pages 0 obj\n<</Type/Pages/Count 1/Kids[${page.number} ${page.generation} R]');
    inherited.forEach((String key, Object value) {
      add('/$key ');
      writePdfObject(out, value);
    });
    add('>>\nendobj\n');

    final int references = out.length;
    table.sort(((int, int, int) a, (int, int, int) b) => a.$1.compareTo(b.$1));
    add('xref\n0 1\n0000000000 65535 f \n');
    for (final (int number, int generation, int offset) in table) {
      final String at = '$offset'.padLeft(10, '0');
      add('$number 1\n$at ${'$generation'.padLeft(5, '0')} n \n');
    }
    add('trailer\n<</Size ${pages + 1}/Root $root 0 R>>\nstartxref\n$references\n%%EOF\n');
    if (out.length > _maxPageBytes) throw const FormatException('The page is too large');
    return out.takeBytes();
  }
}

/// The objects that others refer to and that were not read yet.
class _Links {
  final Map<int, bool> _numbers = <int, bool>{};

  bool get isNotEmpty => _numbers.isNotEmpty;

  /// The links not in [seen], which gets them, with whether they are annotations.
  List<(int, bool)> take(Set<int> seen) {
    final List<(int, bool)> next = <(int, bool)>[
      for (final MapEntry<int, bool>(key: int number, value: bool annotation) in _numbers.entries)
        if (seen.add(number)) (number, annotation),
    ];
    _numbers.clear();
    return next;
  }

  /// Follows every reference in [value].
  void addAll(Object value) {
    switch (value) {
      case PdfReference(:final int number):
        _numbers.putIfAbsent(number, () => false);
      case PdfDict(:final Map<PdfName, Object> entries):
        for (final MapEntry<PdfName, Object>(:PdfName key, :Object value) in entries.entries) {
          if (const <String>{'Parent', 'Metadata', 'PieceInfo'}.contains(key.value)) continue;
          addAll(value);
        }
      case final List<Object> items:
        items.forEach(addAll);
    }
  }

  /// Follows an annotation or its action, but not to other pages and annotations.
  void addAnnotation(Object value) {
    switch (value) {
      case PdfReference(:final int number):
        _numbers.putIfAbsent(number, () => true);
      case PdfDict(:final Map<PdfName, Object> entries):
        for (final MapEntry<PdfName, Object>(:PdfName key, :Object value) in entries.entries) {
          switch (key.value) {
            case 'Parent' || 'P' || 'Popup' || 'IRT' || 'Dest' || 'AA' || 'D' || 'SD' || 'Next':
              break;
            case 'A':
              addAnnotation(value);
            default:
              addAll(value);
          }
        }
    }
  }
}
