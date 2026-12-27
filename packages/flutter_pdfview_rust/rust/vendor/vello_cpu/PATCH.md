Based on vello_cpu 0.4.0 from crates.io (Apache-2.0 OR MIT). Example
binaries, publication metadata and the test-only dependency are omitted.

Native targets enable the vello_common multithreading feature for thread-safe
gradient tables. After one recording and one bucketing pass, process disjoint
groups of 24 strip rows in the shared bounded executor. Each participant owns
its fine and depth scratch. Limit width and layer count to bound those extra
buffers, and leave small or sparse targets on the original loop. This uses
neither a global Rayon pool nor separate interpretations of the same content.
An upstream version could take a parallel iterator callback for the rows.
