# First-page benchmark on arm64 Android

Run from the checkout with an unlocked Android 7 or newer device that has
authorized this computer for USB debugging. Use Python 3.9 or newer, adb,
an Android NDK, Rust with the `aarch64-linux-android` target and the local
`v2.10.0` tag.

```sh
export ANDROID_NDK_HOME=/path/to/android-ndk
python3 scripts/bench/phone.py path/to/pdfs --runs 6 --output phone-results.jsonl
```

Pass any number of files and directories. Directories are searched recursively.
Use readable PDFs that open without a password. Add `--serial SERIAL` to pick
a device, or `--edge1024` to fit the long edge to 1024 pixels. To supply
prebuilt arm64 engines use `--baseline old.so --candidate new.so`.

The script builds the C driver and each missing library in a temporary
directory using the release flags. The baseline comes from the tag, the
candidate from this worktree. It pushes numbered files to a fresh directory
under `/data/local/tmp`, shuffles the files each round and alternates which
engine runs first on each file. Every measurement starts a separate process.
The script pulls the results and removes that directory even if a run fails.
If adb disconnects, check the cleanup error for the directory to remove after
reconnecting. No root access or settings changes are needed.

The default fit is 1080 by 1920 pixels. Each JSON line contains one run.
The summary gives the median of per-file medians and the geometric mean
of paired ratios. Lower times and memory are better.

- `load_ms` covers loading the library and resolving its symbols.
- `first_ms` runs from taking a private file snapshot through the end of
  the first render. The steps are `snapshot_ms`, `parse_ms`, `sizes_ms`
  (page count, sizes, missing fonts, snapshot close and fit), `alloc_ms`
  and `draw_ms`. Drawing includes the lazy loading of fonts and images.
- `copy_ms` separately times allocating and copying one RGBA buffer. This
  proxy excludes Flutter decoding, GPU upload and presentation.
- `zoom_ms` draws a centered viewport at 2.5×. `tiles_ms` sums four
  adjacent tiles up to 512 pixels square at that scale. `next_ms` draws
  the second page at fit size, or is zero for a single-page document.
- `first_kib` and `peak_kib` are process peak RSS after drawing page one
  and at the end. The latter includes the temporary copy buffer. CRC32s cover
  the full RGBA of each stage, combining the four tiles in row order. A
  mismatch calls for inspecting the page.

To repeat one case directly in an adb shell, put the executable, library
and PDF together in a writable directory under `/data/local/tmp` and run
`./phone ./engine.so sample.pdf` from there. The driver prints one JSON line.
