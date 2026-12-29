LaurenzV/hayro at `670292085ab2c33b8e568b285e3cdc9f87a54e25`
(`hayro-jpeg2000`, Apache-2.0 OR MIT). Workspace fields are expanded for
the engine. Only library sources, runtime assets and licenses are packaged.

On native targets decode independent small tiles with pdfview-parallel.
Bound scratch by tile dimensions, components and coding parameters. Each
worker reuses its coefficient buffers. Writes and the inverse component
transform share a lock on the output planes. Unusual streams, subsampling
and WebAssembly use the serial decoder.

Pass the precinct comparator as a function pointer so the three
position-based progression orders share one stable sort.
