LaurenzV/hayro at `670292085ab2c33b8e568b285e3cdc9f87a54e25`
(`hayro-syntax`, Apache-2.0 OR MIT). Workspace fields are expanded for
the engine. Only library sources, runtime assets and licenses are packaged.

Share the decoded content between the limits check, scan detection and
drawing. Cache a source range for an unfiltered stream and a boxed slice
for decoded or joined streams. This keeps Page covariant. The engine counts
only the additional storage and retires the page tree at 64 MiB. Resolve Resources once
per page so all these passes can borrow the same dictionaries.

Apply pr/share-brotli-decoder (eee984f0) to share the Brotli decoder with
the predefined CMaps on std builds.

Refuse Brotli streams that expand beyond 256 MiB. Upstream has no limit, so
a PDF of 2 KB could take gigabytes, already while its xref stream is read.

Back out scaled DCT decoding (13bdb8a7) and the corresponding zune-jpeg
feature. Full-resolution samples preserve thin scan detail and agree with
the engine's CMYK and custom Decode paths at every zoom.

Resolve the effective media box, crop box and rotation once at page-tree
construction. The page then owns only the resolved values and resources.
Layout, rendering, links and text all use the same geometry.

Fill the raw Flate recovery dictionary in small blocks so a 32 KiB array
of zeros need not ship in read-only data.

Use one stable sort for dictionary offsets, with a comparator for the
abbreviation pass and another for key order. Equal keys retain input order.

Ignore empty media and crop boxes, and a crop box outside the media box.

Open a document whose crypt filters leave strings and streams alone without
its password. Only its attachments stay encrypted.
