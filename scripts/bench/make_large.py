"""Generate local macOS memory fixtures with ffmpeg, Pillow and fonttools."""

import io
import zlib
from pathlib import Path

from fontTools.ttLib import TTFont
from PIL import Image

from make_scans import DRAW, HEIGHT, WIDTH, Document, jpeg, raster, sheet, stream

OUT = Path("build/large")


def scans():
    images = [{b"Scan": raster(jpeg(sheet(i)[0], WIDTH, HEIGHT))} for i in range(4)]
    for mb in (50, 250, 800):
        doc = Document()
        size = 0
        while size < mb * 1_000_000:
            image = images[len(doc.pages) % len(images)]
            doc.page(DRAW, image)
            size += len(image[b"Scan"])
        doc.write(OUT / f"scan{mb}.pdf")
        if mb == 800:
            square = doc.add(b"<< /Type /Annot /Subtype /Square /Rect [0 0 200 200] /IC [0 1 0] >>")
            page = int(doc.pages[0].split()[0]) - 1
            doc.objects[page] = doc.objects[page][:-2] + b"/Annots [%s] >>" % square
            doc.write(OUT / "annotated800.pdf")


def fonts():
    doc = Document()
    for path in sorted(Path("/System/Library/Fonts/Supplemental").glob("*.ttf")):
        with TTFont(path) as font:
            if "glyf" not in font or path.stat().st_size > 2_000_000:
                continue
            cmap = font.getBestCmap() or {}
            if not all(i in cmap for i in range(32, 127)):
                continue
            name = font["name"].getDebugName(6).encode("ascii")
            scale = 1000 / font["head"].unitsPerEm
            widths = b" ".join(b"%d" % round(font["hmtx"][cmap[i]][0] * scale)
                               for i in range(32, 127))
        data = path.read_bytes()
        program = doc.add(stream(b"/Length1 %d /Filter /FlateDecode" % len(data), zlib.compress(data)))
        desc = doc.add(b"<< /Type /FontDescriptor /FontName /%s /Flags 32 /FontBBox [-500 -400 1500 1300]"
                       b" /ItalicAngle 0 /Ascent 900 /Descent -200 /CapHeight 700 /StemV 80 /FontFile2 %s >>"
                       % (name, program))
        doc.font = doc.add(b"<< /Type /Font /Subtype /TrueType /BaseFont /%s /Encoding /WinAnsiEncoding"
                           b" /FirstChar 32 /LastChar 126 /Widths [%s] /FontDescriptor %s >>"
                           % (name, widths, desc))
        doc.page(b"BT /F 24 Tf 30 700 Td (Embedded font sample) Tj ET", {})
    print(len(doc.pages), "embedded fonts")
    doc.write(OUT / "fonts.pdf")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    scans()
    fonts()
    doc = Document()
    for page in range(10000):
        doc.page(b"BT /F 12 Tf 50 700 Td (Search this page %d) Tj ET" % page, {})
    doc.write(OUT / "text.pdf")
    data = io.BytesIO()
    Image.frombytes("RGB", (WIDTH, HEIGHT), bytes(sheet(1)[0])).resize((7000, 9900)).save(data, "JPEG")
    doc = Document()
    doc.page(DRAW, {b"Scan": raster(data.getvalue(), 7000, 9900)})
    doc.write(OUT / "image.pdf")
    doc = Document()
    for page in range(100):
        doc.page(b"BT /F 24 Tf 40 400 Td (Broken xref %d) Tj ET" % page, {})
    path = OUT / "damaged.pdf"
    doc.write(path)
    path.write_bytes(path.read_bytes().replace(b"\nxref\n", b"\nxxxx\n"))


if __name__ == "__main__":
    main()
