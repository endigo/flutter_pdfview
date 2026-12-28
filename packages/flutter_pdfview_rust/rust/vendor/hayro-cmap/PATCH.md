Based on hayro-cmap 0.1.2 from crates.io (Apache-2.0 OR MIT).
Only the storage of the built-in maps changes. src/bcmap/embedded.rs
reuses the engine's zlib-rs instead of linking Brotli and its dictionary.
The same LazyLock expands the entire original bundle on first use.
The PDF parser never accepts the packed format from a document.

To regenerate, install Python Brotli and run
`python tool/pack_cmaps.py <hayro-cmap-0.1.2>/assets/cmaps.brotli`
from the package root. The script verifies the unpacked bytes before writing.
The original maps are from https://github.com/LaurenzV/cmap-resources/tree/hayro
and covered by assets/LICENSE.txt.

Run `cargo test --release --locked -p hayro-cmap --lib` from the engine
workspace to check the original bundle's count, length, CRC and mappings.

The embed-cmaps feature selects zlib-rs with rust-allocator in place of brotli.

The packaged copy omits registry metadata, Cargo.lock, Cargo.toml.orig,
README files and CHANGELOG. The manifest drops the generated header, authors
and readme fields.
