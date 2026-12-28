#!/usr/bin/env python3
"""Writes the PDF of the example's font demo: Chinese page text, and form fields in
Hindi and Thai, without any of their fonts.

Usage: python3 scripts/make_fonts_pdf.py [output.pdf]
"""

import sys
from pathlib import Path

CHINESE = ["你好，世界！", "这份文件没有自带字体。"]
FIELDS = [("Hindi", "नमस्ते दुनिया! यह हिन्दी में लिखा है।"), ("Thai", "สวัสดีชาวโลก นี่คือภาษาไทย")]


def utf16(text: str) -> str:
    return text.encode("utf-16-be").hex().upper()


def text(font: str, size: int, x: int, y: int, shown: str) -> str:
    return f"BT /{font} {size} Tf {x} {y} Td {shown} Tj ET"


def field(name: str, value: str, y: int) -> str:
    return (
        f"<< /Type /Annot /Subtype /Widget /FT /Tx /T ({name}) /V <FEFF{utf16(value)}> /F 4 /Ff 1 "
        f"/DA (/Helv 22 Tf 0 g) /Rect [60 {y} 535 {y + 48}] /MK << /BC [0.7] >> >>"
    )


def build_pdf() -> bytes:
    lines = [
        text("Helv", 26, 60, 750, "(Text without its font)"),
        text("Helv", 13, 60, 722, "(This PDF uses four writing systems, and has no font for three of them.)"),
        text("Helv", 13, 60, 660, "(Chinese, as page text)"),
        *(text("Song", 28, 60, 620 - 42 * i, f"<{utf16(line)}>") for i, line in enumerate(CHINESE)),
    ]
    widgets = []
    for index, (name, value) in enumerate(FIELDS):
        y = 440 - 110 * index
        lines.append(text("Helv", 13, 60, y + 62, f"({name}, in a form field)"))
        widgets.append(field(name, value, y))
    contents = "\n".join(lines)
    fields = " ".join(f"{9 + i} 0 R" for i in range(len(widgets)))
    objects = [
        "<< /Type /Catalog /Pages 2 0 R /AcroForm << /NeedAppearances true "
        f"/DR << /Font << /Helv 5 0 R >> >> /DA (/Helv 0 Tf 0 g) /Fields [{fields}] >> >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R "
        f"/Resources << /Font << /Helv 5 0 R /Song 6 0 R >> >> /Annots [{fields}] >>",
        f"<< /Length {len(contents)} >>\nstream\n{contents}\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        "<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light /Encoding /UniGB-UCS2-H "
        "/DescendantFonts [7 0 R] >>",
        "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light /DW 1000 /CIDSystemInfo "
        "<< /Registry (Adobe) /Ordering (GB1) /Supplement 4 >> /FontDescriptor 8 0 R >>",
        "<< /Type /FontDescriptor /FontName /STSong-Light /Flags 6 /FontBBox [-25 -254 1000 880] "
        "/ItalicAngle 0 /Ascent 880 /Descent -120 /CapHeight 880 /StemV 93 >>",
        *widgets,
    ]
    out = bytearray(b"%PDF-1.7\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n{body}\nendobj\n".encode("ascii")
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode("ascii")
    out += b"".join(b"%010d 00000 n \n" % offset for offset in offsets)
    out += (
        f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n"
    ).encode("ascii")
    return bytes(out)


def main() -> None:
    assets = Path(__file__).resolve().parent.parent / "packages/flutter_pdfview/example/assets"
    destination = Path(sys.argv[1]) if len(sys.argv) > 1 else assets / "demo-fonts.pdf"
    destination.write_bytes(build_pdf())
    print(f"wrote {destination} ({destination.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
