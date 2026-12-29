LaurenzV/hayro at `670292085ab2c33b8e568b285e3cdc9f87a54e25`
(`hayro-interpret`, Apache-2.0 OR MIT). Workspace fields are expanded for
the engine. Only library sources, runtime assets and licenses are packaged.

Use one interpreter for the engine's rendering, scan, path and text devices
through dynamic dispatch. Forward the font program size for cache eviction.

PageCache records at most 512 KiB of commands for a single page with fixed
settings. Replay repeats matrix operations in their original order and tests
clips and fill hairlines at the new scale. Keep at most one unmasked image
of 16 KiB to 3 MiB, excluding resolution-dependent samples. Unsupported
state or commands discard the list during the first draw. The engine's
path-only recorder defers the same hairline test until it has a transform.

Distinguish form and pattern boundaries from explicit clip operators.
Preserve that distinction during replay and Type 3 interpretation.

Keep moxcms 0.8.2 for the released CMYK output. Full-size DCT samples
can be replayed at any resolution. JPX remains resolution dependent.

Use the engine's bounded executor for large native RGB and CMYK profile
transforms, including in-place RGB. A 1024-entry thread-local cache keyed
by all four input bytes avoids repeated DeviceCMYK mesh conversions.

InterpreterCache::for_rendering selects the painting-only font cache.
Text extraction uses the full interpreter cache.
