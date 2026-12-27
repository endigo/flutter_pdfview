Based on hayro-interpret 0.10.0 from crates.io (Apache-2.0 OR MIT).
The instruction loop and its helpers in context, interpret and x_object
take a device trait object so text extraction, scan detection, ordinary
rendering, Type 3 shapes and stencil patterns share the same interpreter.
For glyph runs, only build the paint and stroke properties the chosen
draw mode uses. Move the path paint into the single draw instead of
cloning it. The order of draw calls is unchanged.
The manifest omits the two extraction examples and the image dev dependency.
Native builds add a path dependency on pdfview-parallel.
Borrow the transfer function and build only the selected paint. Visibility,
font size, rise and horizontal scale are constant within a text string.

Cache exact four-byte DeviceCMYK colours in a small direct-mapped table per
thread. Mesh subdivisions repeatedly ask for the same rounded colours.
On native targets split large four-channel ICC image transforms into whole
pixels using the engine's existing bounded executor, including inside forms.
A standalone upstream patch could take the executor as an optional callback.
The same queue handles large RGB profile transforms, including in-place ones.

PageCache is an opt-in, one-page display list for a fixed interpreter setup.
It records paint calls during the normal first render. The replay uses the
original sequence of transforms, reruns clip elimination and hairline tests
in device space and keeps the font's positioned outline glyphs. Recording
stops on patterns, Shading operators, colours with more than four components,
transparency groups, soft masks, Type 3 text, inline images, stencils, unsupported
image state or more than 512 KiB of commands including reserved capacity.
Keep samples of one unmasked, resolution-independent image (16 KiB to
3 MiB as RGB) by paint occurrence. This bounds the retained buffer while
another image is decoded and avoids spending the slot on small icons.

Device::defers_hairlines lets a recorder receive the original fill geometry.
Both display lists use fill_hairline with the current transform on replay.
InterpreterCache forwards the decoded font program byte count from hayro-font.

The packaged copy omits registry metadata, Cargo.lock, Cargo.toml.orig,
README files and CHANGELOG. The manifest drops the generated header, authors
and readme fields.
