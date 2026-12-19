import 'dart:ui' as ui;

import 'package:flutter_pdfview_rust/src/viewer/tile_cache.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

TileKey key(int page, {double scale = 1, bool dark = false}) =>
    TileKey.preview(page: page, scale: scale, dark: dark);

// 10 x 10 pixels take 400 bytes.
Tile tile(TileKey key) => Tile(key, solidImage(10, 10), ui.Rect.zero);

void main() {
  test('evicts and disposes the least recently used tile', () {
    final TileCache cache = TileCache(maxBytes: 800);
    final List<Tile> tiles = <Tile>[for (int i = 0; i < 3; i++) tile(key(i))];
    cache
      ..put(tiles[0])
      ..put(tiles[1])
      ..touch(key(0))
      ..put(tiles[2]);
    expect(cache.contains(key(0)), isTrue);
    expect(cache.contains(key(1)), isFalse);
    expect(tiles[1].image.debugDisposed, isTrue);
    expect(tiles[0].image.debugDisposed, isFalse);
    expect(cache.bytes, 800);
    cache.clear();
    expect(tiles.every((Tile tile) => tile.image.debugDisposed), isTrue);
  });

  test('keeps pinned tiles even over the limit', () {
    final TileCache cache = TileCache(maxBytes: 400)..pinned = <TileKey>{key(0), key(1)};
    cache
      ..put(tile(key(0)))
      ..put(tile(key(1)))
      ..put(tile(key(2)));
    expect(cache.contains(key(0)) && cache.contains(key(1)), isTrue);
    expect(cache.contains(key(2)), isFalse);
    cache.clear();
  });

  test('replacing a tile disposes the old image', () {
    final TileCache cache = TileCache(maxBytes: 4000);
    final Tile old = tile(key(0));
    cache
      ..put(old)
      ..put(tile(key(0)));
    expect(old.image.debugDisposed, isTrue);
    expect(cache.bytes, 400);
    expect(cache.length, 1);
    cache.clear();
  });

  test('knows the tiles of a page', () {
    final TileCache cache = TileCache(maxBytes: 4000)
      ..put(tile(key(0)))
      ..put(tile(key(0, scale: 2)))
      ..put(tile(key(1)));
    expect(cache.tilesOf(0), hasLength(2));
    cache.removeWhere((TileKey key) => key.scale == 2);
    expect(cache.tilesOf(0), hasLength(1));
    expect(cache.tilesOf(7), isEmpty);
    cache.clear();
    expect(cache.bytes, 0);
  });
}
