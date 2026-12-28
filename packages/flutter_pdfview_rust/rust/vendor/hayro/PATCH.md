Based on hayro 0.10.0 from crates.io (Apache-2.0 OR MIT). The render
example is omitted.

Reject offscreen glyphs before allocating a raster or recording a textured
rectangle. A miss uses the outline's control box with a pixel of slack for
subpixel snapping. A cache hit has exact integer bounds. No change to
hinting, glyph cache keys or the rasterizer.

RenderCache::cache_page opts into hayro-interpret's one-page recording.
The caller clears it on eviction and when interpreter settings change.
RenderCache forwards the interpreter’s decoded font byte count for eviction.

The packaged copy omits registry metadata, Cargo.lock, Cargo.toml.orig,
README files and CHANGELOG. The manifest drops the generated header, authors
and readme fields.
