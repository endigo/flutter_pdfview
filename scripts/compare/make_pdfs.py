#!/usr/bin/env python3
"""Generate a deterministic, license-free corpus of single-feature PDFs.

Each file isolates one PDF feature (annotations with/without appearance streams,
visible signature, AcroForm fields, flags, transparency, shadings/patterns,
page geometry, embedded/standard fonts, Arabic/Chinese text, image encodings,
and optional content) for comparing the Rust (hayro) engine against PDFium.

Usage:
    python3 scripts/compare/make_pdfs.py [--out DIR] [--only NAME ...] [--list]
"""

from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path
from typing import Callable

from pdf_writer import (
    GlyphDef,
    PdfBuilder,
    arabic_glyphs,
    build_ccitt_g3_1d,
    build_ccitt_g4,
    build_cff_font,
    build_jpeg,
    build_truetype_font,
    chinese_glyphs,
    latin_glyphs,
    pdf_hex,
    pdf_str,
    rect_ccw,
    rect_cw,
)

REPO_ROOT = Path(__file__).resolve().parent.parent.parent
DEFAULT_OUT = REPO_ROOT / "build" / "compare" / "pdfs"


def _header(title: str, y: float = 216) -> str:
    return f"0.15 0.15 0.15 rg BT /F1 13 Tf 16 {y:g} Td {pdf_str(title)} Tj ET\n"


def _sample_text_block() -> str:
    return (
        "0 0 0 rg\n"
        "BT /F1 14 Tf 24 140 Td (The quick brown fox jumps over the lazy dog.) Tj ET\n"
        "BT /F1 14 Tf 24 114 Td (Second line of sample body text for markup.) Tj ET\n"
    )


def _add_annot_page(
    title: str,
    body: str,
    make_annots: Callable[[PdfBuilder, int, int], list[int]],
    extra_fonts: dict[str, int] | None = None,
) -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    font_entries = [f"/F1 {f1} 0 R"]
    if extra_fonts:
        for k, v in extra_fonts.items():
            font_entries.append(f"/{k} {v} 0 R")
    res = f"<< /Font << {' '.join(font_entries)} >> >>"
    page_num = pdf.reserve()
    annots = make_annots(pdf, f1, page_num)
    content_id = pdf.add_stream(_header(title) + body)
    annot_refs = " ".join(f"{a} 0 R" for a in annots)
    pdf.set_obj(
        page_num,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 240] "
        f"/Resources {res} /Contents {content_id} 0 R /Annots [{annot_refs}] >>",
    )
    pdf.pages.append(page_num)
    return pdf.build()


# ---------------------------------------------------------------------------
# 1. Annotations WITH appearance streams
# ---------------------------------------------------------------------------


def make_annot_highlight_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        gs = pdf.add_obj("<< /Type /ExtGState /BM /Multiply /ca 0.65 >>")
        ap = pdf.add_form_xobject(
            (0, 0, 175, 18),
            "q /GS1 gs 1 0.95 0.1 rg 0 0 175 18 re f Q",
            resources=f"<< /ExtGState << /GS1 {gs} 0 R >> >>",
        )
        # Highlight over "quick brown fox jumps"
        rect = "48 136 223 154"
        quad = "48 154 223 154 48 136 223 136"
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Highlight /P {page} 0 R /Rect [{rect}] "
            f"/QuadPoints [{quad}] /C [1 0.95 0.1] /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Highlight annotation (with AP)", _sample_text_block(), annots)


def make_annot_underline_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        ap = pdf.add_form_xobject(
            (0, 0, 175, 18),
            "0 0.6 0.1 RG 1.8 w 0 1.5 m 175 1.5 l S",
        )
        rect = "48 136 223 154"
        quad = "48 154 223 154 48 136 223 136"
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Underline /P {page} 0 R /Rect [{rect}] "
            f"/QuadPoints [{quad}] /C [0 0.6 0.1] /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Underline annotation (with AP)", _sample_text_block(), annots)


def make_annot_note_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        ap = pdf.add_form_xobject(
            (0, 0, 24, 24),
            "1 0.85 0.1 rg 0.4 0.3 0 RG 1.2 w "
            "2 4 20 18 re B "
            "5 17 m 19 17 l S 5 13 m 19 13 l S 5 9 m 14 9 l S",
        )
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Text /P {page} 0 R /Rect [40 130 64 154] "
            f"/Name /Comment /Contents (Review comment here) /C [1 0.85 0.1] "
            f"/F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Note / Text annotation (with AP)", _sample_text_block(), annots)


def make_annot_freetext_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        ap = pdf.add_form_xobject(
            (0, 0, 200, 48),
            "0.93 0.96 1 rg 0.15 0.35 0.75 RG 1.5 w 1 1 198 46 re B "
            "0.1 0.2 0.55 rg BT /F1 12 Tf 10 28 Td (FreeText with AP) Tj "
            "0 -16 Td (Second line inside box) Tj ET",
            resources=f"<< /Font << /F1 {f1} 0 R >> >>",
        )
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /FreeText /P {page} 0 R /Rect [40 90 240 138] "
            f"/Contents (FreeText with AP\\nSecond line inside box) "
            f"/DA (/F1 12 Tf 0.1 0.2 0.55 rg) /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("FreeText annotation (with AP)", "", annots)


def make_annot_ink_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        ap = pdf.add_form_xobject(
            (0, 0, 220, 90),
            "0.85 0.1 0.25 RG 3.5 w 1 J 1 j "
            "10 20 m 55 75 l 105 25 l 155 70 l 205 15 l S",
        )
        pts = "50 90 95 145 145 95 195 140 245 85"
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Ink /P {page} 0 R /Rect [40 70 260 160] "
            f"/InkList [[{pts}]] /C [0.85 0.1 0.25] /BS << /W 3.5 >> /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Ink annotation (with AP)", "", annots)


def make_annot_stamp_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        fb = pdf.add_std_font("Helvetica-Bold")
        ap = pdf.add_form_xobject(
            (0, 0, 160, 48),
            "0.92 1 0.92 rg 0.1 0.55 0.2 RG 2.5 w 2 2 156 44 re B "
            "0.1 0.55 0.2 rg BT /FB 20 Tf 22 17 Td (APPROVED) Tj ET",
            resources=f"<< /Font << /FB {fb} 0 R >> >>",
        )
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Stamp /P {page} 0 R /Rect [60 95 220 143] "
            f"/Name /Approved /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Stamp annotation (with AP)", "", annots)


def make_annot_square_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        ap = pdf.add_form_xobject(
            (0, 0, 160, 80),
            "1 0.88 0.88 rg 0.8 0.1 0.1 RG 2.5 w 2 2 156 76 re B",
        )
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Square /P {page} 0 R /Rect [60 80 220 160] "
            f"/C [0.8 0.1 0.1] /IC [1 0.88 0.88] /BS << /W 2.5 >> /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Square annotation (with AP)", "", annots)


def make_annot_circle_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        # Approximate ellipse in [2..158, 2..98] with 4 cubic Bezier curves.
        cx, cy, rx, ry = 80.0, 50.0, 76.0, 46.0
        kx, ky = rx * 0.55228475, ry * 0.55228475
        path = (
            f"0.85 0.92 1 rg 0.1 0.35 0.8 RG 2.5 w "
            f"{cx + rx:g} {cy:g} m "
            f"{cx + rx:g} {cy + ky:g} {cx + kx:g} {cy + ry:g} {cx:g} {cy + ry:g} c "
            f"{cx - kx:g} {cy + ry:g} {cx - rx:g} {cy + ky:g} {cx - rx:g} {cy:g} c "
            f"{cx - rx:g} {cy - ky:g} {cx - kx:g} {cy - ry:g} {cx:g} {cy - ry:g} c "
            f"{cx + kx:g} {cy - ry:g} {cx + rx:g} {cy - ky:g} {cx + rx:g} {cy:g} c B"
        )
        ap = pdf.add_form_xobject((0, 0, 160, 100), path)
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Circle /P {page} 0 R /Rect [60 70 220 170] "
            f"/C [0.1 0.35 0.8] /IC [0.85 0.92 1] /BS << /W 2.5 >> /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Circle annotation (with AP)", "", annots)


def make_annot_line_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        ap = pdf.add_form_xobject(
            (0, 0, 200, 70),
            "0.1 0.5 0.15 RG 0.1 0.5 0.15 rg 2.5 w "
            "10 15 m 182 52 l S "
            "190 54 m 174 58 l 178 44 l h f",
        )
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Line /P {page} 0 R /Rect [40 80 240 150] "
            f"/L [50 95 230 134] /LE [/None /ClosedArrow] /C [0.1 0.5 0.15] "
            f"/BS << /W 2.5 >> /F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Line annotation (with AP)", "", annots)


def make_annot_redact_ap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        fb = pdf.add_std_font("Helvetica-Bold")
        ap = pdf.add_form_xobject(
            (0, 0, 160, 22),
            "0 0 0 rg 0.85 0.1 0.1 RG 1.5 w 0.75 0.75 158.5 20.5 re B "
            "1 1 1 rg BT /FB 11 Tf 42 6 Td (REDACTED) Tj ET",
            resources=f"<< /Font << /FB {fb} 0 R >> >>",
        )
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Redact /P {page} 0 R /Rect [48 134 208 156] "
            f"/IC [0 0 0] /OverlayText (REDACTED) /DA (/FB 11 Tf 1 1 1 rg) "
            f"/F 4 /AP << /N {ap} 0 R >> >>"
        )
        return [a]

    return _add_annot_page("Redact annotation (with AP)", _sample_text_block(), annots)


# ---------------------------------------------------------------------------
# 2. Common annotations WITHOUT appearance streams
# ---------------------------------------------------------------------------


def make_annot_highlight_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Highlight /P {page} 0 R /Rect [48 136 223 154] "
            f"/QuadPoints [48 154 223 154 48 136 223 136] /C [1 0.95 0.1] /CA 0.65 /F 4 >>"
        )
        return [a]

    return _add_annot_page("Highlight annotation (no AP)", _sample_text_block(), annots)


def make_annot_underline_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Underline /P {page} 0 R /Rect [48 136 223 154] "
            f"/QuadPoints [48 154 223 154 48 136 223 136] /C [0 0.6 0.1] /F 4 >>"
        )
        return [a]

    return _add_annot_page("Underline annotation (no AP)", _sample_text_block(), annots)


def make_annot_note_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Text /P {page} 0 R /Rect [40 130 64 154] "
            f"/Name /Note /Contents (Sticky note without AP) /C [1 0.85 0.1] /F 4 >>"
        )
        return [a]

    return _add_annot_page("Note / Text annotation (no AP)", _sample_text_block(), annots)


def make_annot_freetext_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /FreeText /P {page} 0 R /Rect [40 90 240 138] "
            f"/Contents (FreeText without AP) /DA (/F1 12 Tf 0.1 0.2 0.6 rg) "
            f"/C [0.93 0.96 1] /BS << /W 1.5 >> /F 4 >>"
        )
        return [a]

    return _add_annot_page("FreeText annotation (no AP)", "", annots)


def make_annot_ink_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        pts = "50 90 95 145 145 95 195 140 245 85"
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Ink /P {page} 0 R /Rect [40 70 260 160] "
            f"/InkList [[{pts}]] /C [0.85 0.1 0.25] /BS << /W 3.5 >> /F 4 >>"
        )
        return [a]

    return _add_annot_page("Ink annotation (no AP)", "", annots)


def make_annot_stamp_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Stamp /P {page} 0 R /Rect [60 95 220 143] "
            f"/Name /Approved /C [0.1 0.55 0.2] /F 4 >>"
        )
        return [a]

    return _add_annot_page("Stamp annotation (no AP)", "", annots)


def make_annot_square_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Square /P {page} 0 R /Rect [60 80 220 160] "
            f"/C [0.8 0.1 0.1] /IC [1 0.88 0.88] /BS << /W 2.5 >> /F 4 >>"
        )
        return [a]

    return _add_annot_page("Square annotation (no AP)", "", annots)


def make_annot_circle_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Circle /P {page} 0 R /Rect [60 70 220 170] "
            f"/C [0.1 0.35 0.8] /IC [0.85 0.92 1] /BS << /W 2.5 >> /F 4 >>"
        )
        return [a]

    return _add_annot_page("Circle annotation (no AP)", "", annots)


def make_annot_line_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        a = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Line /P {page} 0 R /Rect [40 80 240 150] "
            f"/L [50 95 230 134] /LE [/None /OpenArrow] /C [0.1 0.5 0.15] "
            f"/BS << /W 2.5 >> /F 4 >>"
        )
        return [a]

    return _add_annot_page("Line annotation (no AP)", "", annots)


# ---------------------------------------------------------------------------
# 3. Visible signature
# ---------------------------------------------------------------------------


def make_sig_visible() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    fb = pdf.add_std_font("Helvetica-Bold")
    page = pdf.reserve()

    sig_v = pdf.add_obj(
        "<< /Type /Sig /Filter /Adobe.PPKLite /SubFilter /adbe.pkcs7.detached "
        "/Name (Example Signer) /Reason (Document approval) /Location (Test Lab) "
        "/M (D:20260101120000Z) /ByteRange [0 10 20 10] /Contents <0000> >>"
    )
    ap = pdf.add_form_xobject(
        (0, 0, 240, 72),
        "0.96 0.98 1 rg 0.1 0.3 0.6 RG 1.5 w 1 1 238 70 re B "
        "0.1 0.55 0.25 rg 14 26 20 20 re f "
        "1 1 1 RG 2.2 w 18 35 m 22 30 l 30 42 l S "
        "0 0 0 rg BT /FB 11 Tf 44 50 Td (Digitally signed by Example Signer) Tj ET "
        "0.2 0.2 0.2 rg BT /F1 9 Tf 44 34 Td (Reason: Document approval) Tj "
        "0 -13 Td (Date: 2026-01-01 12:00:00Z) Tj ET",
        resources=f"<< /Font << /F1 {f1} 0 R /FB {fb} 0 R >> >>",
    )
    widget = pdf.add_obj(
        f"<< /Type /Annot /Subtype /Widget /FT /Sig /T (Signature1) /P {page} 0 R "
        f"/Rect [40 85 280 157] /F 132 /V {sig_v} 0 R /AP << /N {ap} 0 R >> >>"
    )
    pdf.catalog_extras["AcroForm"] = (
        f"<< /Fields [{widget} 0 R] /SigFlags 3 /DR << /Font << /Helv {f1} 0 R >> >> >>"
    )
    body = _header("Visible digital signature") + "0 0 0 rg BT /F1 11 Tf 40 172 Td (Signature block:) Tj ET\n"
    cid = pdf.add_stream(body)
    pdf.set_obj(
        page,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 240] "
        f"/Resources << /Font << /F1 {f1} 0 R >> >> /Contents {cid} 0 R /Annots [{widget} 0 R] >>",
    )
    pdf.pages.append(page)
    return pdf.build()


# ---------------------------------------------------------------------------
# 4. Filled form fields (text, checkbox, radio, list, comb)
# ---------------------------------------------------------------------------


def _build_form_pdf(
    title: str,
    page_body: str,
    setup: Callable[[PdfBuilder, int, int, int], tuple[list[int], list[int]]],
    need_appearances: bool | None = None,
    extra_dr: dict[str, int] | None = None,
    quadding: int | None = None,
) -> bytes:
    pdf = PdfBuilder()
    helv = pdf.add_std_font("Helvetica")
    zadb = pdf.add_std_font("ZapfDingbats", encoding=None)
    page = pdf.reserve()
    fields, annots = setup(pdf, helv, zadb, page)
    na = ""
    if need_appearances is True:
        na = " /NeedAppearances true"
    elif need_appearances is False:
        na = " /NeedAppearances false"
    if quadding is not None:
        na += f" /Q {quadding}"
    f_refs = " ".join(f"{f} 0 R" for f in fields)
    extra = "".join(f" /{name} {ref} 0 R" for name, ref in (extra_dr or {}).items())
    pdf.catalog_extras["AcroForm"] = (
        f"<< /Fields [{f_refs}]{na} /DA (/Helv 12 Tf 0 g) "
        f"/DR << /Font << /Helv {helv} 0 R /ZaDb {zadb} 0 R{extra} >> >> >>"
    )
    cid = pdf.add_stream(_header(title) + page_body)
    a_refs = " ".join(f"{a} 0 R" for a in annots)
    pdf.set_obj(
        page,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 240] "
        f"/Resources << /Font << /F1 {helv} 0 R >> >> /Contents {cid} 0 R /Annots [{a_refs}] >>",
    )
    pdf.pages.append(page)
    return pdf.build()


def make_form_text_ap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        ap = pdf.add_form_xobject(
            (0, 0, 190, 26),
            "0.97 0.97 1 rg 0.3 0.3 0.5 RG 1 w 0.5 0.5 189 25 re B "
            "/Tx BMC q 2 2 186 22 re W n 0 g BT /Helv 13 Tf 6 8 Td (Jane Doe) Tj ET Q EMC",
            resources=f"<< /Font << /Helv {helv} 0 R >> >>",
        )
        w = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /P {page} 0 R "
            f"/Rect [90 130 280 156] /V (Jane Doe) /DA (/Helv 13 Tf 0 g) /F 4 "
            f"/MK << /BC [0.3 0.3 0.5] /BG [0.97 0.97 1] >> /AP << /N {ap} 0 R >> >>"
        )
        return [w], [w]

    body = "0 g BT /F1 12 Tf 24 139 Td (Name:) Tj ET\n"
    return _build_form_pdf("Form: text field (with AP)", body, setup)


def make_form_text_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        w = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /P {page} 0 R "
            f"/Rect [90 130 280 156] /V (Jane Doe) /DA (/Helv 13 Tf 0 g) /F 4 "
            f"/MK << /BC [0.3 0.3 0.5] /BG [0.97 0.97 1] >> >>"
        )
        return [w], [w]

    body = "0 g BT /F1 12 Tf 24 139 Td (Name:) Tj ET\n"
    return _build_form_pdf("Form: text field (no AP, NeedAppearances false)", body, setup, need_appearances=False)


def make_form_text_need_ap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        # Field 1: no AP, NeedAppearances true
        w1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /P {page} 0 R "
            f"/Rect [90 140 280 166] /V (Jane Doe) /DA (/Helv 13 Tf 0 g) /F 4 "
            f"/MK << /BC [0.3 0.3 0.5] /BG [0.97 0.97 1] >> >>"
        )
        # Field 2: stale AP ("Old Value") while /V is "Updated Value"
        stale_ap = pdf.add_form_xobject(
            (0, 0, 190, 26),
            "1 0.95 0.95 rg 0.5 0.2 0.2 RG 1 w 0.5 0.5 189 25 re B "
            "/Tx BMC q 2 2 186 22 re W n 0.6 0 0 rg BT /Helv 13 Tf 6 8 Td (Old Value) Tj ET Q EMC",
            resources=f"<< /Font << /Helv {helv} 0 R >> >>",
        )
        w2 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Tx /T (status) /P {page} 0 R "
            f"/Rect [90 92 280 118] /V (Updated Value) /DA (/Helv 13 Tf 0 g) /F 4 "
            f"/MK << /BC [0.3 0.3 0.5] /BG [0.97 0.97 1] >> /AP << /N {stale_ap} 0 R >> >>"
        )
        return [w1, w2], [w1, w2]

    body = (
        "0 g BT /F1 11 Tf 20 149 Td (Missing AP:) Tj ET\n"
        "0 g BT /F1 11 Tf 20 101 Td (Stale AP:) Tj ET\n"
    )
    return _build_form_pdf("Form: text field (NeedAppearances true)", body, setup, need_appearances=True)


def make_form_checkbox_ap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        ap_yes = pdf.add_form_xobject(
            (0, 0, 20, 20),
            "0.95 0.95 0.95 rg 0 0 0 RG 1.2 w 1 1 18 18 re B "
            "0.1 0.5 0.1 RG 2.2 w 4 10 m 8.5 5 l 16 15 l S",
        )
        ap_off = pdf.add_form_xobject(
            (0, 0, 20, 20),
            "0.95 0.95 0.95 rg 0 0 0 RG 1.2 w 1 1 18 18 re B",
        )
        w1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Btn /T (cb_yes) /P {page} 0 R "
            f"/Rect [40 135 60 155] /V /Yes /AS /Yes /F 4 "
            f"/AP << /N << /Yes {ap_yes} 0 R /Off {ap_off} 0 R >> >> >>"
        )
        w2 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Btn /T (cb_off) /P {page} 0 R "
            f"/Rect [40 95 60 115] /V /Off /AS /Off /F 4 "
            f"/AP << /N << /Yes {ap_yes} 0 R /Off {ap_off} 0 R >> >> >>"
        )
        return [w1, w2], [w1, w2]

    body = (
        "0 g BT /F1 12 Tf 70 141 Td (Checked option) Tj ET\n"
        "0 g BT /F1 12 Tf 70 101 Td (Unchecked option) Tj ET\n"
    )
    return _build_form_pdf("Form: checkbox (with AP)", body, setup)


def make_form_checkbox_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        w1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Btn /T (cb_yes) /P {page} 0 R "
            f"/Rect [40 135 60 155] /V /Yes /AS /Yes /F 4 /DA (/ZaDb 14 Tf 0 g) "
            f"/MK << /CA (4) /BC [0 0 0] /BG [0.95 0.95 0.95] >> >>"
        )
        w2 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Btn /T (cb_off) /P {page} 0 R "
            f"/Rect [40 95 60 115] /V /Off /AS /Off /F 4 /DA (/ZaDb 14 Tf 0 g) "
            f"/MK << /CA (4) /BC [0 0 0] /BG [0.95 0.95 0.95] >> >>"
        )
        return [w1, w2], [w1, w2]

    body = (
        "0 g BT /F1 12 Tf 70 141 Td (Checked option) Tj ET\n"
        "0 g BT /F1 12 Tf 70 101 Td (Unchecked option) Tj ET\n"
    )
    return _build_form_pdf("Form: checkbox (no AP, NeedAppearances)", body, setup, need_appearances=True)


def make_form_radio_ap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        # Circle helper in 20x20 box
        k = 8.0 * 0.55228475
        ring = (
            f"18 10 m 18 {10+k:g} {10+k:g} 18 10 18 c {10-k:g} 18 2 {10+k:g} 2 10 c "
            f"2 {10-k:g} {10-k:g} 2 10 2 c {10+k:g} 2 18 {10-k:g} 18 10 c"
        )
        ki = 4.0 * 0.55228475
        dot = (
            f"14 10 m 14 {10+ki:g} {10+ki:g} 14 10 14 c {10-ki:g} 14 6 {10+ki:g} 6 10 c "
            f"6 {10-ki:g} {10-ki:g} 6 10 6 c {10+ki:g} 6 14 {10-ki:g} 14 10 c"
        )
        ap_on = pdf.add_form_xobject((0, 0, 20, 20), f"1 g 0 G 1.2 w {ring} B 0.1 0.3 0.8 rg {dot} f")
        ap_off = pdf.add_form_xobject((0, 0, 20, 20), f"1 g 0 G 1.2 w {ring} B")
        parent = pdf.reserve()
        k1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /Parent {parent} 0 R /P {page} 0 R "
            f"/Rect [40 135 60 155] /AS /ChoiceA /F 4 "
            f"/AP << /N << /ChoiceA {ap_on} 0 R /Off {ap_off} 0 R >> >> >>"
        )
        k2 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /Parent {parent} 0 R /P {page} 0 R "
            f"/Rect [40 95 60 115] /AS /Off /F 4 "
            f"/AP << /N << /ChoiceB {ap_on} 0 R /Off {ap_off} 0 R >> >> >>"
        )
        pdf.set_obj(
            parent,
            f"<< /FT /Btn /Ff 49152 /T (choice) /V /ChoiceA /Kids [{k1} 0 R {k2} 0 R] >>",
        )
        return [parent], [k1, k2]

    body = (
        "0 g BT /F1 12 Tf 70 141 Td (Choice A (selected)) Tj ET\n"
        "0 g BT /F1 12 Tf 70 101 Td (Choice B) Tj ET\n"
    )
    return _build_form_pdf("Form: radio buttons (with AP)", body, setup)


def make_form_radio_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        parent = pdf.reserve()
        k1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /Parent {parent} 0 R /P {page} 0 R "
            f"/Rect [40 135 60 155] /AS /ChoiceA /F 4 /DA (/ZaDb 12 Tf 0 g) "
            f"/MK << /CA (l) /BC [0 0 0] /BG [1 1 1] >> >>"
        )
        k2 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /Parent {parent} 0 R /P {page} 0 R "
            f"/Rect [40 95 60 115] /AS /Off /F 4 /DA (/ZaDb 12 Tf 0 g) "
            f"/MK << /CA (l) /BC [0 0 0] /BG [1 1 1] >> >>"
        )
        pdf.set_obj(
            parent,
            f"<< /FT /Btn /Ff 49152 /T (choice) /V /ChoiceA /Kids [{k1} 0 R {k2} 0 R] >>",
        )
        return [parent], [k1, k2]

    body = (
        "0 g BT /F1 12 Tf 70 141 Td (Choice A (selected)) Tj ET\n"
        "0 g BT /F1 12 Tf 70 101 Td (Choice B) Tj ET\n"
    )
    return _build_form_pdf("Form: radio buttons (no AP, NeedAppearances)", body, setup, need_appearances=True)


def make_form_list_ap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        ap_list = pdf.add_form_xobject(
            (0, 0, 120, 66),
            "1 g 0.3 0.3 0.4 RG 1 w 0.5 0.5 119 65 re B "
            "0.2 0.45 0.85 rg 1 22 118 20 re f "
            "0 g BT /Helv 12 Tf 6 48 Td (Alpha) Tj ET "
            "1 g BT /Helv 12 Tf 6 28 Td (Beta) Tj ET "
            "0 g BT /Helv 12 Tf 6 8 Td (Gamma) Tj ET",
            resources=f"<< /Font << /Helv {helv} 0 R >> >>",
        )
        ap_combo = pdf.add_form_xobject(
            (0, 0, 120, 24),
            "1 g 0.3 0.3 0.4 RG 1 w 0.5 0.5 119 23 re B "
            "0 g BT /Helv 12 Tf 6 7 Td (Two) Tj ET",
            resources=f"<< /Font << /Helv {helv} 0 R >> >>",
        )
        w1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Ch /T (listbox) /P {page} 0 R "
            f"/Rect [30 95 150 161] /Opt [(Alpha) (Beta) (Gamma)] /V (Beta) /I [1] "
            f"/DA (/Helv 12 Tf 0 g) /F 4 /AP << /N {ap_list} 0 R >> >>"
        )
        w2 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /T (combo) /P {page} 0 R "
            f"/Rect [175 137 295 161] /Opt [(One) (Two) (Three)] /V (Two) "
            f"/DA (/Helv 12 Tf 0 g) /F 4 /AP << /N {ap_combo} 0 R >> >>"
        )
        return [w1, w2], [w1, w2]

    body = (
        "0 g BT /F1 11 Tf 30 168 Td (Listbox:) Tj ET\n"
        "0 g BT /F1 11 Tf 175 168 Td (Combobox:) Tj ET\n"
    )
    return _build_form_pdf("Form: list & combo fields (with AP)", body, setup)


def make_form_list_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        w1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Ch /T (listbox) /P {page} 0 R "
            f"/Rect [30 95 150 161] /Opt [(Alpha) (Beta) (Gamma)] /V (Beta) /I [1] "
            f"/DA (/Helv 12 Tf 0 g) /MK << /BC [0.3 0.3 0.4] /BG [1 1 1] >> /F 4 >>"
        )
        w2 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /T (combo) /P {page} 0 R "
            f"/Rect [175 137 295 161] /Opt [(One) (Two) (Three)] /V (Two) "
            f"/DA (/Helv 12 Tf 0 g) /MK << /BC [0.3 0.3 0.4] /BG [1 1 1] >> /F 4 >>"
        )
        return [w1, w2], [w1, w2]

    body = (
        "0 g BT /F1 11 Tf 30 168 Td (Listbox:) Tj ET\n"
        "0 g BT /F1 11 Tf 175 168 Td (Combobox:) Tj ET\n"
    )
    return _build_form_pdf("Form: list & combo fields (no AP, NeedAppearances)", body, setup, need_appearances=True)


def make_form_comb_ap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        # 5 cells of width 32 = 160 pt total
        lines = ["1 g 0 0 0 RG 1 w 0.5 0.5 159 27 re B"]
        for i in range(1, 5):
            lines.append(f"{i * 32} 0.5 m {i * 32} 27.5 l S")
        lines.append("0 g")
        for i, ch in enumerate("12345"):
            lines.append(f"BT /Helv 14 Tf {i * 32 + 12} 9 Td ({ch}) Tj ET")
        ap = pdf.add_form_xobject(
            (0, 0, 160, 28),
            "\n".join(lines),
            resources=f"<< /Font << /Helv {helv} 0 R >> >>",
        )
        # Comb bit = bit 25 (1 << 24 = 16777216)
        w = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 16777216 /MaxLen 5 /T (zip) "
            f"/P {page} 0 R /Rect [80 120 240 148] /V (12345) /DA (/Helv 14 Tf 0 g) /F 4 "
            f"/MK << /BC [0 0 0] /BG [1 1 1] >> /AP << /N {ap} 0 R >> >>"
        )
        return [w], [w]

    body = "0 g BT /F1 12 Tf 24 130 Td (Code:) Tj ET\n"
    return _build_form_pdf("Form: comb field (with AP)", body, setup)


def make_form_quadding_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        fields = [
            _text_widget(
                pdf, page, f"/FT /Tx /T (comb{q}) /Rect [24 {y} 184 {y + 28}] "
                f"/Ff 16777216 /MaxLen 4 /V (A) /Q {q} {_FIELD_BOX}"
            )
            for q, y in enumerate((166, 122, 78))
        ]
        fields.append(_text_widget(
            pdf, page, f"/FT /Ch /T (list) /Rect [200 78 296 194] /Opt [(One) (Two)] {_FIELD_BOX}"
        ))
        return fields, fields

    return _build_form_pdf("Form: comb and list alignment", "", setup, quadding=2)


def make_form_comb_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        w = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 16777216 /MaxLen 5 /T (zip) "
            f"/P {page} 0 R /Rect [80 120 240 148] /V (12345) /DA (/Helv 14 Tf 0 g) /F 4 "
            f"/MK << /BC [0 0 0] /BG [1 1 1] >> >>"
        )
        return [w], [w]

    body = "0 g BT /F1 12 Tf 24 130 Td (Code:) Tj ET\n"
    return _build_form_pdf("Form: comb field (no AP, NeedAppearances)", body, setup, need_appearances=True)


# ---------------------------------------------------------------------------
# 5. Annotation flags: hidden, no-view, print-only
# ---------------------------------------------------------------------------


def _make_flag_pdf(title: str, flags: int, extra_screen_annot: bool = False) -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        red_ap = pdf.add_form_xobject(
            (0, 0, 140, 40),
            "0.9 0.1 0.1 rg 0 0 140 40 re f "
            "1 1 1 rg BT /F1 11 Tf 12 16 Td (MUST NOT SHOW) Tj ET",
            resources=f"<< /Font << /F1 {f1} 0 R >> >>",
        )
        a1 = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Square /P {page} 0 R /Rect [30 100 170 140] "
            f"/F {flags} /AP << /N {red_ap} 0 R >> >>"
        )
        out = [a1]
        if extra_screen_annot:
            # Screen-visible, non-printing annotation (/F 0)
            green_ap = pdf.add_form_xobject(
                (0, 0, 120, 40),
                "0.1 0.65 0.25 rg 0 0 120 40 re f "
                "1 1 1 rg BT /F1 11 Tf 12 16 Td (SCREEN ONLY) Tj ET",
                resources=f"<< /Font << /F1 {f1} 0 R >> >>",
            )
            out.append(
                pdf.add_obj(
                    f"<< /Type /Annot /Subtype /Square /P {page} 0 R /Rect [185 100 305 140] "
                    f"/F 0 /AP << /N {green_ap} 0 R >> >>"
                )
            )
        return out

    body = (
        "0.2 0.45 0.85 rg 30 40 260 32 re f\n"
        "1 1 1 rg BT /F1 11 Tf 42 52 Td (Visible page control bar) Tj ET\n"
    )
    return _add_annot_page(title, body, annots)


def make_flag_hidden() -> bytes:
    return _make_flag_pdf("Annotation flag: Hidden (/F 2)", flags=2)


def make_flag_noview() -> bytes:
    return _make_flag_pdf("Annotation flag: NoView (/F 32)", flags=32)


def make_flag_print_only() -> bytes:
    return _make_flag_pdf("Annotation flag: Print-only (/F 36) + /F 0", flags=36, extra_screen_annot=True)


# ---------------------------------------------------------------------------
# 6. Blend modes, soft masks, transparency groups
# ---------------------------------------------------------------------------


def make_zero_length_caps() -> bytes:
    pdf = PdfBuilder()
    pdf.add_page(
        "24 w 0 0.5 0 RG 1 J 160 120 m 160 120 l S\n"
        "1 0 0 RG 0 J 80 120 m 80 120 l S\n"
        "2 J 240 120 m 240 120 l S\n"
    )
    return pdf.build()


def make_blend_modes() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    modes = [
        "Multiply", "Screen", "Overlay", "Darken",
        "Lighten", "ColorDodge", "ColorBurn", "Difference",
        "Exclusion", "Hue", "Saturation", "Luminosity",
    ]
    gs_map = {}
    for i, mode in enumerate(modes):
        gs_map[mode] = pdf.add_obj(f"<< /Type /ExtGState /BM /{mode} /ca 0.85 >>")
    gs_dict = " ".join(f"/GS{i} {gs_map[m]} 0 R" for i, m in enumerate(modes))

    lines = [_header("Transparency blend modes", y=222)]
    cols = 4
    for i, mode in enumerate(modes):
        c, r = i % cols, i // cols
        x = 16 + c * 74
        y = 152 - r * 66
        lines += [
            "q",
            # Backdrop stripes (cyan + orange)
            f"0.15 0.75 0.9 rg {x} {y} 34 40 re f",
            f"0.95 0.55 0.1 rg {x + 34} {y} 34 40 re f",
            # Overlapping magenta rectangle with blend mode
            f"/GS{i} gs 0.85 0.15 0.65 rg {x + 12} {y + 8} 44 24 re f",
            "Q",
            f"0 g BT /F1 8 Tf {x} {y - 11} Td ({mode}) Tj ET",
        ]
    pdf.add_page(
        "\n".join(lines),
        resources=f"<< /Font << /F1 {f1} 0 R >> /ExtGState << {gs_dict} >> >>",
        extra="/Group << /Type /Group /S /Transparency /CS /DeviceRGB >>",
    )
    return pdf.build()


def make_soft_mask() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")

    # Luminosity soft mask: horizontal gray gradient shading inside a transparency group.
    gray_fn = pdf.add_obj("<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>")
    gray_sh = pdf.add_obj(
        f"<< /ShadingType 2 /ColorSpace /DeviceGray /Coords [20 0 140 0] "
        f"/Extend [true true] /Function {gray_fn} 0 R >>"
    )
    lum_group = pdf.add_form_xobject(
        (20, 40, 140, 160),
        "/SH1 sh",
        resources=f"<< /Shading << /SH1 {gray_sh} 0 R >> >>",
        extra="/Group << /Type /Group /S /Transparency /CS /DeviceGray >>",
    )
    gs_lum = pdf.add_obj(f"<< /Type /ExtGState /SMask << /Type /Mask /S /Luminosity /G {lum_group} 0 R >> >>")

    # Alpha soft mask: nested alpha shapes in a transparency group.
    gs_half = pdf.add_obj("<< /Type /ExtGState /ca 0.5 >>")
    alpha_group = pdf.add_form_xobject(
        (170, 40, 290, 160),
        "0 g 185 55 90 90 re f /GH gs 170 40 120 120 re f",
        resources=f"<< /ExtGState << /GH {gs_half} 0 R >> >>",
        extra="/Group << /Type /Group /S /Transparency /CS /DeviceRGB >>",
    )
    gs_alpha = pdf.add_obj(f"<< /Type /ExtGState /SMask << /Type /Mask /S /Alpha /G {alpha_group} 0 R >> >>")

    lines = [
        _header("Soft masks: Luminosity (L) and Alpha (R)"),
        # Checkerboard backdrop
        "0.82 0.82 0.82 rg",
    ]
    for gx in range(20, 300, 15):
        for gy in range(40, 160, 15):
            if ((gx // 15) + (gy // 15)) % 2 == 0:
                lines.append(f"{gx} {gy} 15 15 re f")
    lines += [
        # Left: luminosity masked vivid red/blue stripes
        "q /GSLum gs 0.9 0.1 0.15 rg 20 40 120 60 re f 0.1 0.25 0.85 rg 20 100 120 60 re f Q",
        # Right: alpha masked green/gold stripes
        "q /GSAlp gs 0.1 0.65 0.25 rg 170 40 120 60 re f 0.9 0.65 0.05 rg 170 100 120 60 re f Q",
        "0 g BT /F1 10 Tf 30 22 Td (Luminosity SMask) Tj ET",
        "0 g BT /F1 10 Tf 188 22 Td (Alpha SMask) Tj ET",
    ]
    pdf.add_page(
        "\n".join(lines),
        resources=f"<< /Font << /F1 {f1} 0 R >> /ExtGState << /GSLum {gs_lum} 0 R /GSAlp {gs_alpha} 0 R >> >>",
        extra="/Group << /Type /Group /S /Transparency /CS /DeviceRGB >>",
    )
    return pdf.build()


def make_transparency_group() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    gs_mul = pdf.add_obj("<< /Type /ExtGState /BM /Multiply /ca 0.65 >>")
    gs_norm = pdf.add_obj("<< /Type /ExtGState /BM /Normal /ca 0.65 >>")

    combos = [
        ("I=F K=F", False, False, 20, 115),
        ("I=T K=F", True, False, 170, 115),
        ("I=F K=T", False, True, 20, 28),
        ("I=T K=T", True, True, 170, 28),
    ]
    xobjs = []
    lines = [_header("Transparency groups: Isolated / Knockout", y=222)]
    for idx, (label, isolated, knockout, x, y) in enumerate(combos):
        i_str = "true" if isolated else "false"
        k_str = "true" if knockout else "false"
        form = pdf.add_form_xobject(
            (0, 0, 120, 68),
            "/GM gs 0.95 0.2 0.2 rg 12 10 62 48 re f "
            "/GN gs 0.95 0.85 0.1 rg 46 10 62 48 re f",
            resources=f"<< /ExtGState << /GM {gs_mul} 0 R /GN {gs_norm} 0 R >> >>",
            extra=f"/Group << /Type /Group /S /Transparency /CS /DeviceRGB /I {i_str} /K {k_str} >>",
        )
        xobjs.append(f"/G{idx} {form} 0 R")
        lines += [
            f"0.15 0.55 0.85 rg {x} {y} 120 68 re f",
            f"q 1 0 0 1 {x} {y} cm /G{idx} Do Q",
            f"0 g BT /F1 9 Tf {x} {y + 71} Td ({label}) Tj ET",
        ]

    pdf.add_page(
        "\n".join(lines),
        resources=f"<< /Font << /F1 {f1} 0 R >> /XObject << {' '.join(xobjs)} >> >>",
        extra="/Group << /Type /Group /S /Transparency /CS /DeviceRGB >>",
    )
    return pdf.build()


# ---------------------------------------------------------------------------
# 7. Shadings and patterns
# ---------------------------------------------------------------------------


def make_shading_axial_radial() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")

    fn_ax = pdf.add_obj("<< /FunctionType 2 /Domain [0 1] /C0 [0.9 0.15 0.1] /C1 [0.1 0.35 0.95] /N 1 >>")
    sh_ax = pdf.add_obj(
        f"<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [25 60 140 175] "
        f"/Extend [true true] /Function {fn_ax} 0 R >>"
    )

    fn1 = pdf.add_obj("<< /FunctionType 2 /Domain [0 1] /C0 [1 0.95 0.2] /C1 [0.9 0.15 0.5] /N 1 >>")
    fn2 = pdf.add_obj("<< /FunctionType 2 /Domain [0 1] /C0 [0.9 0.15 0.5] /C1 [0.1 0.2 0.6] /N 1 >>")
    fn_stitch = pdf.add_obj(
        f"<< /FunctionType 3 /Domain [0 1] /Functions [{fn1} 0 R {fn2} 0 R] "
        f"/Bounds [0.5] /Encode [0 1 0 1] >>"
    )
    sh_rad = pdf.add_obj(
        f"<< /ShadingType 3 /ColorSpace /DeviceRGB /Coords [220 135 6 235 115 62] "
        f"/Extend [true false] /Function {fn_stitch} 0 R >>"
    )

    content = (
        _header("Shadings: Axial (L) and Radial (R)")
        + "q 20 50 125 130 re W n /SH1 sh Q\n"
        + "q 170 50 130 130 re W n /SH2 sh Q\n"
        + "0 g BT /F1 10 Tf 35 30 Td (Type 2 Axial) Tj ET\n"
        + "0 g BT /F1 10 Tf 185 30 Td (Type 3 Radial) Tj ET\n"
    )
    pdf.add_page(
        content,
        resources=f"<< /Font << /F1 {f1} 0 R >> /Shading << /SH1 {sh_ax} 0 R /SH2 {sh_rad} 0 R >> >>",
    )
    return pdf.build()


def make_pattern_tiling() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")

    # Colored tiling pattern (PaintType 1)
    pat_col = pdf.add_stream(
        "0.95 0.95 0.85 rg 0 0 20 20 re f "
        "0.85 0.2 0.2 rg 2 2 8 8 re f "
        "0.15 0.4 0.8 rg 10 10 8 8 re f",
        "/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 1 "
        "/BBox [0 0 20 20] /XStep 20 /YStep 20 /Resources << >>",
    )
    # Uncolored tiling pattern (PaintType 2) - diagonal cross hatch
    pat_uncol = pdf.add_stream(
        "1.5 w 0 0 m 16 16 l S 0 16 m 16 0 l S",
        "/Type /Pattern /PatternType 1 /PaintType 2 /TilingType 1 "
        "/BBox [0 0 16 16] /XStep 16 /YStep 16 /Resources << >>",
    )

    content = (
        _header("Tiling patterns: Colored (L) & Uncolored (R)")
        + "/Pattern cs /P1 scn 20 50 125 130 re f\n"
        + "/CSPat cs 0.1 0.55 0.2 /P2 scn 170 120 130 60 re f\n"
        + "0.65 0.15 0.7 /P2 scn 170 50 130 60 re f\n"
        + "0 G 1 w 20 50 125 130 re S 170 120 130 60 re S 170 50 130 60 re S\n"
        + "0 g BT /F1 10 Tf 30 30 Td (PaintType 1) Tj ET\n"
        + "0 g BT /F1 10 Tf 182 30 Td (PaintType 2) Tj ET\n"
    )
    pdf.add_page(
        content,
        resources=(
            f"<< /Font << /F1 {f1} 0 R >> "
            f"/ColorSpace << /CSPat [/Pattern /DeviceRGB] >> "
            f"/Pattern << /P1 {pat_col} 0 R /P2 {pat_uncol} 0 R >> >>"
        ),
    )
    return pdf.build()


def make_pattern_shading() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    fn = pdf.add_obj("<< /FunctionType 2 /Domain [0 1] /C0 [0.1 0.8 0.5] /C1 [0.55 0.1 0.85] /N 1 >>")
    sh = pdf.add_obj(
        f"<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [30 50 290 180] "
        f"/Extend [true true] /Function {fn} 0 R >>"
    )
    pat = pdf.add_obj(f"<< /Type /Pattern /PatternType 2 /Shading {sh} 0 R >>")

    # Star polygon filled with shading pattern + thick stroked frame using shading pattern
    pts = []
    cx, cy = 160.0, 115.0
    for i in range(10):
        ang = math.radians(90 + i * 36)
        r = 68.0 if i % 2 == 0 else 28.0
        pts.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))
    star = f"{pts[0][0]:.2f} {pts[0][1]:.2f} m " + " ".join(f"{x:.2f} {y:.2f} l" for x, y in pts[1:]) + " h"

    content = (
        _header("Shading pattern (PatternType 2)")
        + f"/Pattern cs /PS scn {star} f\n"
        + "/Pattern CS /PS SCN 8 w 36 45 248 140 re S\n"
    )
    pdf.add_page(
        content,
        resources=f"<< /Font << /F1 {f1} 0 R >> /Pattern << /PS {pat} 0 R >> >>",
    )
    return pdf.build()


# ---------------------------------------------------------------------------
# 8. Rotated and cropped pages
# ---------------------------------------------------------------------------


def make_page_rotated() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    for rot in (90, 180, 270):
        page = pdf.reserve()
        ap = pdf.add_form_xobject(
            (0, 0, 80, 30),
            "1 0.9 0.2 rg 0.6 0.4 0 RG 1.5 w 1 1 78 28 re B "
            "0 g BT /F1 10 Tf 8 11 Td (ANNOT) Tj ET",
            resources=f"<< /Font << /F1 {f1} 0 R >> >>",
        )
        annot = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Square /P {page} 0 R /Rect [110 95 190 125] "
            f"/F 4 /AP << /N {ap} 0 R >> >>"
        )
        # Asymmetric colored corners in PDF user space (MediaBox 300x200)
        body = (
            "0.9 0.2 0.2 rg 10 160 40 30 re f\n"  # PDF top-left: red
            "0.2 0.75 0.25 rg 250 160 40 30 re f\n"  # PDF top-right: green
            "0.2 0.35 0.9 rg 10 10 40 30 re f\n"  # PDF bottom-left: blue
            "0.95 0.75 0.1 rg 250 10 40 30 re f\n"  # PDF bottom-right: yellow
            f"0 g BT /F1 16 Tf 70 150 Td (Rotate {rot}) Tj ET\n"
            "0 g 1.5 w 50 40 m 250 40 l 240 48 l S\n"
        )
        cid = pdf.add_stream(body)
        pdf.set_obj(
            page,
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Rotate {rot} "
            f"/Resources << /Font << /F1 {f1} 0 R >> >> /Contents {cid} 0 R /Annots [{annot} 0 R] >>",
        )
        pdf.pages.append(page)
    return pdf.build()


def make_page_cropped() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")

    # Page 1: non-zero CropBox [40 60 260 260] inside MediaBox [0 0 300 300]
    p1 = pdf.reserve()
    ap1 = pdf.add_form_xobject(
        (0, 0, 90, 26),
        "0.2 0.7 0.3 rg 0 0 90 26 re f 1 g BT /F1 10 Tf 10 9 Td (In CropBox) Tj ET",
        resources=f"<< /Font << /F1 {f1} 0 R >> >>",
    )
    a1 = pdf.add_obj(
        f"<< /Type /Annot /Subtype /Square /P {p1} 0 R /Rect [95 110 185 136] "
        f"/F 4 /AP << /N {ap1} 0 R >> >>"
    )
    c1 = pdf.add_stream(
        # Red border outside crop box (should be clipped out!)
        "0.9 0.1 0.1 rg 0 0 300 55 re f 0 265 300 35 re f 0 0 35 300 re f 265 0 35 300 re f\n"
        # Blue frame right inside crop box [40 60 260 260]
        "0.15 0.35 0.85 RG 3 w 44 64 212 192 re S\n"
        "0 g BT /F1 14 Tf 60 220 Td (Cropped [40 60 260 260]) Tj ET\n"
    )
    pdf.set_obj(
        p1,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /CropBox [40 60 260 260] "
        f"/Resources << /Font << /F1 {f1} 0 R >> >> /Contents {c1} 0 R /Annots [{a1} 0 R] >>",
    )
    pdf.pages.append(p1)

    # Page 2: CropBox + Rotate 90
    p2 = pdf.reserve()
    c2 = pdf.add_stream(
        "0.9 0.1 0.1 rg 0 0 300 45 re f\n"
        "0.1 0.6 0.4 RG 3 w 34 54 192 272 re S\n"
        "0.85 0.2 0.6 rg 45 270 40 40 re f\n"
        "0 g BT /F1 14 Tf 55 180 Td (Cropped + Rot 90) Tj ET\n"
    )
    pdf.set_obj(
        p2,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /CropBox [30 50 230 330] /Rotate 90 "
        f"/Resources << /Font << /F1 {f1} 0 R >> >> /Contents {c2} 0 R >>",
    )
    pdf.pages.append(p2)
    return pdf.build()


# ---------------------------------------------------------------------------
# 9. Fonts: embedded TrueType, CFF, Type 3, non-embedded standard 14
# ---------------------------------------------------------------------------


def make_font_truetype() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")
    glyphs = latin_glyphs()
    ttf_bytes = build_truetype_font(glyphs, family="CorpusTTF", ps_name="CorpusTTF")
    ff2 = pdf.add_stream(ttf_bytes, f"/Length1 {len(ttf_bytes)}", compress=True)
    fd = pdf.add_obj(
        f"<< /Type /FontDescriptor /FontName /CorpusTTF /Flags 32 "
        f"/FontBBox [0 -150 650 850] /ItalicAngle 0 /Ascent 850 /Descent -150 "
        f"/CapHeight 700 /StemV 80 /FontFile2 {ff2} 0 R >>"
    )
    widths = " ".join("650" for _ in range(32, 91))
    font = pdf.add_obj(
        f"<< /Type /Font /Subtype /TrueType /BaseFont /CorpusTTF "
        f"/FirstChar 32 /LastChar 90 /Widths [{widths}] "
        f"/FontDescriptor {fd} 0 R /Encoding /WinAnsiEncoding >>"
    )
    content = (
        _header("Embedded TrueType font (FontFile2)")
        + "0.1 0.2 0.6 rg BT /FT 24 Tf 24 135 Td (TRUETYPE 123) Tj ET\n"
        + "0 0 0 rg BT /FT 16 Tf 24 95 Td (FACE HEART COPY) Tj ET\n"
    )
    pdf.add_page(content, resources=f"<< /Font << /F1 {f_lbl} 0 R /FT {font} 0 R >> >>")
    return pdf.build()


def make_font_cff() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")
    glyphs = latin_glyphs()
    cff_bytes = build_cff_font(glyphs, font_name="CorpusCFF", default_width=650)
    ff3 = pdf.add_stream(cff_bytes, "/Subtype /Type1C", compress=True)
    fd = pdf.add_obj(
        f"<< /Type /FontDescriptor /FontName /CorpusCFF /Flags 32 "
        f"/FontBBox [0 -200 1000 850] /ItalicAngle 0 /Ascent 850 /Descent -200 "
        f"/CapHeight 700 /StemV 80 /FontFile3 {ff3} 0 R >>"
    )
    widths = " ".join("650" for _ in range(32, 91))
    font = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type1 /BaseFont /CorpusCFF "
        f"/FirstChar 32 /LastChar 90 /Widths [{widths}] "
        f"/FontDescriptor {fd} 0 R /Encoding /WinAnsiEncoding >>"
    )
    content = (
        _header("Embedded CFF font (FontFile3 /Type1C)")
        + "0.6 0.1 0.2 rg BT /FC 24 Tf 24 135 Td (CFF TYPE 123) Tj ET\n"
        + "0 0 0 rg BT /FC 16 Tf 24 95 Td (FACE HEART COPY) Tj ET\n"
    )
    pdf.add_page(content, resources=f"<< /Font << /F1 {f_lbl} 0 R /FC {font} 0 R >> >>")
    return pdf.build()


def make_font_type3() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")

    # Four custom Type 3 glyphs: A (d1 monochrome), B (d1 hollow), C (d0 colored!), D (d1 triangle)
    p_a = pdf.add_stream("700 0 50 0 650 700 d1 50 0 m 350 700 l 650 0 l 520 0 l 350 440 l 180 0 l h f 210 180 280 90 re f")
    p_b = pdf.add_stream("700 0 60 0 640 700 d1 60 0 580 700 re 180 120 340 460 re f*")
    p_c = pdf.add_stream(
        "700 0 d0 0.9 0.2 0.1 rg 60 60 580 580 re f 0.1 0.7 0.3 rg 200 200 300 300 re f"
    )
    p_d = pdf.add_stream("700 0 60 0 640 700 d1 60 60 m 640 350 l 60 640 l h f")

    enc = pdf.add_obj("<< /Type /Encoding /Differences [65 /A /B /C /D] >>")
    font = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type3 /FontBBox [0 0 700 700] "
        f"/FontMatrix [0.001 0 0 0.001 0 0] "
        f"/CharProcs << /A {p_a} 0 R /B {p_b} 0 R /C {p_c} 0 R /D {p_d} 0 R >> "
        f"/Encoding {enc} 0 R /FirstChar 65 /LastChar 68 /Widths [700 700 700 700] >>"
    )
    content = (
        _header("PDF Type 3 font (d1 mono + d0 colored)")
        + "0.1 0.3 0.75 rg BT /FT3 44 Tf 30 120 Td (ABCD) Tj ET\n"
        + "0.75 0.15 0.15 rg BT /FT3 28 Tf 30 60 Td (DCBA AB) Tj ET\n"
    )
    pdf.add_page(content, resources=f"<< /Font << /F1 {f_lbl} 0 R /FT3 {font} 0 R >> >>")
    return pdf.build()


def make_font_standard14() -> bytes:
    pdf = PdfBuilder()
    f_helv = pdf.add_std_font("Helvetica")
    f_helvb = pdf.add_std_font("Helvetica-Bold")
    f_times = pdf.add_std_font("Times-Roman")
    f_timesi = pdf.add_std_font("Times-Italic")
    f_cour = pdf.add_std_font("Courier")
    f_sym = pdf.add_std_font("Symbol", encoding=None)
    f_zadb = pdf.add_std_font("ZapfDingbats", encoding=None)

    content = (
        _header("Non-embedded Standard 14 fonts", y=220)
        + "0 g\n"
        + "BT /FH 13 Tf 18 190 Td (Helvetica: Quick brown fox 0123456789) Tj ET\n"
        + "BT /FHB 13 Tf 18 166 Td (Helvetica-Bold: Strong headline text) Tj ET\n"
        + "BT /FT 13 Tf 18 142 Td (Times-Roman: Classic serif typography) Tj ET\n"
        + "BT /FTI 13 Tf 18 118 Td (Times-Italic: Slanted emphasis text) Tj ET\n"
        + "BT /FC 13 Tf 18 94 Td (Courier: Fixed-width 12345) Tj ET\n"
        + "BT /FS 15 Tf 18 66 Td (abgdDWSpm\\261\\245\\345) Tj ET\n"
        + "BT /FZ 15 Tf 18 38 Td (4 8 H I J K L M N a b c) Tj ET\n"
    )
    res = (
        f"<< /Font << /F1 {f_helv} 0 R /FH {f_helv} 0 R /FHB {f_helvb} 0 R "
        f"/FT {f_times} 0 R /FTI {f_timesi} 0 R /FC {f_cour} 0 R "
        f"/FS {f_sym} 0 R /FZ {f_zadb} 0 R >> >>"
    )
    pdf.add_page(content, resources=res)
    return pdf.build()


# ---------------------------------------------------------------------------
# 10. Arabic and Chinese text (Type0 + CIDFontType2 + ToUnicode)
# ---------------------------------------------------------------------------


def _build_tounicode_cmap(gid_to_cp: dict[int, int]) -> bytes:
    entries = "\n".join(f"<{gid:04X}> <{cp:04X}>" for gid, cp in sorted(gid_to_cp.items()))
    return (
        "/CIDInit /ProcSet findresource begin\n"
        "12 dict begin\n"
        "begincmap\n"
        "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
        "/CMapName /Adobe-Identity-UCS def\n"
        "/CMapType 2 def\n"
        "1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n"
        f"{len(gid_to_cp)} beginbfchar\n{entries}\nendbfchar\n"
        "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
    ).encode("ascii")


def _add_type0_cid_font(
    pdf: PdfBuilder,
    glyphs: list,
    name: str,
    encoding: str = "Identity-H",
    vertical: bool = False,
) -> tuple[int, dict[int, int]]:
    ttf = build_truetype_font(glyphs, family=name, ps_name=name)
    ff2 = pdf.add_stream(ttf, f"/Length1 {len(ttf)}", compress=True)
    fd = pdf.add_obj(
        f"<< /Type /FontDescriptor /FontName /{name} /Flags 4 "
        f"/FontBBox [0 -150 1000 850] /ItalicAngle 0 /Ascent 850 /Descent -150 "
        f"/CapHeight 700 /StemV 80 /FontFile2 {ff2} 0 R >>"
    )
    cp_to_gid = {g.codepoint: gid for gid, g in enumerate(glyphs) if g.codepoint >= 0}
    gid_to_cp = {gid: g.codepoint for gid, g in enumerate(glyphs) if g.codepoint >= 0}
    w_entries = " ".join(f"{gid} [{g.width}]" for gid, g in enumerate(glyphs))
    v_part = " /DW2 [880 -1000]" if vertical else ""
    cid_font = pdf.add_obj(
        f"<< /Type /Font /Subtype /CIDFontType2 /BaseFont /{name} "
        f"/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> "
        f"/FontDescriptor {fd} 0 R /CIDToGIDMap /Identity /DW 1000 /W [{w_entries}]{v_part} >>"
    )
    to_uni = pdf.add_stream(_build_tounicode_cmap(gid_to_cp), compress=True)
    type0 = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type0 /BaseFont /{name} /Encoding /{encoding} "
        f"/DescendantFonts [{cid_font} 0 R] /ToUnicode {to_uni} 0 R >>"
    )
    return type0, cp_to_gid


def _cid_hex(text: str, cp_to_gid: dict[int, int]) -> str:
    return "<" + "".join(f"{cp_to_gid[ord(ch)]:04X}" for ch in text) + ">"


def make_text_arabic() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")
    glyphs = arabic_glyphs()
    f_ar, cp_to_gid = _add_type0_cid_font(pdf, glyphs, "CorpusArabic", "Identity-H")

    # Visual left-to-right order of RTL Arabic words: "سلام" (م ا ل س) and "مرحبا" (ا ب ح ر م)
    w1_visual = "\u0645\u0627\u0644\u0633"  # سلام visual order
    w2_visual = "\u0627\u0628\u062D\u0631\u0645"  # مرحبا visual order
    line_visual = w2_visual + " " + w1_visual

    content = (
        _header("Arabic text (Type0 CIDFontType2 + ToUnicode)")
        + f"0.1 0.25 0.45 rg BT /FA 34 Tf 40 130 Td {_cid_hex(line_visual, cp_to_gid)} Tj ET\n"
        + f"0 g BT /FA 22 Tf 120 72 Td {_cid_hex(w1_visual, cp_to_gid)} Tj ET\n"
    )
    pdf.add_page(content, resources=f"<< /Font << /F1 {f_lbl} 0 R /FA {f_ar} 0 R >> >>")
    return pdf.build()


def make_text_chinese() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")
    glyphs = chinese_glyphs()
    f_zh_h, cp_to_gid = _add_type0_cid_font(pdf, glyphs, "CorpusCJKH", "Identity-H", vertical=False)
    f_zh_v, _ = _add_type0_cid_font(pdf, glyphs, "CorpusCJKV", "Identity-V", vertical=True)

    # Page 1: Horizontal CJK (Identity-H)
    c1 = (
        _header("Chinese text: Horizontal (Identity-H)")
        + f"0.15 0.15 0.15 rg BT /FZH 32 Tf 28 135 Td {_cid_hex('中文日月山水王', cp_to_gid)} Tj ET\n"
        + f"0.6 0.1 0.1 rg BT /FZH 26 Tf 28 75 Td {_cid_hex('大王山水日月', cp_to_gid)} Tj ET\n"
    )
    pdf.add_page(c1, resources=f"<< /Font << /F1 {f_lbl} 0 R /FZH {f_zh_h} 0 R >> >>")

    # Page 2: Vertical CJK (Identity-V with DW2)
    c2 = (
        _header("Chinese text: Vertical (Identity-V)")
        + f"0.1 0.2 0.5 rg BT /FZV 28 Tf 220 175 Td {_cid_hex('中文日月', cp_to_gid)} Tj ET\n"
        + f"0.5 0.1 0.2 rg BT /FZV 28 Tf 150 175 Td {_cid_hex('山水王大', cp_to_gid)} Tj ET\n"
    )
    pdf.add_page(c2, resources=f"<< /Font << /F1 {f_lbl} 0 R /FZV {f_zh_v} 0 R >> >>")

    # Page 3: Non-embedded CJK CIDFont (Adobe-GB1 / UniGB-UTF16-H)
    fd_gb = pdf.add_obj(
        "<< /Type /FontDescriptor /FontName /STSong-Light /Flags 4 "
        "/FontBBox [-250 -143 600 857] /ItalicAngle 0 /Ascent 857 /Descent -143 "
        "/CapHeight 700 /StemV 80 >>"
    )
    cid_gb = pdf.add_obj(
        f"<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light "
        f"/CIDSystemInfo << /Registry (Adobe) /Ordering (GB1) /Supplement 2 >> "
        f"/FontDescriptor {fd_gb} 0 R /DW 1000 >>"
    )
    f_zh_ne = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light /Encoding /UniGB-UTF16-H "
        f"/DescendantFonts [{cid_gb} 0 R] >>"
    )
    # 中文测试 in UTF-16BE: 4E2D 6587 6D4B 8BD5
    c3 = (
        _header("Chinese text: Non-embedded CIDFont (GB1)")
        + "0 g BT /FNE 30 Tf 28 125 Td <4E2D65876D4B8BD5> Tj ET\n"
    )
    pdf.add_page(c3, resources=f"<< /Font << /F1 {f_lbl} 0 R /FNE {f_zh_ne} 0 R >> >>")
    return pdf.build()


# ---------------------------------------------------------------------------
# 11. Images: JPEG, CMYK, indexed, 1-bit CCITT, image masks
# ---------------------------------------------------------------------------


def make_image_jpeg() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")
    w, h = 64, 64
    rgb = bytearray(w * h * 3)
    for y in range(h):
        for x in range(w):
            idx = (y * w + x) * 3
            if (x - 32) ** 2 + (y - 32) ** 2 < 18 ** 2:
                r, g, b = 235, 200, 30
            else:
                r = int(x * 255 / (w - 1))
                g = int(y * 255 / (h - 1))
                b = 200 - int((x + y) * 180 / (w + h - 2))
            rgb[idx : idx + 3] = bytes((r, g, b))
    jpeg = build_jpeg(w, h, bytes(rgb))
    img = pdf.add_stream(
        jpeg,
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode",
    )
    content = (
        _header("JPEG image (/DCTDecode /DeviceRGB)")
        + "q 160 0 0 160 80 36 cm /Im1 Do Q\n"
    )
    pdf.add_page(content, resources=f"<< /Font << /F1 {f_lbl} 0 R >> /XObject << /Im1 {img} 0 R >> >>")
    return pdf.build()


def make_image_cmyk() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")

    # 8x4 swatches of pure & mixed CMYK colors
    swatches = [
        (255, 0, 0, 0),    # Cyan
        (0, 255, 0, 0),    # Magenta
        (0, 0, 255, 0),    # Yellow
        (0, 0, 0, 255),    # Black
        (0, 255, 255, 0),  # Red (M+Y)
        (255, 0, 255, 0),  # Green (C+Y)
        (255, 255, 0, 0),  # Blue (C+M)
        (100, 80, 60, 40), # Mid neutral-ish
    ]
    w, h = 64, 32
    raw = bytearray()
    for y in range(h):
        for x in range(w):
            s = swatches[x // 8]
            if y >= 16:
                # Bottom half: 50% tint
                s = tuple(v // 2 for v in s)
            raw += bytes(s)

    im_norm = pdf.add_stream(
        bytes(raw),
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace /DeviceCMYK /BitsPerComponent 8",
        compress=True,
    )
    # Inverted CMYK with /Decode [1 0 1 0 1 0 1 0] (should look identical!)
    inv = bytes(255 - b for b in raw)
    im_inv = pdf.add_stream(
        inv,
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace /DeviceCMYK /BitsPerComponent 8 /Decode [1 0 1 0 1 0 1 0]",
        compress=True,
    )
    content = (
        _header("CMYK images: normal (top) & /Decode [1 0..] (bottom)")
        + "q 260 0 0 64 30 124 cm /Im1 Do Q\n"
        + "q 260 0 0 64 30 40 cm /Im2 Do Q\n"
    )
    pdf.add_page(
        content,
        resources=f"<< /Font << /F1 {f_lbl} 0 R >> /XObject << /Im1 {im_norm} 0 R /Im2 {im_inv} 0 R >> >>",
    )
    return pdf.build()


def make_image_indexed() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")

    palette = bytes([
        220, 30, 30,    # 0 red
        30, 170, 50,    # 1 green
        30, 80, 220,    # 2 blue
        245, 210, 20,   # 3 yellow
        180, 40, 200,   # 4 purple
        20, 190, 200,   # 5 cyan
        240, 120, 20,   # 6 orange
        40, 40, 40,     # 7 dark gray
    ])
    # 8-bit indexed image (32x32)
    w, h = 32, 32
    pix8 = bytes(((x // 4) + (y // 8)) % 8 for y in range(h) for x in range(w))
    im8 = pdf.add_stream(
        pix8,
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace [/Indexed /DeviceRGB 7 {pdf_hex(palette)}] /BitsPerComponent 8",
        compress=True,
    )
    # 4-bit indexed image (32x32, 2 pixels per byte)
    pix4 = bytearray()
    for y in range(h):
        for x in range(0, w, 2):
            c0 = ((x // 4) ^ (y // 4)) % 8
            c1 = (((x + 1) // 4) ^ (y // 4)) % 8
            pix4.append((c0 << 4) | c1)
    im4 = pdf.add_stream(
        bytes(pix4),
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace [/Indexed /DeviceRGB 7 {pdf_hex(palette)}] /BitsPerComponent 4",
        compress=True,
    )

    content = (
        _header("Indexed images: 8-bit (L) and 4-bit (R)")
        + "q 120 0 0 120 25 55 cm /Im8 Do Q\n"
        + "q 120 0 0 120 175 55 cm /Im4 Do Q\n"
    )
    pdf.add_page(
        content,
        resources=f"<< /Font << /F1 {f_lbl} 0 R >> /XObject << /Im8 {im8} 0 R /Im4 {im4} 0 R >> >>",
    )
    return pdf.build()


def make_image_ccitt() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")

    w, h = 64, 64
    rows: list[list[int]] = []
    for y in range(h):
        row = []
        for x in range(w):
            border = x < 4 or x >= w - 4 or y < 4 or y >= h - 4
            cross = (abs(x - 32) < 3 or abs(y - 32) < 3) and 10 <= x < 54 and 10 <= y < 54
            diag = abs(x - y) < 2 and 12 <= x < 52
            checker = 14 <= x < 26 and 14 <= y < 26 and ((x // 3) + (y // 3)) % 2 == 0
            row.append(1 if (border or cross or diag or checker) else 0)
        rows.append(row)

    g3_bytes = build_ccitt_g3_1d(rows)
    g4_bytes = build_ccitt_g4(rows)

    im_g3 = pdf.add_stream(
        g3_bytes,
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode "
        f"/DecodeParms << /K 0 /Columns {w} /Rows {h} /BlackIs1 false >>",
    )
    im_g4 = pdf.add_stream(
        g4_bytes,
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode "
        f"/DecodeParms << /K -1 /Columns {w} /Rows {h} /BlackIs1 true >> /Decode [1 0]",
    )
    content = (
        _header("1-bit CCITT Fax: Group 3 1D (L) & Group 4 (R)")
        + "q 120 0 0 120 25 55 cm /ImG3 Do Q\n"
        + "q 120 0 0 120 175 55 cm /ImG4 Do Q\n"
        + "0 g BT /F1 10 Tf 45 35 Td (G3 1D /K 0) Tj ET\n"
        + "0 g BT /F1 10 Tf 195 35 Td (G4 2D /K -1) Tj ET\n"
    )
    pdf.add_page(
        content,
        resources=f"<< /Font << /F1 {f_lbl} 0 R >> /XObject << /ImG3 {im_g3} 0 R /ImG4 {im_g4} 0 R >> >>",
    )
    return pdf.build()


def make_image_mask() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")

    # 1-bit stencil ImageMask (32x32 circle-plus-ring; 0=paint, 1=transparent by default)
    w, h = 32, 32
    mask_bytes = bytearray()
    for y in range(h):
        byte = 0
        for x in range(w):
            d2 = (x - 15.5) ** 2 + (y - 15.5) ** 2
            paint = (d2 <= 14 ** 2 and d2 >= 9 ** 2) or d2 <= 5 ** 2
            bit = 0 if paint else 1  # default Decode [0 1]: 0 is painted
            byte = (byte << 1) | bit
            if x % 8 == 7:
                mask_bytes.append(byte)
                byte = 0
    im_stencil = pdf.add_stream(
        bytes(mask_bytes),
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ImageMask true /BitsPerComponent 1",
        compress=True,
    )

    # RGB image with 8-bit soft /SMask image XObject
    rgb = bytes([210, 40, 140] * (w * h))
    smask_data = bytes(
        max(0, min(255, int(255 * (1.0 - math.hypot(x - 15.5, y - 15.5) / 16.0))))
        for y in range(h)
        for x in range(w)
    )
    im_smask = pdf.add_stream(
        smask_data,
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace /DeviceGray /BitsPerComponent 8",
        compress=True,
    )
    im_rgb_sm = pdf.add_stream(
        rgb,
        f"/Type /XObject /Subtype /Image /Width {w} /Height {h} "
        f"/ColorSpace /DeviceRGB /BitsPerComponent 8 /SMask {im_smask} 0 R",
        compress=True,
    )

    lines = [_header("ImageMask stencil (L) & Image /SMask (R)")]
    # Striped background behind both images
    lines.append("0.98 0.92 0.65 rg")
    for sy in range(45, 175, 16):
        lines.append(f"20 {sy} 280 8 re f")
    lines += [
        "q 0.85 0.1 0.15 rg 100 0 0 100 30 60 cm /St Do Q",
        "q 0.1 0.3 0.85 rg 50 0 0 50 85 50 cm /St Do Q",
        "q 110 0 0 110 180 55 cm /Sm Do Q",
    ]
    pdf.add_page(
        "\n".join(lines),
        resources=f"<< /Font << /F1 {f_lbl} 0 R >> /XObject << /St {im_stencil} 0 R /Sm {im_rgb_sm} 0 R >> >>",
        extra="/Group << /Type /Group /S /Transparency /CS /DeviceRGB >>",
    )
    return pdf.build()


# ---------------------------------------------------------------------------
# 12. Optional content (OCG layers)
# ---------------------------------------------------------------------------


def make_optional_content() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")
    oc_on = pdf.add_obj("<< /Type /OCG /Name (Visible Layer) >>")
    oc_off = pdf.add_obj("<< /Type /OCG /Name (Hidden Layer) >>")
    pdf.catalog_extras["OCProperties"] = (
        f"<< /OCGs [{oc_on} 0 R {oc_off} 0 R] "
        f"/D << /Name (Default) /BaseState /ON /ON [{oc_on} 0 R] /OFF [{oc_off} 0 R] >> >>"
    )

    page = pdf.reserve()
    ap_off = pdf.add_form_xobject(
        (0, 0, 110, 32),
        "0.85 0.1 0.1 rg 0 0 110 32 re f 1 g BT /F1 10 Tf 8 12 Td (OC OFF ANNOT) Tj ET",
        resources=f"<< /Font << /F1 {f_lbl} 0 R >> >>",
    )
    annot_off = pdf.add_obj(
        f"<< /Type /Annot /Subtype /Square /P {page} 0 R /Rect [185 45 295 77] "
        f"/OC {oc_off} 0 R /F 4 /AP << /N {ap_off} 0 R >> >>"
    )

    content = (
        _header("Optional Content (OCG): ON green, OFF red")
        + "/OC /OCOn BDC\n"
        + "0.15 0.65 0.25 rg 24 115 130 60 re f\n"
        + "1 g BT /F1 11 Tf 34 142 Td (Layer ON) Tj ET\n"
        + "EMC\n"
        + "/OC /OCOff BDC\n"
        + "0.9 0.1 0.1 rg 174 115 125 60 re f\n"
        + "1 g BT /F1 11 Tf 184 142 Td (Layer OFF) Tj ET\n"
        + "EMC\n"
        + "0.2 0.3 0.7 rg 24 45 130 32 re f\n"
        + "1 g BT /F1 10 Tf 34 57 Td (Always visible) Tj ET\n"
    )
    cid = pdf.add_stream(content)
    pdf.set_obj(
        page,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 240] "
        f"/Resources << /Font << /F1 {f_lbl} 0 R >> /Properties << /OCOn {oc_on} 0 R /OCOff {oc_off} 0 R >> >> "
        f"/Contents {cid} 0 R /Annots [{annot_off} 0 R] >>",
    )
    pdf.pages.append(page)
    return pdf.build()


# ---------------------------------------------------------------------------
# Generated appearances: annotations and fields the engine draws itself
# ---------------------------------------------------------------------------


def make_annot_markup_more_noap() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    res = f"<< /Font << /F1 {f1} 0 R >> >>"

    def page(title: str, body: str, annots: list[str]) -> None:
        num = pdf.reserve()
        ids = [pdf.add_obj(a.replace("PAGE", f"{num} 0 R")) for a in annots]
        cid = pdf.add_stream(_header(title) + body)
        refs = " ".join(f"{a} 0 R" for a in ids)
        pdf.set_obj(
            num,
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 240] /Resources {res} "
            f"/Contents {cid} 0 R /Annots [{refs}] >>",
        )
        pdf.pages.append(num)

    page(
        "StrikeOut, Squiggly, Polygon, PolyLine (no AP)",
        _sample_text_block(),
        [
            "<< /Type /Annot /Subtype /StrikeOut /P PAGE /Rect [48 136 223 154] "
            "/QuadPoints [48 154 223 154 48 136 223 136] /C [0.85 0.1 0.1] /F 4 >>",
            "<< /Type /Annot /Subtype /Squiggly /P PAGE /Rect [48 108 200 126] "
            "/QuadPoints [48 126 200 126 48 108 200 108] /C [0.1 0.4 0.9] /F 4 >>",
            "<< /Type /Annot /Subtype /Polygon /P PAGE /Rect [40 20 140 90] "
            "/Vertices [50 30 130 30 120 80 60 70] /C [0 0.5 0] /IC [0.8 1 0.8] "
            "/BS << /W 2 >> /F 4 >>",
            "<< /Type /Annot /Subtype /PolyLine /P PAGE /Rect [170 20 290 90] "
            "/Vertices [180 30 210 80 240 30 280 80] /C [0.5 0 0.5] /BS << /W 3 /S /D /D [6 3] >> /F 4 >>",
        ],
    )
    endings = ["Square", "Circle", "Diamond", "OpenArrow", "ClosedArrow", "Butt", "ROpenArrow", "Slash"]
    lines = []
    for i, (start, end) in enumerate(zip(endings, endings[1:] + endings[:1])):
        y = 180 - i * 20
        lines.append(
            f"<< /Type /Annot /Subtype /Line /P PAGE /Rect [40 {y - 10} 280 {y + 10}] "
            f"/L [60 {y} 260 {y}] /LE [/{start} /{end}] /C [0.1 0.2 0.6] /IC [1 0.8 0.3] "
            f"/BS << /W 1.5 >> /F 4 >>"
        )
    page("Line endings (no AP)", "", lines)
    page(
        "FreeText callout and note icons (no AP)",
        "",
        [
            "<< /Type /Annot /Subtype /FreeText /P PAGE /Rect [20 110 300 190] "
            "/DA (/Helv 11 Tf 0 0 0.6 rg) /Q 1 /C [1 1 0.85] /RD [80 0 0 30] "
            "/CL [40 120 100 130 100 140] /LE /OpenArrow /IT /FreeTextCallout "
            "/Contents (A callout whose text wraps over several lines inside its box.) /F 4 >>",
            "<< /Type /Annot /Subtype /Text /P PAGE /Rect [30 40 50 60] /Name /Comment /C [1 0.8 0] /F 4 >>",
            "<< /Type /Annot /Subtype /Text /P PAGE /Rect [80 40 100 60] /Name /Help /C [0.3 0.7 1] /F 4 >>",
            "<< /Type /Annot /Subtype /Text /P PAGE /Rect [130 40 150 60] /Name /Insert /C [0.9 0.3 0.3] /F 4 >>",
            "<< /Type /Annot /Subtype /Text /P PAGE /Rect [180 40 200 60] /Name /Key /C [0.4 0.8 0.4] /F 4 >>",
            "<< /Type /Annot /Subtype /Text /P PAGE /Rect [230 40 250 60] /Name /Paragraph /F 4 >>",
        ],
    )
    pdf.catalog_extras["AcroForm"] = f"<< /Fields [] /DR << /Font << /Helv {f1} 0 R >> >> >>"
    return pdf.build()


def make_form_text_layout_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        def widget(entries: str) -> int:
            return pdf.add_obj(f"<< /Type /Annot /Subtype /Widget /P {page} 0 R /F 4 {entries} >>")

        box = "/MK << /BC [0.3 0.3 0.5] /BG [0.97 0.97 1] >>"
        fields = [
            widget(f"/FT /Tx /T (left) /Rect [20 170 110 188] /V (Left) /Q 0 {box}"),
            widget(f"/FT /Tx /T (center) /Rect [115 170 205 188] /V (Center) /Q 1 {box}"),
            widget(f"/FT /Tx /T (right) /Rect [210 170 300 188] /V (Right) /Q 2 {box}"),
            widget(
                f"/FT /Tx /T (auto) /Rect [20 140 150 164] /V (Automatic size) /DA (/Helv 0 Tf 0 0 0.7 rg) "
                f"/MK << /BC [0 0 0] >> /BS << /W 1 /S /U >>"
            ),
            widget(
                f"/FT /Tx /T (secret) /Ff 8192 /Rect [160 140 300 164] /V (never shown) "
                f"/MK << /BC [0.6 0 0] /BG [1 0.95 0.95] >> /BS << /W 1 /S /D /D [3 2] >>"
            ),
            widget(
                f"/FT /Tx /T (notes) /Ff 4096 /Rect [20 60 150 134] /DA (/Helv 0 Tf 0 g) "
                f"/V (A multiline field wraps its words and picks a size that fits them all.) "
                f"/MK << /BC [0.2 0.2 0.2] /BG [1 1 0.9] >> /BS << /W 2 /S /B >>"
            ),
            widget(
                f"/FT /Tx /T (rotated) /Rect [270 20 300 134] /V (Rotated 90) /DA (/Helv 9 Tf 0 g) "
                f"/MK << /R 90 /BC [0 0.4 0] /BG [0.9 1 0.9] >> /BS << /W 1 /S /I >>"
            ),
        ]
        parent = pdf.reserve()
        kid = widget(
            f"/Parent {parent} 0 R /Rect [160 60 260 84] {box}"
        )
        pdf.set_obj(parent, f"<< /FT /Tx /T (inherited) /V (From parent) /DA (/Helv 10 Tf 0.5 0 0 rg) /Q 1 /Kids [{kid} 0 R] >>")
        return fields + [parent], fields + [kid]

    return _build_form_pdf("Form: text layout (no AP)", "", setup, need_appearances=False)


def make_form_buttons_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        def widget(entries: str) -> int:
            return pdf.add_obj(f"<< /Type /Annot /Subtype /Widget /P {page} 0 R /F 4 {entries} >>")

        push = widget(
            "/FT /Btn /Ff 65536 /T (send) /Rect [20 160 120 188] /DA (/Helv 11 Tf 1 1 1 rg) "
            "/MK << /BC [0 0.2 0.5] /BG [0.1 0.4 0.8] /CA (Send) >> /BS << /W 2 /S /B >>"
        )
        cross = widget(
            "/FT /Btn /T (cross) /Rect [140 164 160 184] /V /Yes /AS /Yes /DA (/ZaDb 0 Tf 0.7 0 0 rg) "
            "/MK << /BC [0 0 0] /CA (8) >>"
        )
        star = widget(
            "/FT /Btn /T (star) /Rect [170 164 190 184] /V /On /DA (/ZaDb 0 Tf 0 0 0.6 rg) "
            "/MK << /BC [0 0 0] /BG [1 1 0.8] /CA (H) >>"
        )
        group = pdf.reserve()
        radios = [
            widget(
                f"/Parent {group} 0 R /Rect [{220 + 28 * i} 164 {240 + 28 * i} 184] "
                f"/AP << /N << /{state} null /Off null >> >> /MK << /BC [0 0 0] /BG [1 1 1] >>"
            )
            for i, state in enumerate(["A", "B", "C"])
        ]
        kids = " ".join(f"{r} 0 R" for r in radios)
        pdf.set_obj(
            group,
            f"<< /FT /Btn /Ff 49152 /T (choice) /V /B /DA (/ZaDb 0 Tf 0 0.5 0 rg) /Kids [{kids}] >>",
        )
        combo = widget(
            "/FT /Ch /Ff 131072 /T (size) /Rect [20 110 160 134] /V (m) "
            "/Opt [[(s) (Small)] [(m) (Medium)] [(l) (Large)]] /MK << /BC [0 0 0] /BG [1 1 1] >>"
        )
        listbox = widget(
            "/FT /Ch /T (fruit) /Rect [180 40 300 134] /V [(Pear) (Fig)] /Ff 2097152 "
            "/Opt [(Apple) (Pear) (Plum) (Fig) (Kiwi) (Lime) (Date)] /DA (/Helv 11 Tf 0 g) "
            "/MK << /BC [0.3 0.3 0.3] >>"
        )
        fields = [push, cross, star, group, combo, listbox]
        return fields, [push, cross, star, *radios, combo, listbox]

    return _build_form_pdf("Form: buttons and choices (no AP)", "", setup, need_appearances=False)


def make_annot_page_transform_noap() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    fields = []
    for rotate, crop in ((90, ""), (180, ""), (0, "/CropBox [40 30 260 180]")):
        num = pdf.reserve()
        field = pdf.add_obj(
            f"<< /Type /Annot /Subtype /Widget /FT /Tx /T (field{rotate}{len(crop)}) /P {num} 0 R "
            f"/Rect [160 50 250 74] /V (Field) /DA (/Helv 11 Tf 0 g) /F 4 /MK << /BC [0 0 0.6] >> >>"
        )
        fields.append(field)
        ids = [
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Highlight /P {num} 0 R /Rect [70 120 220 140] "
                f"/QuadPoints [70 140 220 140 70 120 220 120] /C [1 0.9 0.1] /F 4 >>"
            ),
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Square /P {num} 0 R /Rect [70 50 150 100] "
                f"/C [0.8 0.1 0.1] /IC [1 0.85 0.85] /BS << /W 3 >> /F 4 >>"
            ),
            field,
        ]
        label = f"Rotate {rotate}" + (" with CropBox" if crop else "")
        cid = pdf.add_stream(
            f"0 g BT /F1 14 Tf 70 160 Td ({label}) Tj ET\n0 g BT /F1 11 Tf 75 126 Td (Highlighted words) Tj ET\n"
        )
        refs = " ".join(f"{a} 0 R" for a in ids)
        pdf.set_obj(
            num,
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] {crop} /Rotate {rotate} "
            f"/Resources << /Font << /F1 {f1} 0 R >> >> /Contents {cid} 0 R /Annots [{refs}] >>",
        )
        pdf.pages.append(num)
    refs = " ".join(f"{f} 0 R" for f in fields)
    pdf.catalog_extras["AcroForm"] = f"<< /Fields [{refs}] /DR << /Font << /Helv {f1} 0 R >> >> >>"
    return pdf.build()


def make_annot_optional_content_noap() -> bytes:
    pdf = PdfBuilder()
    f1 = pdf.add_std_font("Helvetica")
    on = pdf.add_obj("<< /Type /OCG /Name (Shown) >>")
    off = pdf.add_obj("<< /Type /OCG /Name (Hidden) >>")
    pdf.catalog_extras["OCProperties"] = (
        f"<< /OCGs [{on} 0 R {off} 0 R] /D << /ON [{on} 0 R] /OFF [{off} 0 R] >> >>"
    )
    num = pdf.reserve()
    ids = []
    for oc, y, label in ((on, 150, "Shown"), (off, 90, "Hidden")):
        ids.append(
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Square /P {num} 0 R /Rect [150 {y} 290 {y + 40}] "
                f"/C [0 0.3 0.8] /IC [0.8 0.9 1] /BS << /W 2 >> /OC {oc} 0 R /F 4 >>"
            )
        )
        ids.append(
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Widget /FT /Tx /T ({label}) /P {num} 0 R "
                f"/Rect [20 {y + 8} 130 {y + 32}] /V ({label} field) /DA (/Helv 11 Tf 0 g) "
                f"/MK << /BC [0 0 0] >> /OC {oc} 0 R /F 4 >>"
            )
        )
    body = "0 g BT /F1 10 Tf 20 60 Td (Only the top row is on a visible layer.) Tj ET\n"
    cid = pdf.add_stream(_header("Generated appearances on layers") + body)
    refs = " ".join(f"{a} 0 R" for a in ids)
    pdf.set_obj(
        num,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 240] /Resources << /Font << /F1 {f1} 0 R >> >> "
        f"/Contents {cid} 0 R /Annots [{refs}] >>",
    )
    pdf.pages.append(num)
    pdf.catalog_extras["AcroForm"] = (
        f"<< /Fields [{ids[1]} 0 R {ids[3]} 0 R] /DR << /Font << /Helv {f1} 0 R >> >> >>"
    )
    return pdf.build()


def make_text_cjk_system() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")
    samples = (
        ("Japanese", "HeiseiMin-W3", "Japan1", "UniJIS-UCS2-H", "65E5672C8A9E30C630B930C8"),
        ("Korean", "HYSMyeongJo-Medium", "Korea1", "UniKS-UCS2-H", "D55CAD6DC5B4"),
        ("Traditional Chinese", "MSung-Light", "CNS1", "UniCNS-UCS2-H", "7E4191D44E2D6587"),
        ("Simplified Chinese, sans", "STHeiti-Regular", "GB1", "UniGB-UCS2-H", "4E2D65876D4B8BD5"),
    )
    for label, name, ordering, cmap, text in samples:
        descriptor = pdf.add_obj(
            f"<< /Type /FontDescriptor /FontName /{name} /Flags 4 /FontBBox [-250 -143 1000 857] "
            f"/ItalicAngle 0 /Ascent 857 /Descent -143 /CapHeight 700 /StemV 80 >>"
        )
        cid_font = pdf.add_obj(
            f"<< /Type /Font /Subtype /CIDFontType0 /BaseFont /{name} "
            f"/CIDSystemInfo << /Registry (Adobe) /Ordering ({ordering}) /Supplement 2 >> "
            f"/FontDescriptor {descriptor} 0 R /DW 1000 >>"
        )
        font = pdf.add_obj(
            f"<< /Type /Font /Subtype /Type0 /BaseFont /{name} /Encoding /{cmap} "
            f"/DescendantFonts [{cid_font} 0 R] >>"
        )
        body = _header(f"Non-embedded {label} ({name})") + f"0 g BT /FC 30 Tf 28 125 Td <{text}> Tj ET\n"
        pdf.add_page(body, resources=f"<< /Font << /F1 {f_lbl} 0 R /FC {font} 0 R >> >>")
    return pdf.build()


def make_annot_hostile_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        loop_a = pdf.reserve()
        loop_b = pdf.reserve()
        pdf.set_obj(loop_a, f"<< /Parent {loop_b} 0 R /FT /Tx /V (loop) >>")
        pdf.set_obj(loop_b, f"<< /Parent {loop_a} 0 R >>")
        return [
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Highlight /P {page} 0 R /Rect [40 150 280 170] "
                f"/QuadPoints [40 170 280 170 40] /C [1 1 0] /F 4 >>"
            ),
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Ink /P {page} 0 R /Rect [40 100 280 140] "
                f"/InkList [[40 100 1e300 140 -1e300] (bad) [60 110 80 130 100 110]] /C [0 0 1] /F 4 >>"
            ),
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Widget /Parent {loop_a} 0 R /P {page} 0 R "
                f"/Rect [40 60 280 90] /DA (/Missing -5 Tf 9 9 rg) /MK << /BC [2 -1] >> /F 4 >>"
            ),
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /Square /P {page} 0 R /Rect [300 230 10 10] "
                f"/RD [500 500 500 500] /BS << /W -4 /D [0 0] /S /D >> /C [0.5] /F 4 >>"
            ),
            pdf.add_obj(
                f"<< /Type /Annot /Subtype /FreeText /P {page} 0 R /Rect [40 20 280 50] "
                f"/DA () /Contents <FEFF> /CL [1 2 3] /F 4 >>"
            ),
        ]

    return _add_annot_page("Damaged annotations (no AP)", "", annots)

# ---------------------------------------------------------------------------
# Registry and CLI
# ---------------------------------------------------------------------------


# ---------------------------------------------------------------------------
# Generated text in every script, and non-embedded fonts outside WinAnsi
# ---------------------------------------------------------------------------


def _text_widget(pdf: PdfBuilder, page: int, entries: str) -> int:
    return pdf.add_obj(f"<< /Type /Annot /Subtype /Widget /P {page} 0 R /F 4 {entries} >>")


_FIELD_BOX = "/MK << /BC [0.3 0.3 0.5] /BG [0.97 0.97 1] >>"


def make_form_scripts_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        def text(name: str, rect: str, value: str, extra: str = "") -> int:
            return _text_widget(
                pdf, page, f"/FT /Tx /T ({name}) /Rect [{rect}] /V {pdf_str(value)} {_FIELD_BOX} {extra}"
            )

        fields = [
            text("polish", "16 182 156 200", "Zażółć gęślą jaźń", "/DA (/Helv 11 Tf 0 g)"),
            text("greek", "164 182 304 200", "Καλημέρα κόσμε", "/DA (/Helv 11 Tf 0 g) /Q 1"),
            text("russian", "16 158 156 176", "Съешь же ещё", "/DA (/Helv 11 Tf 0 g) /Q 2"),
            text("cjk", "164 158 304 176", "中文 日本語 한국어", "/DA (/Helv 11 Tf 0 g)"),
            text("mixed", "16 134 304 152", "Anna / Анна / Άννα / Anna Łęcka / 安娜", "/DA (/Helv 11 Tf 0 0 0.6 rg)"),
            text("auto", "16 108 156 128", "Автоматический размер шрифта", "/DA (/Helv 0 Tf 0 g)"),
            text("comb", "164 108 304 128", "ΑΒΓ12ЖЯ", "/DA (/Helv 0 Tf 0 g) /Ff 16777216 /MaxLen 8"),
            text(
                "notes",
                "16 40 156 102",
                "Многострочный текст переносится по словам. Ελληνικά επίσης. Zażółć gęślą.",
                "/DA (/Helv 0 Tf 0 g) /Ff 4096",
            ),
            _text_widget(
                pdf,
                page,
                f"/FT /Ch /Ff 131072 /T (city) /Rect [164 76 304 96] /V {pdf_str('Москва')} "
                f"/Opt [{pdf_str('Москва')} {pdf_str('Αθήνα')}] /DA (/Helv 11 Tf 0 g) {_FIELD_BOX}",
            ),
            _text_widget(
                pdf,
                page,
                f"/FT /Btn /Ff 65536 /T (send) /Rect [164 40 304 66] /DA (/Helv 12 Tf 1 1 1 rg) "
                f"/MK << /BG [0.2 0.4 0.75] /BC [0.1 0.2 0.5] /CA {pdf_str('Отправить → Αποστολή')} >>",
            ),
        ]
        return fields, fields

    return _build_form_pdf("Form: values in many scripts (no AP)", "", setup, need_appearances=False)


def make_form_rtl_noap() -> bytes:
    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        def text(name: str, rect: str, value: str, extra: str = "") -> int:
            return _text_widget(
                pdf, page, f"/FT /Tx /T ({name}) /Rect [{rect}] /V {pdf_str(value)} {_FIELD_BOX} {extra}"
            )

        fields = [
            text("arabic", "16 180 304 200", "مرحبا بالعالم", "/DA (/Helv 12 Tf 0 g) /Q 2"),
            text("hebrew", "16 154 304 174", "שלום עולם", "/DA (/Helv 12 Tf 0 g) /Q 2"),
            text("mixed", "16 128 304 148", "Invoice 42 / فاتورة رقم ٤٢", "/DA (/Helv 12 Tf 0 g)"),
            text("numbers", "16 102 304 122", "מספר 123 (ישן)", "/DA (/Helv 12 Tf 0 g) /Q 2"),
            text("thai", "16 76 156 96", "สวัสดีครับ", "/DA (/Helv 12 Tf 0 g)"),
            text("hindi", "164 76 304 96", "नमस्ते दुनिया", "/DA (/Helv 12 Tf 0 g)"),
            text(
                "notes",
                "16 20 304 70",
                "هذا نص عربي طويل يلتف على عدة أسطر داخل الحقل",
                "/DA (/Helv 0 Tf 0 g) /Ff 4096 /Q 2",
            ),
        ]
        return fields, fields

    return _build_form_pdf("Form: right-to-left and shaped scripts (no AP)", "", setup, need_appearances=False)


def make_form_embedded_font_noap() -> bytes:
    dr: dict[str, int] = {}

    def setup(pdf: PdfBuilder, helv: int, zadb: int, page: int) -> tuple[list[int], list[int]]:
        ttf = build_truetype_font(latin_glyphs(), family="CorpusTTF", ps_name="CorpusTTF")
        ff2 = pdf.add_stream(ttf, f"/Length1 {len(ttf)}", compress=True)
        fd = pdf.add_obj(
            f"<< /Type /FontDescriptor /FontName /ABCDEF+CorpusTTF /Flags 32 "
            f"/FontBBox [0 -150 650 850] /ItalicAngle 0 /Ascent 850 /Descent -150 "
            f"/CapHeight 700 /StemV 80 /FontFile2 {ff2} 0 R >>"
        )
        widths = " ".join("650" for _ in range(32, 91))
        dr["Corp"] = pdf.add_obj(
            f"<< /Type /Font /Subtype /TrueType /BaseFont /ABCDEF+CorpusTTF "
            f"/FirstChar 32 /LastChar 90 /Widths [{widths}] "
            f"/FontDescriptor {fd} 0 R /Encoding /WinAnsiEncoding >>"
        )

        def text(name: str, rect: str, value: str, extra: str = "") -> int:
            return _text_widget(
                pdf, page, f"/FT /Tx /T ({name}) /Rect [{rect}] /V {pdf_str(value)} {_FIELD_BOX} {extra}"
            )

        fields = [
            text("own", "16 170 304 196", "FACE 123", "/DA (/Corp 16 Tf 0 0 0.6 rg)"),
            text("mixed", "16 136 304 162", "HEAD Голова Κεφάλι", "/DA (/Corp 16 Tf 0 0 0.6 rg)"),
            text("lower", "16 102 304 128", "CAFE cafe Łódź", "/DA (/Corp 16 Tf 0 0 0.6 rg) /Q 1"),
            text("helv", "16 68 304 94", "Helvetica, then FACE", "/DA (/Helv 14 Tf 0 g)"),
        ]
        return fields, fields

    return _build_form_pdf(
        "Form: embedded DR font, then fallbacks (no AP)", "", setup, need_appearances=False, extra_dr=dr
    )


def make_annot_freetext_scripts_noap() -> bytes:
    def annots(pdf: PdfBuilder, f1: int, page: int) -> list[int]:
        def free_text(rect: str, text: str, extra: str) -> int:
            return pdf.add_obj(
                f"<< /Type /Annot /Subtype /FreeText /P {page} 0 R /Rect [{rect}] "
                f"/Contents {pdf_str(text)} /DA (/F1 11 Tf 0.1 0.2 0.6 rg) "
                f"/C [0.93 0.96 1] /BS << /W 1 >> /F 4 {extra} >>"
            )

        missing = f"{chr(0xE000)} {chr(0x10FFFD)} ሰላም"
        return [
            free_text("16 130 156 200", "Привет! Это заметка на русском языке.", ""),
            free_text("164 130 304 200", "Γεια σου! Σημείωση στα ελληνικά.", "/Q 2"),
            free_text("16 60 156 122", "Zażółć gęślą jaźń. Dzień dobry, Łódź!", "/Q 1"),
            free_text("164 60 304 122", "中文注释 / 日本語のメモ", ""),
            free_text("16 16 304 52", f"Missing glyphs show as boxes: {missing}", ""),
        ]

    return _add_annot_page("FreeText in many scripts (no AP)", "", annots)



def make_form_page_font_noap() -> bytes:
    pdf = PdfBuilder()
    helv = pdf.add_std_font("Helvetica")
    logo = GlyphDef(0xE000, "uniE000", 900, [rect_cw(60, -100, 840, 750), rect_ccw(200, 40, 700, 610), rect_cw(330, 170, 570, 480)])
    page_font, cp_to_gid = _add_type0_cid_font(pdf, latin_glyphs() + [logo], "CorpusLogo")
    page = pdf.reserve()
    field = pdf.add_obj(
        f"<< /Type /Annot /Subtype /Widget /FT /Tx /T (logo) /P {page} 0 R /F 4 /Rect [24 90 296 120] "
        f"/V {pdf_str('Brand ' + chr(0xE000) + ' Marke')} /DA (/Helv 18 Tf 0 0 0.6 rg) {_FIELD_BOX} >>"
    )
    pdf.catalog_extras["AcroForm"] = (
        f"<< /Fields [{field} 0 R] /NeedAppearances false /DR << /Font << /Helv {helv} 0 R >> >> >>"
    )
    content = (
        _header("Form: a glyph only the page's own font has (no AP)")
        + f"0 g BT /FL 24 Tf 24 150 Td {_cid_hex('FACE ' + chr(0xE000), cp_to_gid)} Tj ET\n"
    )
    content_id = pdf.add_stream(content)
    pdf.set_obj(
        page,
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 240] "
        f"/Resources << /Font << /F1 {helv} 0 R /FL {page_font} 0 R >> >> /Contents {content_id} 0 R /Annots [{field} 0 R] >>",
    )
    pdf.pages.append(page)
    return pdf.build()


_ARIAL_CYRILLIC_WIDTHS = [667,656,667,542,677,667,923,604,719,719,583,656,833,722,778,719,667,722,611,635,760,667,740,667,917,938,792,885,656,719,1010,722,556,573,531,365,583,556,669,458,559,559,438,583,688,552,556,542,556,500,458,500,823,500,573,521,802,823,625,719,521,510,750,542]
_ARIAL_ASCII_WIDTHS = [278,278,355,556,556,889,667,191,333,333,389,584,278,333,278,278,556,556,556,556,556,556,556,556,556,556,278,278,584,584,584,556,1015,667,667,722,722,667,611,778,722,278,500,667,556,833,722,778,667,778,722,667,611,722,667,944,667,667,611,278,278,278,469,556,333,556,556,500,556,556,278,556,556,222,222,500,222,833,556,556,556,556,333,500,278,556,500,722,500,500,500,334,260,334,584]
_TIMES_GREEK_WIDTHS = [722,667,578,643,611,611,722,722,333,722,725,889,722,643,722,722,556,582,611,722,731,722,738,743,524,509,442,471,420,414,523,479,269,504,485,536,452,446,500,505,499,396,539,402,495,577,444,626,658]
_TIMES_ASCII_WIDTHS = [250,333,408,500,500,833,778,180,333,333,500,564,250,333,250,278,500,500,500,500,500,500,500,500,500,500,278,278,564,564,564,444,921,722,667,667,722,611,556,722,722,333,389,722,611,889,722,722,556,722,667,556,611,722,722,944,722,722,611,333,278,333,469,500,333,444,500,444,500,444,333,500,500,278,278,500,278,778,500,500,500,500,333,389,278,500,500,722,500,500,444,480,200,480,541]
_CYRILLIC_NAMES = ["afii10017","afii10018","afii10019","afii10020","afii10021","afii10022","afii10024","afii10025","afii10026","afii10027","afii10028","afii10029","afii10030","afii10031","afii10032","afii10033","afii10034","afii10035","afii10036","afii10037","afii10038","afii10039","afii10040","afii10041","afii10042","afii10043","afii10044","afii10045","afii10046","afii10047","afii10048","afii10049","afii10065","afii10066","afii10067","afii10068","afii10069","afii10070","afii10072","afii10073","afii10074","afii10075","afii10076","afii10077","afii10078","afii10079","afii10080","afii10081","afii10082","afii10083","afii10084","afii10085","afii10086","afii10087","afii10088","afii10089","afii10090","afii10091","afii10092","afii10093","afii10094","afii10095","afii10096","afii10097"]
_GREEK_NAMES = ["Alpha","Beta","Gamma","Delta","Epsilon","Zeta","Eta","Theta","Iota","Kappa","Lambda","Mu","Nu","Xi","Omicron","Pi","Rho","Sigma","Tau","Upsilon","Phi","Chi","Psi","Omega","alpha","beta","gamma","delta","epsilon","zeta","eta","theta","iota","kappa","lambda","mu","nu","xi","omicron","pi","rho","sigma1","sigma","tau","upsilon","phi","chi","psi","omega"]
_GREEK = "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩαβγδεζηθικλμνξοπρςστυφχψω"


def _encode_by_table(text: str, table: dict[str, int]) -> str:
    return pdf_hex(bytes(table[c] if c in table else ord(c) for c in text))


def make_text_nonembedded_alphabets() -> bytes:
    pdf = PdfBuilder()
    f_lbl = pdf.add_std_font("Helvetica")

    cyrillic = {chr(0x410 + i): 0xC0 + i for i in range(64)}
    arial_widths = _ARIAL_ASCII_WIDTHS + [0] * (0xC0 - 127) + _ARIAL_CYRILLIC_WIDTHS
    arial_fd = pdf.add_obj(
        "<< /Type /FontDescriptor /FontName /ArialMT /Flags 32 /FontBBox [-665 -325 2000 1006] "
        "/ItalicAngle 0 /Ascent 905 /Descent -212 /CapHeight 716 /StemV 80 >>"
    )
    arial = pdf.add_obj(
        f"<< /Type /Font /Subtype /TrueType /BaseFont /ArialMT /FirstChar 32 /LastChar 255 "
        f"/Widths [{' '.join(map(str, arial_widths))}] /FontDescriptor {arial_fd} 0 R "
        f"/Encoding << /BaseEncoding /WinAnsiEncoding /Differences [192 {' '.join('/' + n for n in _CYRILLIC_NAMES)}] >> >>"
    )

    greek = {c: 0xC0 + i for i, c in enumerate(_GREEK)}
    times_widths = _TIMES_ASCII_WIDTHS + [0] * (0xC0 - 127) + _TIMES_GREEK_WIDTHS
    times_fd = pdf.add_obj(
        "<< /Type /FontDescriptor /FontName /TimesNewRomanPSMT /Flags 34 /FontBBox [-568 -307 2000 1007] "
        "/ItalicAngle 0 /Ascent 891 /Descent -216 /CapHeight 662 /StemV 80 >>"
    )
    times = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type1 /BaseFont /TimesNewRomanPSMT /FirstChar 32 /LastChar {0xC0 + len(_GREEK) - 1} "
        f"/Widths [{' '.join(map(str, times_widths))}] /FontDescriptor {times_fd} 0 R "
        f"/Encoding << /BaseEncoding /WinAnsiEncoding /Differences [192 {' '.join('/' + n for n in _GREEK_NAMES)}] >> >>"
    )

    composite_text = "Arial: Привет, мир 2024"
    chars = sorted(set(composite_text))
    cid_of = {c: i + 1 for i, c in enumerate(chars)}
    to_unicode = _build_tounicode_cmap({cid: ord(c) for c, cid in cid_of.items()})
    to_unicode_id = pdf.add_stream(to_unicode)
    widths = " ".join(
        f"{cid_of[c]} [{_ARIAL_CYRILLIC_WIDTHS[ord(c) - 0x410] if 0x410 <= ord(c) < 0x450 else _ARIAL_ASCII_WIDTHS[ord(c) - 32]}]"
        for c in chars
    )
    cid_fd = pdf.add_obj(
        "<< /Type /FontDescriptor /FontName /ArialMT /Flags 32 /FontBBox [-665 -325 2000 1006] "
        "/ItalicAngle 0 /Ascent 905 /Descent -212 /CapHeight 716 /StemV 80 >>"
    )
    cid_font = pdf.add_obj(
        f"<< /Type /Font /Subtype /CIDFontType2 /BaseFont /ArialMT "
        f"/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> "
        f"/FontDescriptor {cid_fd} 0 R /W [{widths}] >>"
    )
    composite = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type0 /BaseFont /ArialMT /Encoding /Identity-H "
        f"/DescendantFonts [{cid_font} 0 R] /ToUnicode {to_unicode_id} 0 R >>"
    )
    composite_hex = "<" + "".join(f"{cid_of[c]:04X}" for c in composite_text) + ">"

    content = (
        _header("Non-embedded Arial and Times New Roman")
        + "0 g BT /FA 18 Tf 24 170 Td " + _encode_by_table("Съешь же еще этих мягких", cyrillic) + " Tj ET\n"
        + "0 g BT /FA 18 Tf 24 144 Td " + _encode_by_table("французских булок (ArialMT)", cyrillic) + " Tj ET\n"
        + "0 g BT /FT 18 Tf 24 108 Td " + _encode_by_table("Ξεσκεπαζω την ψυχοφθορα", greek) + " Tj ET\n"
        + "0 g BT /FT 18 Tf 24 82 Td " + _encode_by_table("Times: ΑΒΓΔ αβγδ ω", greek) + " Tj ET\n"
        + "0 g BT /FC 18 Tf 24 46 Td " + composite_hex + " Tj ET\n"
    )
    pdf.add_page(
        content,
        resources=f"<< /Font << /F1 {f_lbl} 0 R /FA {arial} 0 R /FT {times} 0 R /FC {composite} 0 R >> >>",
    )
    return pdf.build()


GENERATORS: dict[str, Callable[[], bytes]] = {
    # Annotations with appearance stream
    "annot_highlight_ap": make_annot_highlight_ap,
    "annot_underline_ap": make_annot_underline_ap,
    "annot_note_ap": make_annot_note_ap,
    "annot_freetext_ap": make_annot_freetext_ap,
    "annot_ink_ap": make_annot_ink_ap,
    "annot_stamp_ap": make_annot_stamp_ap,
    "annot_square_ap": make_annot_square_ap,
    "annot_circle_ap": make_annot_circle_ap,
    "annot_line_ap": make_annot_line_ap,
    "annot_redact_ap": make_annot_redact_ap,
    # Common annotations without appearance stream
    "annot_highlight_noap": make_annot_highlight_noap,
    "annot_underline_noap": make_annot_underline_noap,
    "annot_note_noap": make_annot_note_noap,
    "annot_freetext_noap": make_annot_freetext_noap,
    "annot_ink_noap": make_annot_ink_noap,
    "annot_stamp_noap": make_annot_stamp_noap,
    "annot_square_noap": make_annot_square_noap,
    "annot_circle_noap": make_annot_circle_noap,
    "annot_line_noap": make_annot_line_noap,
    # Visible signature
    "sig_visible": make_sig_visible,
    # Filled form fields
    "form_text_ap": make_form_text_ap,
    "form_text_noap": make_form_text_noap,
    "form_text_need_ap": make_form_text_need_ap,
    "form_checkbox_ap": make_form_checkbox_ap,
    "form_checkbox_noap": make_form_checkbox_noap,
    "form_radio_ap": make_form_radio_ap,
    "form_radio_noap": make_form_radio_noap,
    "form_list_ap": make_form_list_ap,
    "form_list_noap": make_form_list_noap,
    "form_comb_ap": make_form_comb_ap,
    "form_comb_noap": make_form_comb_noap,
    "form_quadding_noap": make_form_quadding_noap,
    # Annotation flags
    "flag_hidden": make_flag_hidden,
    "flag_noview": make_flag_noview,
    "flag_print_only": make_flag_print_only,
    # Transparency
    "blend_modes": make_blend_modes,
    "zero_length_caps": make_zero_length_caps,
    "soft_mask": make_soft_mask,
    "transparency_group": make_transparency_group,
    # Shadings and patterns
    "shading_axial_radial": make_shading_axial_radial,
    "pattern_tiling": make_pattern_tiling,
    "pattern_shading": make_pattern_shading,
    # Page geometry
    "page_rotated": make_page_rotated,
    "page_cropped": make_page_cropped,
    # Fonts
    "font_truetype": make_font_truetype,
    "font_cff": make_font_cff,
    "font_type3": make_font_type3,
    "font_standard14": make_font_standard14,
    # Arabic and Chinese text
    "text_arabic": make_text_arabic,
    "text_chinese": make_text_chinese,
    # Images
    "image_jpeg": make_image_jpeg,
    "image_cmyk": make_image_cmyk,
    "image_indexed": make_image_indexed,
    "image_ccitt": make_image_ccitt,
    "image_mask": make_image_mask,
    # Optional content
    "optional_content": make_optional_content,
    "annot_markup_more_noap": make_annot_markup_more_noap,
    "form_text_layout_noap": make_form_text_layout_noap,
    "form_buttons_noap": make_form_buttons_noap,
    "annot_page_transform_noap": make_annot_page_transform_noap,
    "annot_optional_content_noap": make_annot_optional_content_noap,
    "text_cjk_system": make_text_cjk_system,
    "annot_hostile_noap": make_annot_hostile_noap,
    "form_scripts_noap": make_form_scripts_noap,
    "form_rtl_noap": make_form_rtl_noap,
    "form_embedded_font_noap": make_form_embedded_font_noap,
    "annot_freetext_scripts_noap": make_annot_freetext_scripts_noap,
    "form_page_font_noap": make_form_page_font_noap,
    "text_nonembedded_alphabets": make_text_nonembedded_alphabets,
}


def generate_all(out_dir: Path, only: list[str] | None = None) -> list[Path]:
    out_dir.mkdir(parents=True, exist_ok=True)
    names = only if only else list(GENERATORS.keys())
    written: list[Path] = []
    for name in names:
        if name not in GENERATORS:
            raise SystemExit(f"Unknown fixture: {name}")
        path = out_dir / f"{name}.pdf"
        path.write_bytes(GENERATORS[name]())
        written.append(path)
    return written


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate single-feature test PDFs.")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="Output directory")
    parser.add_argument("--only", nargs="+", help="Generate only the listed fixture names")
    parser.add_argument("--list", action="store_true", help="List available fixture names")
    args = parser.parse_args(argv)

    if args.list:
        for name in GENERATORS:
            print(name)
        return 0

    written = generate_all(args.out, args.only)
    total_bytes = sum(p.stat().st_size for p in written)
    print(f"Wrote {len(written)} PDFs ({total_bytes} bytes) to {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
