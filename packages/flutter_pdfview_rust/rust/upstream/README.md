# Proposed fix for hayro 0.10

This historical patch targets the 0.10 release. The build uses the sources
in `../vendor`. Each crate's `PATCH.md` lists the changes in use.

- `hayro-non-isolated-groups.patch`: hayro draws every transparency group into an
  isolated layer, because `Renderer` drops the isolated flag. A non-isolated group that
  is opaque, unmasked and uses the normal blend mode composites exactly like its content
  alone, so it now draws onto the backdrop and its blend modes see the page. Other
  non-isolated groups and knockout groups need a layer that starts from the backdrop,
  which vello_cpu does not offer.

Hayro now checks annotation visibility itself (a4f1ad23, #2163). The engine
no longer needs the optional-content patch or the form wrapper.
