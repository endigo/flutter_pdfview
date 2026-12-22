# Rust (hayro) vs PDFium Comparison Corpus

Deterministic single-feature PDFs and a comparison harness that renders every
page with both the Rust engine (`packages/flutter_pdfview_rust/rust`, C ABI via
`ctypes`) and PDFium (`pypdfium2`), writes an HTML report, and validates against
`expected.json` so CI only fails on new regressions.

## Setup

Create the Python venv under `build/` (ignored by git):

```bash
uv venv build/compare-venv
uv pip install --python build/compare-venv/bin/python pypdfium2==5.16.0 pillow==13.0.0 numpy==2.5.5
```

## Usage

```bash
# Generate the 67 deterministic PDFs into build/compare/pdfs/
build/compare-venv/bin/python scripts/compare/make_pdfs.py

# Build the Rust engine (if needed), compare all pages, write HTML report,
# and fail only on new/worse differences vs scripts/compare/expected.json:
build/compare-venv/bin/python scripts/compare/compare.py --build --check
```

HTML report and rendered PNGs are written to `build/compare/report/index.html`.

Linux CI installs DejaVu and Noto including CJK. The five pages that compare
non-embedded page fonts use separate Linux tolerances for differences in glyph
outlines. Each sample line must also contain ink. A page size mismatch always fails.

After the comparison, run `build/compare-venv/bin/python scripts/compare/mutate.py`
to exercise the native engine on each seed and deterministic mutations. Each seed
runs in its own process with a 15-second timeout. Invalid inputs may be rejected.
A panic, internal error, crash or timeout fails the run.
