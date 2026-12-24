import 'dart:convert';
import 'dart:ui' show Offset, Rect;

import '../engine.dart';

/// Maps a C ABI `FPV_ERR_*` code to a [PdfEngineException].
PdfEngineException abiErrorToException(int code, [String? message]) {
  final error = switch (code) {
    -1 => PdfEngineError.invalid,
    -2 => PdfEngineError.passwordMissing,
    -3 => PdfEngineError.passwordIncorrect,
    -4 => PdfEngineError.unsupportedEncryption,
    -5 || -6 => PdfEngineError.invalidArgument,
    _ => PdfEngineError.internal,
  };
  return PdfEngineException(error, message ?? 'Engine returned error code $code.');
}

/// Decodes the UTF-8 JSON returned by `fpv_page_text`.
PdfPageText decodePageTextJson(String jsonSource) {
  try {
    final decoded = jsonDecode(jsonSource);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Expected a JSON object for page text.');
    }
    final text = decoded['text'];
    final rawBoxes = decoded['boxes'];
    if (text is! String || rawBoxes is! List<Object?>) {
      throw const FormatException('Malformed page text JSON fields.');
    }
    if (rawBoxes.length != text.length * 4) {
      throw FormatException(
        'Expected ${text.length * 4} box coordinates for ${text.length} code units, '
        'got ${rawBoxes.length}.',
      );
    }
    final boxes = List<Rect>.generate(text.length, (i) {
      final base = i * 4;
      return Rect.fromLTRB(
        (rawBoxes[base]! as num).toDouble(),
        (rawBoxes[base + 1]! as num).toDouble(),
        (rawBoxes[base + 2]! as num).toDouble(),
        (rawBoxes[base + 3]! as num).toDouble(),
      );
    }, growable: false);
    return PdfPageText(text: text, boxes: boxes);
  } on Object catch (e) {
    throw PdfEngineException(PdfEngineError.internal, 'Invalid page text payload: $e');
  }
}

/// Decodes the UTF-8 JSON returned by `fpv_page_links`.
List<PdfPageLink> decodePageLinksJson(String jsonSource) {
  try {
    final decoded = jsonDecode(jsonSource);
    if (decoded is! List<Object?>) {
      throw const FormatException('Expected a JSON array for page links.');
    }
    final links = <PdfPageLink>[];
    for (final item in decoded) {
      if (item is! Map<String, Object?>) {
        throw const FormatException('Expected a JSON object for each link.');
      }
      final rawRect = item['rect'];
      if (rawRect is! List<Object?> || rawRect.length != 4) {
        throw const FormatException('Malformed link rect.');
      }
      final rect = Rect.fromLTRB(
        (rawRect[0]! as num).toDouble(),
        (rawRect[1]! as num).toDouble(),
        (rawRect[2]! as num).toDouble(),
        (rawRect[3]! as num).toDouble(),
      );
      final uri = item['uri'] as String?;
      final page = (item['page'] as num?)?.toInt();
      final rawTarget = item['target'] as List<Object?>?;
      Offset? target;
      if (rawTarget != null && rawTarget.length >= 2) {
        target = Offset((rawTarget[0]! as num).toDouble(), (rawTarget[1]! as num).toDouble());
      }
      links.add(PdfPageLink(rect: rect, uri: uri, pageIndex: page, target: target));
    }
    return List<PdfPageLink>.unmodifiable(links);
  } on Object catch (e) {
    throw PdfEngineException(PdfEngineError.internal, 'Invalid page links payload: $e');
  }
}
