import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Identifies one rendered image.
@immutable
class TileKey {
  /// The tile at ([column], [row]) of a page drawn at [scale].
  const TileKey({
    required this.page,
    required this.scale,
    required this.dark,
    required this.column,
    required this.row,
  });

  /// The whole page drawn at [scale] as one image.
  const TileKey.preview({required this.page, required this.scale, required this.dark})
    : column = -1,
      row = -1;

  /// The zero-based page.
  final int page;

  /// Device pixels per point.
  final double scale;

  /// Whether the page was drawn inverted.
  final bool dark;

  /// The horizontal pixel offset, or -1 for a preview.
  final int column;

  /// The vertical pixel offset, or -1 for a preview.
  final int row;

  /// Whether this is the whole page in one image.
  bool get isPreview => column < 0;

  @override
  bool operator ==(Object other) =>
      other is TileKey &&
      other.page == page &&
      other.scale == scale &&
      other.dark == dark &&
      other.column == column &&
      other.row == row;

  @override
  int get hashCode => Object.hash(page, scale, dark, column, row);
}

/// A rendered part of a page.
class Tile {
  /// Wraps [image], which covers [region] of the page, in points.
  Tile(this.key, this.image, this.region);

  /// What was rendered.
  final TileKey key;

  /// The pixels. Owned by the cache.
  final ui.Image image;

  /// The part of the page the image covers, in points.
  final ui.Rect region;

  /// The memory the image takes.
  int get bytes => image.width * image.height * 4;
}

/// Keeps rendered tiles up to a memory limit, dropping the least recently used.
///
/// It owns its images: whatever leaves the cache is disposed.
class TileCache {
  /// Creates a cache that holds about [maxBytes] of pixels.
  TileCache({required this.maxBytes});

  /// The memory limit. Only tiles in [pinned] can exceed it.
  int maxBytes;

  /// The tiles on screen. Evicting one would only render it again.
  Set<TileKey> pinned = const <TileKey>{};

  // Insertion order is the LRU order.
  final Map<TileKey, Tile> _tiles = <TileKey, Tile>{};
  final Map<int, Set<TileKey>> _byPage = <int, Set<TileKey>>{};
  int _bytes = 0;

  /// The memory in use.
  int get bytes => _bytes;

  /// The number of tiles held.
  int get length => _tiles.length;

  /// What is held.
  Iterable<TileKey> get keys => _tiles.keys;

  /// Whether [key] is held. Does not count as a use.
  bool contains(TileKey key) => _tiles.containsKey(key);

  /// Marks [key] as just used.
  void touch(TileKey key) {
    final Tile? tile = _tiles.remove(key);
    if (tile != null) _tiles[key] = tile;
  }

  /// The tiles of [page], in no particular order.
  Iterable<Tile> tilesOf(int page) =>
      (_byPage[page] ?? const <TileKey>{}).map((TileKey key) => _tiles[key]!);

  /// Adds [tile], replacing one with the same key, and evicts old tiles.
  void put(Tile tile) {
    _remove(tile.key);
    _tiles[tile.key] = tile;
    (_byPage[tile.key.page] ??= <TileKey>{}).add(tile.key);
    _bytes += tile.bytes;
    trim();
  }

  /// Evicts the least recently used tiles down to [targetBytes] or the limit.
  void trim({int? targetBytes}) {
    final limit = targetBytes ?? maxBytes;
    if (_bytes <= limit) return;
    for (final TileKey key in _tiles.keys.toList()) {
      if (_bytes <= limit) return;
      if (!pinned.contains(key)) _remove(key);
    }
  }

  /// Drops a temporary image unless the viewport adopted it or it was replaced.
  void removeIfUnpinned(Tile tile) {
    if (!pinned.contains(tile.key) && identical(_tiles[tile.key], tile)) _remove(tile.key);
  }

  /// Drops the tiles that [test] selects.
  void removeWhere(bool Function(TileKey key) test) {
    _tiles.keys.where(test).toList().forEach(_remove);
  }

  /// Drops everything.
  void clear() {
    pinned = const <TileKey>{};
    removeWhere((_) => true);
  }

  void _remove(TileKey key) {
    final Tile? tile = _tiles.remove(key);
    if (tile == null) return;
    final Set<TileKey> page = _byPage[key.page]!..remove(key);
    if (page.isEmpty) _byPage.remove(key.page);
    _bytes -= tile.bytes;
    tile.image.dispose();
  }
}
