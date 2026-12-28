Based on vello_cpu 0.4.0 from crates.io (Apache-2.0 OR MIT). The four examples
and the test-only fearless_simd dependency are omitted. Native builds add
a path dependency on pdfview-parallel. The row regions are accessible to the
dispatcher so it can partition them without copying pixels.

Native targets enable the vello_common multithreading feature for thread-safe
gradient tables. After one recording and one bucketing pass, process disjoint
groups of 24 strip rows in the shared bounded executor. Each participant owns
its fine and depth scratch. Limit width and layer count to bound those extra
buffers, and leave small or sparse targets on the original loop. This uses
neither a global Rayon pool nor separate interpretations of the same content.
An upstream version could take a parallel iterator callback for the rows.

The packaged copy omits registry metadata, Cargo.lock, Cargo.toml.orig,
README and CHANGELOG. The manifest drops the generated header and readme field.
