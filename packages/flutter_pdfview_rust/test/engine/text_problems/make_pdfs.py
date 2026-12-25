#!/usr/bin/env python3
"""Writes a small PDF for each known problem of the text layer (rust/src/text.rs).

expected.json has the text that a reader sees, which the engine does not return.

Usage: python3 packages/flutter_pdfview_rust/test/engine/text_problems/make_pdfs.py
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[4] / "scripts" / "compare"))

from pdf_writer import GlyphDef, PdfBuilder, build_truetype_font, rect_cw  # noqa: E402


def line(x: float, y: float, text: str) -> str:
    return f"BT /H 12 Tf {x} {y} Td ({text}) Tj ET\n"


def page(content: str, pdf: PdfBuilder | None = None, fonts: str = "") -> bytes:
    pdf = pdf or PdfBuilder()
    helvetica = pdf.add_std_font("Helvetica")
    pdf.add_page(content, resources=f"<< /Font << /H {helvetica} 0 R {fonts} >> >>")
    return pdf.build()


def embedded_font(pdf: PdfBuilder, characters: str, width: int):
    """Adds a font with a ToUnicode map. Returns its number and an encoder."""
    codes = {c: i for i, c in enumerate(sorted(set(characters)), start=1)}
    glyphs = [GlyphDef(-1, ".notdef", width)] + [
        GlyphDef(ord(c), f"g{i}", width, [rect_cw(50, 0, width - 100, 700)])
        for c, i in codes.items()
    ]
    program = build_truetype_font(glyphs)
    file = pdf.add_stream(program, f"/Length1 {len(program)}", compress=True)
    descriptor = pdf.add_obj(
        f"<< /Type /FontDescriptor /FontName /Boxes /Flags 4 /FontBBox [0 -150 1000 850] "
        f"/ItalicAngle 0 /Ascent 850 /Descent -150 /CapHeight 700 /StemV 80 "
        f"/FontFile2 {file} 0 R >>"
    )
    descendant = pdf.add_obj(
        f"<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Boxes /CIDSystemInfo "
        f"<< /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> "
        f"/FontDescriptor {descriptor} 0 R /CIDToGIDMap /Identity /DW {width} >>"
    )
    entries = "\n".join(f"<{i:04X}> <{c.encode('utf-16-be').hex()}>" for c, i in codes.items())
    to_unicode = pdf.add_stream(
        "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /X def "
        "/CMapType 2 def 1 begincodespacerange <0000> <FFFF> endcodespacerange "
        f"{len(codes)} beginbfchar\n{entries}\nendbfchar endcmap end end"
    )
    font = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type0 /BaseFont /Boxes /Encoding /Identity-H "
        f"/DescendantFonts [{descendant} 0 R] /ToUnicode {to_unicode} 0 R >>"
    )
    return font, lambda text: "<" + "".join(f"{codes[c]:04X}" for c in text) + ">"


def rtl_visual() -> bytes:
    """As Chrome prints Arabic and Hebrew: glyphs from left to right."""
    pdf = PdfBuilder()
    arabic, hebrew = "مرحبا بالعالم", "שלום עולם"
    font, encode = embedded_font(pdf, arabic + hebrew, 600)
    content = (
        f"BT /A 16 Tf 40 180 Td {encode(arabic[::-1])} Tj 0 -40 Td {encode(hebrew[::-1])} Tj ET"
    )
    return page(content, pdf, f"/A {font} 0 R")


def vertical_placed() -> bytes:
    """As Chrome prints vertical Chinese: each glyph placed on its own."""
    pdf = PdfBuilder()
    text = "竖排文字"
    font, encode = embedded_font(pdf, text, 1000)
    glyphs = " ".join(f"1 0 0 1 200 {200 - i * 16} Tm {encode(c)} Tj" for i, c in enumerate(text))
    return page(f"BT /A 16 Tf {glyphs} ET", pdf, f"/A {font} 0 R")


def radicals() -> bytes:
    """As Chrome maps some Chinese characters: to the Kangxi radical block."""
    pdf = PdfBuilder()
    text = "中\u2f42"
    font, encode = embedded_font(pdf, text, 1000)
    return page(f"BT /A 16 Tf 20 180 Td {encode(text)} Tj ET", pdf, f"/A {font} 0 R")


def ligature_name() -> bytes:
    pdf = PdfBuilder()
    font = pdf.add_obj(
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding << /Type /Encoding "
        "/BaseEncoding /WinAnsiEncoding /Differences [1 /f_f_i] >> >>"
    )
    return page("BT /A 12 Tf 20 180 Td (o\\001ce) Tj ET", pdf, f"/A {font} 0 R")


def type3_unnamed() -> bytes:
    pdf = PdfBuilder()
    glyph = pdf.add_stream("600 0 0 0 500 700 d1 0 0 500 700 re f")
    font = pdf.add_obj(
        f"<< /Type /Font /Subtype /Type3 /FontBBox [0 0 600 700] /FontMatrix [0.001 0 0 0.001 0 0] "
        f"/CharProcs << /a0 {glyph} 0 R /a1 {glyph} 0 R >> /Encoding << /Type /Encoding "
        f"/Differences [65 /a0 /a1] >> /FirstChar 65 /LastChar 66 /Widths [600 600] >>"
    )
    return page("BT /A 16 Tf 20 180 Td (AB) Tj ET", pdf, f"/A {font} 0 R")


COLUMNS = "".join(
    line(20, 200 - i * 14, f"left line {i}") + line(170, 200 - i * 14, f"right line {i}")
    for i in range(3)
)
# Each letter where the widths of Helvetica put it.
BOLD = " ".join(
    f"1 0 0 1 {x + shift:g} 180 Tm ({c}) Tj"
    for c, x in zip("BOLD", (20, 28, 37.34, 44.01))
    for shift in (0, 0.3)
)

# File name, the PDF, the text a reader sees.
PROBLEMS = [
    ("rtl_visual", rtl_visual(), "مرحبا بالعالم\nשלום עולם"),
    (
        "columns_by_row",
        page(COLUMNS),
        "left line 0\nleft line 1\nleft line 2\nright line 0\nright line 1\nright line 2",
    ),
    ("fake_bold", page(line(20, 180, "Bold title") + line(20.3, 180, "Bold title")), "Bold title"),
    ("fake_bold_by_glyph", page(f"BT /H 12 Tf {BOLD} ET"), "BOLD"),
    ("tight_words", page("BT /H 12 Tf 20 180 Td [(Words)-150(set)-150(tight)] TJ ET"), "Words set tight"),
    ("letter_spacing", page("BT /H 12 Tf 3 Tc 20 180 Td (SPACED OUT) Tj ET"), "SPACED OUT"),
    ("hidden_space", page("BT /H 12 Tf 20 180 Td [(extra)( )278(ordinary)] TJ ET"), "extraordinary"),
    (
        "high_superscript",
        page("BT /H 12 Tf 20 180 Td (x) Tj /H 7 Tf 7 Ts (10) Tj 0 Ts /H 12 Tf ( after) Tj ET"),
        "x10 after",
    ),
    ("actual_text", page("/Span << /ActualText (Real) >> BDC " + line(20, 180, "Fake") + "EMC"), "Real"),
    ("ligature_name", ligature_name(), "office"),
    ("type3_unnamed", type3_unnamed(), "AB"),
    ("vertical_placed", vertical_placed(), "竖排文字"),
    ("radicals", radicals(), "中文"),
    (
        "outside",
        page(line(20, 180, "Shown") + line(20, -40, "Below") + "0 0 9 9 re W n " + line(20, 90, "Clipped")),
        "Shown",
    ),
]


def main() -> None:
    for name, pdf, _ in PROBLEMS:
        (HERE / f"{name}.pdf").write_bytes(pdf)
    expected = {name: text for name, _, text in PROBLEMS}
    (HERE / "expected.json").write_text(
        json.dumps(expected, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


if __name__ == "__main__":
    main()
