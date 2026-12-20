import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

/// One entry of a document's outline, also known as its bookmarks or table of
/// contents.
@immutable
class PdfOutlineEntry {
  /// Creates an entry.
  const PdfOutlineEntry({
    required this.title,
    this.pageIndex,
    this.target,
    this.uri,
    this.children = const <PdfOutlineEntry>[],
  });

  /// Builds an entry from its method-channel representation.
  factory PdfOutlineEntry.fromMap(Map<Object?, Object?> map) {
    return PdfOutlineEntry(
      title: map['title'] as String? ?? '',
      pageIndex: (map['pageIndex'] as num?)?.toInt(),
      target: switch (map['target']) {
        [final num x, final num y] => Offset(x.toDouble(), y.toDouble()),
        _ => null,
      },
      uri: map['uri'] as String?,
      children: listFrom(map['children']),
    );
  }

  /// Builds the entries in the method-channel representation [entries].
  static List<PdfOutlineEntry> listFrom(Object? entries) {
    if (entries is! List<Object?>) return const <PdfOutlineEntry>[];
    return List<PdfOutlineEntry>.unmodifiable(
      entries.whereType<Map<Object?, Object?>>().map(PdfOutlineEntry.fromMap),
    );
  }

  /// The text to show.
  final String title;

  /// The zero-based page this entry leads to, or null when it leads nowhere in
  /// this document, as a heading that only groups its [children].
  final int? pageIndex;

  /// The place on the page, when the document names one, in PDF points from the
  /// top left corner of the page as it is shown.
  final Offset? target;

  /// The address this entry opens, if it is a link out of the document.
  final String? uri;

  /// The entries below this one.
  final List<PdfOutlineEntry> children;

  /// Serializes this entry into its method-channel representation.
  Map<String, Object?> toMap() => <String, Object?>{
    'title': title,
    'pageIndex': pageIndex,
    'target': target == null ? null : <double>[target!.dx, target!.dy],
    'uri': uri,
    'children': <Object?>[for (final PdfOutlineEntry child in children) child.toMap()],
  };

  @override
  bool operator ==(Object other) =>
      other is PdfOutlineEntry &&
      other.title == title &&
      other.pageIndex == pageIndex &&
      other.target == target &&
      other.uri == uri &&
      listEquals(other.children, children);

  @override
  int get hashCode => Object.hash(title, pageIndex, target, uri, Object.hashAll(children));

  @override
  String toString() =>
      'PdfOutlineEntry(title: $title, pageIndex: $pageIndex, target: $target, uri: $uri, '
      'children: $children)';
}

/// Implemented by a `PdfViewPlatformController` that can read the outline of a
/// document.
///
/// It is separate from that class, so that implementations written before it
/// keep working. A controller that does not implement it has no outline support.
abstract interface class PdfOutlinePlatformController {
  /// Whether the viewer can read outlines at all.
  Future<bool> isOutlineSupported();

  /// Returns the outline of the open document, empty when it has none.
  ///
  /// Throws an [UnsupportedError] where [isOutlineSupported] is false.
  Future<List<PdfOutlineEntry>> getOutline();
}
