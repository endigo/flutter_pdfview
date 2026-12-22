#!/usr/bin/env python3
"""Render a PDF corpus with both the Rust (hayro) engine and PDFium and compare.

Calls the Rust C ABI (packages/flutter_pdfview_rust/rust/include/flutter_pdfview_engine.h)
via ctypes and PDFium via pypdfium2, computes an antialiasing-tolerant diff,
prints a summary table, writes an HTML visual report, and optionally validates
against scripts/compare/expected.json for CI.

Usage:
    build/compare-venv/bin/python scripts/compare/compare.py [options]
"""

from __future__ import annotations

import argparse
import ctypes
import html
import json
import platform
import subprocess
import sys
from dataclasses import asdict, dataclass
from pathlib import Path

import numpy as np
from PIL import Image
import pypdfium2 as pdfium

from make_pdfs import DEFAULT_OUT as DEFAULT_PDFS, generate_all

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
RUST_DIR = REPO_ROOT / "packages" / "flutter_pdfview_rust" / "rust"
DEFAULT_REPORT = REPO_ROOT / "build" / "compare" / "report"
DEFAULT_EXPECTED = SCRIPT_DIR / "expected.json"

PIXEL_THRESHOLD = 16
PASS_DIFF_PIXELS = 25
PASS_DIFF_PCT = 0.05


def default_lib_path() -> Path:
    system = platform.system()
    if system == "Darwin":
        name = "libflutter_pdfview_engine.dylib"
    elif system == "Windows":
        name = "flutter_pdfview_engine.dll"
    else:
        name = "libflutter_pdfview_engine.so"
    return RUST_DIR / "target" / "release" / name


def build_rust_lib() -> Path:
    subprocess.run(
        ["cargo", "build", "--release", "-j", "4", "--manifest-path", str(RUST_DIR / "Cargo.toml")],
        check=True,
    )
    return default_lib_path()


class RustEngine:
    """Thin ctypes wrapper matching include/flutter_pdfview_engine.h (ABI v4)."""

    def __init__(self, lib_path: Path) -> None:
        lib = ctypes.CDLL(str(lib_path.resolve()))
        self.lib = lib

        lib.fpv_abi_version.argtypes = []
        lib.fpv_abi_version.restype = ctypes.c_uint32

        lib.fpv_open.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t]
        lib.fpv_open.restype = ctypes.c_int32

        lib.fpv_close.argtypes = [ctypes.c_int32]
        lib.fpv_close.restype = None

        lib.fpv_page_count.argtypes = [ctypes.c_int32]
        lib.fpv_page_count.restype = ctypes.c_int32

        lib.fpv_page_sizes.argtypes = [ctypes.c_int32, ctypes.POINTER(ctypes.c_float), ctypes.c_size_t]
        lib.fpv_page_sizes.restype = ctypes.c_int32

        lib.fpv_render.argtypes = [
            ctypes.c_int32,
            ctypes.c_int32,
            ctypes.c_float,
            ctypes.c_int32,
            ctypes.c_int32,
            ctypes.c_int32,
            ctypes.c_int32,
            ctypes.c_uint32,
            ctypes.c_uint32,
            ctypes.POINTER(ctypes.c_uint8),
            ctypes.c_size_t,
        ]
        lib.fpv_render.restype = ctypes.c_int32

        version = lib.fpv_abi_version()
        if version != 4:
            raise RuntimeError(f"Expected fpv_abi_version == 4, got {version}")

    def render_pdf(self, pdf_bytes: bytes, scale: float) -> list[tuple[tuple[float, float], Image.Image]]:
        doc = self.lib.fpv_open(pdf_bytes, len(pdf_bytes), None, 0)
        if doc <= 0:
            raise RuntimeError(f"fpv_open failed with error {doc}")
        try:
            count = self.lib.fpv_page_count(doc)
            if count < 0:
                raise RuntimeError(f"fpv_page_count failed with error {count}")
            sizes_arr = (ctypes.c_float * (count * 2))()
            written = self.lib.fpv_page_sizes(doc, sizes_arr, count * 2)
            if written != count * 2:
                raise RuntimeError(f"fpv_page_sizes failed with {written}")

            pages: list[tuple[tuple[float, float], Image.Image]] = []
            for idx in range(count):
                pw = float(sizes_arr[idx * 2])
                ph = float(sizes_arr[idx * 2 + 1])
                w = max(1, round(pw * scale))
                h = max(1, round(ph * scale))
                out_len = w * h * 4
                buf = (ctypes.c_uint8 * out_len)()
                rc = self.lib.fpv_render(doc, idx, ctypes.c_float(scale), 0, 0, w, h, 0, 0, buf, out_len)
                if rc != 0:
                    raise RuntimeError(f"fpv_render(page={idx}) failed with error {rc}")
                arr = np.ctypeslib.as_array(buf).reshape((h, w, 4))
                # Rust renders premultiplied RGBA over opaque white, so RGB is ready.
                img = Image.fromarray(arr[:, :, :3].copy(), mode="RGB")
                pages.append(((pw, ph), img))
            return pages
        finally:
            self.lib.fpv_close(doc)


def render_pdfium(pdf_bytes: bytes, scale: float) -> list[tuple[tuple[float, float], Image.Image]]:
    doc = pdfium.PdfDocument(pdf_bytes)
    try:
        doc.init_forms()
        pages: list[tuple[tuple[float, float], Image.Image]] = []
        for idx in range(len(doc)):
            page = doc[idx]
            pw, ph = page.get_size()
            bitmap = page.render(
                scale=scale,
                draw_annots=True,
                may_draw_forms=True,
                rev_byteorder=True,
                fill_color=(255, 255, 255, 255),
            )
            img = bitmap.to_pil().convert("RGB")
            bitmap.close()
            page.close()
            pages.append(((float(pw), float(ph)), img))
        return pages
    finally:
        doc.close()


def _local_minmax_3x3(arr: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    padded = np.pad(arr, ((1, 1), (1, 1), (0, 0)), mode="edge")
    h, w, _ = arr.shape
    lo = arr.copy()
    hi = arr.copy()
    for dy in range(3):
        for dx in range(3):
            if dy == 1 and dx == 1:
                continue
            shifted = padded[dy : dy + h, dx : dx + w]
            np.minimum(lo, shifted, out=lo)
            np.maximum(hi, shifted, out=hi)
    return lo, hi


def compare_images(
    rust_img: Image.Image, pdfium_img: Image.Image
) -> tuple[int, float, int, float, bool, Image.Image]:
    """Compare two RGB images ignoring 1-pixel antialiasing halos.

    For each pixel, measures how far its color falls outside the 3x3 local
    min/max color range of the other image (symmetrically). Antialiased edge
    pixels lie between foreground and background and score 0; missing, extra,
    recolored, or >=2px shifted content produces a large non-zero error.
    """
    rw, rh = rust_img.size
    pw, ph = pdfium_img.size
    size_mismatch = abs(rw - pw) > 1 or abs(rh - ph) > 1

    w = max(rw, pw)
    h = max(rh, ph)

    def fit(im: Image.Image) -> np.ndarray:
        if im.size == (w, h):
            return np.asarray(im, dtype=np.int16)
        canvas = Image.new("RGB", (w, h), (255, 255, 255))
        canvas.paste(im, (0, 0))
        return np.asarray(canvas, dtype=np.int16)

    r_arr = fit(rust_img)
    p_arr = fit(pdfium_img)

    p_lo, p_hi = _local_minmax_3x3(p_arr)
    r_lo, r_hi = _local_minmax_3x3(r_arr)

    err_r2p = np.maximum(0, np.maximum(p_lo - r_arr, r_arr - p_hi))
    err_p2r = np.maximum(0, np.maximum(r_lo - p_arr, p_arr - r_hi))
    diff_map = np.maximum(err_r2p, err_p2r).max(axis=2)

    raw_diff = np.abs(r_arr - p_arr).max(axis=2)
    raw_mae = float(np.abs(r_arr - p_arr).mean())

    sig_mask = diff_map > PIXEL_THRESHOLD
    aa_mask = (raw_diff > PIXEL_THRESHOLD) & (~sig_mask)

    diff_pixels = int(sig_mask.sum())
    diff_pct = (diff_pixels * 100.0) / (w * h)
    max_diff = int(diff_map.max())

    # Visual diff: faded grayscale PDFium backdrop + red for real diffs + faint cyan for AA-only diffs.
    gray = ((0.299 * p_arr[:, :, 0] + 0.587 * p_arr[:, :, 1] + 0.114 * p_arr[:, :, 2]) * 0.35 + 165).astype(
        np.uint8
    )
    vis = np.stack([gray, gray, gray], axis=2)
    vis[aa_mask] = [170, 225, 240]
    if diff_pixels > 0:
        intensity = np.clip(diff_map[sig_mask] * 1.4, 120, 255).astype(np.uint8)
        vis[sig_mask, 0] = intensity
        vis[sig_mask, 1] = 25
        vis[sig_mask, 2] = 60

    return diff_pixels, diff_pct, max_diff, raw_mae, size_mismatch, Image.fromarray(vis, mode="RGB")


@dataclass
class PageResult:
    key: str
    fixture: str
    page: int
    rust_size: list[int]
    pdfium_size: list[int]
    size_mismatch: bool
    diff_pixels: int
    diff_pct: float
    max_diff: int
    raw_mae: float
    has_diff: bool
    expected_class: str
    expected_notes: str
    ci_status: str
    rust_png: str
    pdfium_png: str
    diff_png: str
    error: str = ""


def write_html_report(results: list[PageResult], out_dir: Path) -> Path:
    counts = {
        "total": len(results),
        "match": sum(1 for r in results if not r.has_diff and not r.error),
        "rust_wrong": sum(1 for r in results if r.expected_class == "rust_wrong"),
        "pdfium_wrong": sum(1 for r in results if r.expected_class == "pdfium_wrong"),
        "acceptable": sum(1 for r in results if r.expected_class == "acceptable"),
        "unclassified": sum(1 for r in results if r.has_diff and r.expected_class in ("", "pass")),
        "ci_fail": sum(1 for r in results if r.ci_status.startswith("FAIL")),
    }

    rows_html: list[str] = []
    cards_html: list[str] = []
    for r in results:
        cls = r.expected_class or ("diff" if r.has_diff else "pass")
        badge = cls
        ci_cls = "ok" if r.ci_status == "OK" else ("warn" if r.ci_status == "IMPROVED" else "fail")
        rows_html.append(
            f"<tr data-cls='{html.escape(cls)}' data-diff='{int(r.has_diff)}'>"
            f"<td><a href='#{html.escape(r.key)}'>{html.escape(r.key)}</a></td>"
            f"<td>{r.rust_size[0]}x{r.rust_size[1]}</td>"
            f"<td>{r.diff_pixels}</td>"
            f"<td>{r.diff_pct:.2f}%</td>"
            f"<td>{r.max_diff}</td>"
            f"<td><span class='badge {html.escape(cls)}'>{html.escape(badge)}</span></td>"
            f"<td><span class='badge {ci_cls}'>{html.escape(r.ci_status)}</span></td>"
            f"<td>{html.escape(r.expected_notes or r.error)}</td>"
            f"</tr>"
        )
        cards_html.append(
            f"<section class='card' id='{html.escape(r.key)}' data-cls='{html.escape(cls)}' data-diff='{int(r.has_diff)}'>"
            f"<div class='card-head'>"
            f"<h3>{html.escape(r.key)}</h3>"
            f"<span class='meta'>Rust {r.rust_size[0]}x{r.rust_size[1]} vs PDFium {r.pdfium_size[0]}x{r.pdfium_size[1]} · "
            f"diff {r.diff_pixels} px ({r.diff_pct:.2f}%) · max {r.max_diff} · raw MAE {r.raw_mae:.2f}</span>"
            f"<span class='badge {html.escape(cls)}'>{html.escape(badge)}</span>"
            f"<span class='badge {ci_cls}'>{html.escape(r.ci_status)}</span>"
            f"</div>"
            + (f"<p class='notes'>{html.escape(r.expected_notes)}</p>" if r.expected_notes else "")
            + (f"<p class='err'>{html.escape(r.error)}</p>" if r.error else "")
            + "<div class='grid'>"
            f"<figure><figcaption>Rust (hayro)</figcaption><img loading='lazy' src='{html.escape(r.rust_png)}'></figure>"
            f"<figure><figcaption>PDFium</figcaption><img loading='lazy' src='{html.escape(r.pdfium_png)}'></figure>"
            f"<figure><figcaption>Diff (red=content, cyan=AA)</figcaption><img loading='lazy' src='{html.escape(r.diff_png)}'></figure>"
            "</div></section>"
        )

    doc = f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Rust (hayro) vs PDFium Comparison Report</title>
<style>
  body {{ font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; margin: 20px; background: #f6f7f9; color: #1d2129; }}
  h1 {{ margin: 0 0 12px; }}
  .summary {{ display: flex; flex-wrap: wrap; gap: 10px; margin-bottom: 16px; }}
  .stat {{ background: #fff; border: 1px solid #dde1e6; border-radius: 6px; padding: 8px 14px; font-size: 13px; }}
  .stat b {{ font-size: 18px; display: block; }}
  .filters {{ margin-bottom: 16px; display: flex; gap: 8px; flex-wrap: wrap; }}
  .filters button {{ padding: 6px 12px; border: 1px solid #c5cbd3; border-radius: 4px; background: #fff; cursor: pointer; }}
  .filters button.active {{ background: #1d4ed8; color: #fff; border-color: #1d4ed8; }}
  table {{ width: 100%; border-collapse: collapse; background: #fff; margin-bottom: 24px; font-size: 13px; }}
  th, td {{ border: 1px solid #e2e6ec; padding: 6px 8px; text-align: left; }}
  th {{ background: #eef1f5; position: sticky; top: 0; }}
  .badge {{ display: inline-block; padding: 2px 7px; border-radius: 4px; font-size: 11px; font-weight: 600; }}
  .badge.pass, .badge.ok {{ background: #dcfce7; color: #166534; }}
  .badge.rust_wrong, .badge.fail, .badge.diff {{ background: #fee2e2; color: #991b1b; }}
  .badge.pdfium_wrong {{ background: #fef3c7; color: #92400e; }}
  .badge.acceptable, .badge.warn {{ background: #e0e7ff; color: #3730a3; }}
  .card {{ background: #fff; border: 1px solid #dde1e6; border-radius: 8px; padding: 14px; margin-bottom: 18px; }}
  .card-head {{ display: flex; align-items: center; gap: 10px; flex-wrap: wrap; margin-bottom: 8px; }}
  .card-head h3 {{ margin: 0; font-size: 16px; }}
  .meta {{ font-size: 12px; color: #525866; }}
  .notes {{ margin: 0 0 10px; font-size: 13px; color: #334155; }}
  .err {{ margin: 0 0 10px; font-size: 13px; color: #b91c1c; font-weight: 600; }}
  .grid {{ display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; }}
  figure {{ margin: 0; text-align: center; }}
  figcaption {{ font-size: 12px; color: #475569; margin-bottom: 4px; }}
  figure img {{ max-width: 100%; border: 1px solid #cbd5e1; background: #fff; }}
  .hidden {{ display: none !important; }}
</style>
</head>
<body>
<h1>Rust (hayro) vs PDFium Comparison Report</h1>
<div class="summary">
  <div class="stat"><b>{counts['total']}</b>Pages</div>
  <div class="stat"><b>{counts['match']}</b>Match</div>
  <div class="stat"><b>{counts['rust_wrong']}</b>Rust wrong</div>
  <div class="stat"><b>{counts['pdfium_wrong']}</b>PDFium wrong</div>
  <div class="stat"><b>{counts['acceptable']}</b>Acceptable</div>
  <div class="stat"><b>{counts['unclassified']}</b>Unclassified diff</div>
  <div class="stat"><b>{counts['ci_fail']}</b>CI failures</div>
</div>
<div class="filters">
  <button class="active" onclick="filter('all', this)">All</button>
  <button onclick="filter('diff', this)">Differences only</button>
  <button onclick="filter('rust_wrong', this)">Rust wrong</button>
  <button onclick="filter('pdfium_wrong', this)">PDFium wrong</button>
  <button onclick="filter('acceptable', this)">Acceptable</button>
  <button onclick="filter('pass', this)">Pass</button>
</div>
<table>
  <thead>
    <tr><th>Page</th><th>Size</th><th>Diff px</th><th>Diff %</th><th>Max diff</th><th>Class</th><th>CI</th><th>Notes</th></tr>
  </thead>
  <tbody>
    {''.join(rows_html)}
  </tbody>
</table>
{''.join(cards_html)}
<script>
function filter(mode, btn) {{
  document.querySelectorAll('.filters button').forEach(b => b.classList.remove('active'));
  btn.classList.add('active');
  document.querySelectorAll('tbody tr, section.card').forEach(el => {{
    const cls = el.dataset.cls;
    const isDiff = el.dataset.diff === '1';
    let show = true;
    if (mode === 'diff') show = isDiff;
    else if (mode !== 'all') show = cls === mode;
    el.classList.toggle('hidden', !show);
  }});
}}
</script>
</body>
</html>
"""
    report_path = out_dir / "index.html"
    report_path.write_text(doc, encoding="utf-8")
    return report_path


def evaluate_ci(
    has_diff: bool,
    diff_pct: float,
    size_mismatch: bool,
    expected: dict | None,
) -> tuple[str, str, str]:
    if size_mismatch:
        return ("", "", "FAIL:SIZE")
    if expected is None:
        return ("", "", "FAIL:NEW_DIFF" if has_diff else "OK")

    cls = expected.get("classification", "pass")
    notes = expected.get("notes", "")
    max_pct = expected.get("max_diff_pct")

    if cls == "pass":
        if has_diff or size_mismatch:
            return (cls, notes, "FAIL:REGRESSION")
        return (cls, notes, "OK")

    # Known difference (rust_wrong, pdfium_wrong, acceptable)
    if not has_diff and not size_mismatch:
        return (cls, notes, "IMPROVED")
    if max_pct is not None and diff_pct > max_pct:
        return (cls, notes, f"FAIL:WORSE>{max_pct:.2f}%")
    return (cls, notes, "OK")


def missing_system_text(fixture: str, image: Image.Image, scale: float) -> bool:
    # The samples have different outlines across platforms. Each line below
    # the heading must still contain ink, including the CJK and Type0 runs.
    if fixture == "text_cjk_system":
        lines = [(125, 30)]
    elif fixture == "text_nonembedded_alphabets":
        lines = [(y, 18) for y in (170, 144, 108, 82, 46)]
    else:
        return False
    gray = np.asarray(image.convert("L"))
    for baseline, size in lines:
        start = image.height - round((baseline + size) * scale)
        stop = image.height - round((baseline - 4) * scale)
        if np.count_nonzero(gray[start:stop] < 160) < 100 * scale**2:
            return True
    return False


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Compare Rust (hayro) and PDFium rendering.")
    parser.add_argument("--pdfs", type=Path, help="Directory with PDFs")
    parser.add_argument("--out", type=Path, default=DEFAULT_REPORT, help="Output directory for report")
    parser.add_argument("--lib", type=Path, default=default_lib_path(), help="Path to Rust cdylib")
    parser.add_argument("--build", action="store_true", help="Build Rust engine with cargo first")
    parser.add_argument("--scale", type=float, default=2.0, help="Render scale in px/pt (default 2.0)")
    parser.add_argument("--expected", type=Path, default=DEFAULT_EXPECTED, help="Expected results JSON")
    parser.add_argument("--check", action="store_true", help="Exit non-zero on unexpected diffs")
    parser.add_argument("--only", nargs="+", help="Compare only matching fixture stems")
    args = parser.parse_args(argv)

    if args.build or not args.lib.exists():
        args.lib = build_rust_lib()

    if args.pdfs is None:
        pdf_files = sorted(generate_all(DEFAULT_PDFS, args.only))
    else:
        pdf_files = sorted(args.pdfs.glob("*.pdf"))
        if args.only:
            only_set = set(args.only)
            pdf_files = [p for p in pdf_files if p.stem in only_set]
    if not pdf_files:
        raise SystemExit(f"No PDFs found in {args.pdfs}")

    expected_map: dict[str, dict] = {}
    if args.expected.exists():
        data = json.loads(args.expected.read_text(encoding="utf-8"))
        expected_map = data.get("pages", {})
        if platform.system() == "Linux":
            for key, maximum in data.get("linux_system_fonts", {}).items():
                expected_map[key] = {
                    **expected_map.get(key, {}),
                    "classification": "acceptable",
                    "max_diff_pct": maximum,
                }

    engine = RustEngine(args.lib)
    img_dir = args.out / "images"
    img_dir.mkdir(parents=True, exist_ok=True)

    results: list[PageResult] = []
    for pdf_path in pdf_files:
        fixture = pdf_path.stem
        pdf_bytes = pdf_path.read_bytes()
        rust_pages = engine.render_pdf(pdf_bytes, args.scale)
        pdfium_pages = render_pdfium(pdf_bytes, args.scale)
        if len(rust_pages) != len(pdfium_pages):
            raise RuntimeError(f"{fixture}: page count mismatch Rust={len(rust_pages)} PDFium={len(pdfium_pages)}")

        for page_idx, ((_, r_img), (_, p_img)) in enumerate(zip(rust_pages, pdfium_pages)):
            key = f"{fixture}:p{page_idx}"
            diff_px, diff_pct, max_diff, raw_mae, size_mismatch, vis_img = compare_images(r_img, p_img)
            has_diff = size_mismatch or (diff_px > PASS_DIFF_PIXELS and diff_pct > PASS_DIFF_PCT)

            r_rel = f"images/{fixture}_p{page_idx}_rust.png"
            p_rel = f"images/{fixture}_p{page_idx}_pdfium.png"
            d_rel = f"images/{fixture}_p{page_idx}_diff.png"
            r_img.save(args.out / r_rel)
            p_img.save(args.out / p_rel)
            vis_img.save(args.out / d_rel)

            exp_cls, exp_notes, ci_status = evaluate_ci(
                has_diff, diff_pct, size_mismatch, expected_map.get(key)
            )
            if missing_system_text(fixture, r_img, args.scale):
                ci_status = "FAIL:MISSING_TEXT"
            results.append(
                PageResult(
                    key=key,
                    fixture=fixture,
                    page=page_idx,
                    rust_size=list(r_img.size),
                    pdfium_size=list(p_img.size),
                    size_mismatch=size_mismatch,
                    diff_pixels=diff_px,
                    diff_pct=round(diff_pct, 4),
                    max_diff=max_diff,
                    raw_mae=round(raw_mae, 3),
                    has_diff=has_diff,
                    expected_class=exp_cls,
                    expected_notes=exp_notes,
                    ci_status=ci_status,
                    rust_png=r_rel,
                    pdfium_png=p_rel,
                    diff_png=d_rel,
                )
            )

    (args.out / "results.json").write_text(
        json.dumps([asdict(r) for r in results], indent=2) + "\n", encoding="utf-8"
    )
    report_path = write_html_report(results, args.out)

    # Print summary table
    header = f"{'PAGE':32} {'SIZE':9} {'DIFF_PX':>8} {'DIFF_%':>7} {'MAX':>4} {'CLASS':13} {'CI':12}"
    print(header)
    print("-" * len(header))
    for r in results:
        cls_disp = r.expected_class or ("DIFF" if r.has_diff else "pass")
        sz = f"{r.rust_size[0]}x{r.rust_size[1]}"
        print(
            f"{r.key:32} {sz:9} {r.diff_pixels:8d} {r.diff_pct:6.2f}% {r.max_diff:4d} {cls_disp:13} {r.ci_status:12}"
        )

    diffs = sum(1 for r in results if r.has_diff)
    fails = [r for r in results if r.ci_status.startswith("FAIL")]
    print("-" * len(header))
    print(f"Total: {len(results)} pages, {diffs} with differences, {len(fails)} CI failures.")
    print(f"HTML report: {report_path}")

    if args.check and fails:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
