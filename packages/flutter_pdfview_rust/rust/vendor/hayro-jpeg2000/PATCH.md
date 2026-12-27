Based on crates.io hayro-jpeg2000 0.6.0, with the library sources, licenses
and profiles from that release. The manifest omits examples and dev dependencies.

In src/j2c/decode.rs, decode independent, small tiles concurrently on native
builds. Each worker reuses its own coefficient buffers. Only the short final
copy to the shared channel planes takes a lock. The renderer and decoder
share a nonblocking limit on extra threads through pdfview-parallel.
Large tiles and unusual coding parameters retain the serial scratch budget.
