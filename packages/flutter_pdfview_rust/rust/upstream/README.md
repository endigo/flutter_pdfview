# Patches for hayro 0.10

Not part of the build. They fix what the engine cannot fix through hayro's public API,
and apply with `patch -p1` in a checkout of [hayro](https://github.com/LaurenzV/hayro).

- `hayro-non-isolated-groups.patch`: hayro draws every transparency group into an
  isolated layer, because `Renderer` drops the isolated flag. A non-isolated group that
  is opaque, unmasked and uses the normal blend mode composites exactly like its content
  alone, so it now draws onto the backdrop and its blend modes see the page. Other
  non-isolated groups and knockout groups need a layer that starts from the backdrop,
  which vello_cpu does not offer.
- `hayro-annotation-optional-content.patch`: hayro draws annotations whose `/OC` is
  hidden. The engine works around this by wrapping such appearances in a form that
  carries the `/OC` (see `src/appearance.rs`); with this patch upstream, that wrapper
  can go.
