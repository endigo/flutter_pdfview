LaurenzV/hayro at `670292085ab2c33b8e568b285e3cdc9f87a54e25`
(`hayro-font`, Apache-2.0 OR MIT). Workspace fields are expanded for
the engine. Only library sources, runtime assets and licenses are packaged.

Box decoded programs to release spare inflate capacity. FontCache exposes
the total bytes of resolved programs for the engine's page-turn budget.

Apply pr/simple-glyph-map (ed8d5c92) to resolve simple font codes on demand.

Apply final/share-standard-widths (29678ebe) to share Latin width tables.

Compile the upstream character maps at build time into 16-bit string IDs
and byte-indexed encodings. Only visibility changes in the source maps.
Keep the shared upstream width tables. Run cargo test --locked -p hayro-font
--lib to compare every entry and the missing-code fallbacks.

Share one content hash for fonts of at least 1 MiB when the allocation
and face match. The key holds a weak reference so eviction frees the font.

FontCache::for_rendering omits ToUnicode maps used solely for extraction.
CID fonts with a substitute program still need Unicode to select glyphs.
The ordinary font cache continues to resolve all maps.

OutlineGlyph::glyph_key hashes the same fields as GlyphIdentifier by
reference, avoiding a font program clone for every glyph lookup.

A character that the substitute of a font that is not embedded lacks is drawn
with another font, found with `FontQuery::Character`. A glyph ID above 16 bits
names that font and the glyph in it. The rest of the text keeps its style.

Glyph IDs of such a TrueType font without usable `ToUnicode` data are read in
the order that Arial, Times New Roman and Courier New share. An ID that is not
known shows nothing instead of the glyph that has this ID in the substitute.
