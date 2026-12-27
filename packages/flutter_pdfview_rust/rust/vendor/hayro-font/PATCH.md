Based on the crates.io release of hayro-font 0.6.0 (Apache-2.0 OR MIT).
The maps from src/generated are in tables with their entries unchanged.
Only their declarations changed to slices, read by build.rs and the tests.
The build compiles the same perfect hashes over glyph names with 16-bit
string IDs and values. Byte encodings use direct indexes and the reverse
Unicode map uses sorted pairs. The conversion checks that every width and
code fits exactly. src/generated.rs reads the tables, and standard_font.rs
converts the widths back to f32. Font programs and licenses are unchanged.
For an exact standard font without a program advance, skip looking up
the same width twice to stretch the glyph to its own width.

Run `cargo test --release --locked -p hayro-font --lib` from the engine
workspace to check every entry, including missing codes and WinAnsi fallback.

Cargo discovers build.rs in place of upstream’s build = false. The build uses
phf_generator and the library uses phf_shared in place of phf macros.
FontCache::program_bytes sums the buffers of successfully loaded programs.
Embedded programs use boxed slices so spare decompression capacity is released.
For programs of at least 1 MiB, src/program/mod.rs shares one content hash
between renderers using the same allocation and face index. A weak reference
prevents address reuse from matching and lets the font data go on eviction.

The packaged copy omits registry metadata, Cargo.lock, Cargo.toml.orig,
README files and CHANGELOG. The manifest drops the generated header, authors
and readme fields.
