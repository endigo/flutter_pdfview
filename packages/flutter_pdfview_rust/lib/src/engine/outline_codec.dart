import 'dart:convert';
import 'dart:ui' show Offset;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// Decodes the JSON returned by `fpv_outline`.
List<PdfOutlineEntry> decodeOutlineJson(String source) =>
    _entries(jsonDecode(source) as List<Object?>);

List<PdfOutlineEntry> _entries(List<Object?> json) => List<PdfOutlineEntry>.unmodifiable(
  json.cast<Map<String, Object?>>().map(
    (Map<String, Object?> entry) => PdfOutlineEntry(
      title: entry['title']! as String,
      pageIndex: (entry['page'] as num?)?.toInt(),
      target: switch (entry['target']) {
        [final num x, final num y] => Offset(x.toDouble(), y.toDouble()),
        _ => null,
      },
      uri: entry['uri'] as String?,
      children: _entries(entry['children'] as List<Object?>? ?? const <Object?>[]),
    ),
  ),
);
