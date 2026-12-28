LaurenzV/hayro at `670292085ab2c33b8e568b285e3cdc9f87a54e25`
(`hayro-jbig2`, Apache-2.0 OR MIT). Workspace fields are expanded for
the engine. Only library sources, runtime assets and licenses are packaged.

Share the embedded segment reader between global data and pages. Keep
one stable segment-number sort for both and standalone files.

Pass one callback per grayscale bitplane. This shares the plane allocation
and XOR loop without dispatching inside the pixel loops.
