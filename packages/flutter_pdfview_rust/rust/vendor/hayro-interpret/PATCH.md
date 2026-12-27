Based on hayro-interpret 0.10.0 from crates.io (Apache-2.0 OR MIT).
The instruction loop and its helpers in context, interpret and x_object
take a device trait object so text extraction, scan detection, ordinary
rendering, Type 3 shapes and stencil patterns share the same interpreter.
For glyph runs, only build the paint and stroke properties the chosen
draw mode uses. Move the path paint into the single draw instead of
cloning it. The device interface and order of draw calls are unchanged.
The upstream example programs and their dev dependency are omitted.
Borrow the transfer function and build only the selected paint. Visibility,
font size, rise and horizontal scale are constant within a text string.

Cache exact four-byte DeviceCMYK colours in a small direct-mapped table per
thread. Mesh subdivisions repeatedly ask for the same rounded colours.
On native targets split large four-channel ICC image transforms into whole
pixels using the engine's existing bounded executor, including inside forms.
A standalone upstream patch could take the executor as an optional callback.
