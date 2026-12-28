LaurenzV/hayro at `670292085ab2c33b8e568b285e3cdc9f87a54e25`
(`hayro`, Apache-2.0 OR MIT). Workspace fields are expanded for
the engine. Only library sources, runtime assets and licenses are packaged.

RenderCache forwards decoded font bytes and opts into one page of
hayro-interpret recording. The engine evicts this on page and settings changes.

Apply final/offscreen-glyphs (0a7cb595) from the local hayro clone to skip
glyph masks outside the viewport before rasterization.

Use the original antialiasing for form and pattern boundaries and the
2.10 rectangle traversal for solid strokes. Dashed strokes must retain
their PDF starting point and direction.

RenderCache selects InterpreterCache::for_rendering to avoid building
Unicode extraction tables while drawing.

After the offscreen-glyph change, hash outline identities by reference.
For a glyph whose snapped origin is outside the tile, cache the transformed
control box until a tile intersects it. Use the exact path bounds for
rasterization. The origin includes the integer translation only, with the
fractional offset already in the path transform.

Pass owned channel buffers to the resizer. Once a smaller plane is ready
its full-size source can be freed before expanding the result to RGBA.
This preserves the Hermite filter and the order of premultiplication.

On ARM64 and WebAssembly, large opaque DeviceRGB JPEGs with a near-uniform reduction can
feed the vertical Hermite filter in strips. Keep the same Q15 rounding and
horizontal pic-scale pass. Retain the original sampling coordinates for
tiles and compare the result against the full-image path when updating
pic-scale or zune-jpeg.
Without a reduction, the same opaque photographs decode directly to
four channels to avoid a second full-resolution buffer during expansion.
