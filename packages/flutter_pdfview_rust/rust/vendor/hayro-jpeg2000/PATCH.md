Based on crates.io hayro-jpeg2000 0.6.0, with the library sources, licenses
and profiles from that release. The manifest omits the PNG example
and its image and png dev dependencies. The native build adds a path
dependency on pdfview-parallel and retains all upstream lint settings.

In src/j2c/decode.rs, decode independent, small tiles concurrently on native
builds. Each worker reuses its own coefficient buffers. Only the short final
copy to the shared channel planes takes a lock. The renderer and decoder
share a nonblocking limit on extra threads through pdfview-parallel.
Large tiles and unusual coding parameters retain the serial scratch budget.
If a channel write panics, siblings stop on the poisoned lock and the
worker reports the failed render after joining the helpers.

The packaged copy omits registry metadata, Cargo.lock, Cargo.toml.orig,
README files and CHANGELOG. The manifest drops the generated header, authors
and readme fields.
