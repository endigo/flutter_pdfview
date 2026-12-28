LaurenzV/hayro at `670292085ab2c33b8e568b285e3cdc9f87a54e25`
(`hayro`, Apache-2.0 OR MIT). Workspace fields are expanded for
the engine. Only library sources, runtime assets and licenses are packaged.

RenderCache forwards decoded font bytes and opts into one page of
hayro-interpret recording. The engine evicts this on page and settings changes.

Apply final/offscreen-glyphs (0a7cb595) from the local hayro clone to skip
glyph masks outside the viewport before rasterization.
