#!/usr/bin/env python3
"""Generate the pages that page_bench.py times. Requires macOS fonts and ffmpeg.

build/compare-venv/bin/python scripts/bench/make_pages.py build/pages
"""

import argparse
import io
import random
import subprocess
import zlib
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from fontTools.ttLib import TTFont
from PIL import Image

from make_scans import DRAW, HEIGHT, WIDTH, WORDS, Document, image, jpeg, raster, sheet, stream

PAGES = 3
STRIPS = 4
FONTS = ["Georgia.ttf", "Verdana.ttf", "Times New Roman.ttf"]
# (Qe, next state after an MPS, after an LPS, whether an LPS swaps the MPS)
MQ_STATES = [
    (0x5601, 1, 1, 1), (0x3401, 2, 6, 0), (0x1801, 3, 9, 0), (0x0AC1, 4, 12, 0),
    (0x0521, 5, 29, 0), (0x0221, 38, 33, 0), (0x5601, 7, 6, 1), (0x5401, 8, 14, 0),
    (0x4801, 9, 14, 0), (0x3801, 10, 14, 0), (0x3001, 11, 17, 0), (0x2401, 12, 18, 0),
    (0x1C01, 13, 20, 0), (0x1601, 29, 21, 0), (0x5601, 15, 14, 1), (0x5401, 16, 14, 0),
    (0x5101, 17, 15, 0), (0x4801, 18, 16, 0), (0x3801, 19, 17, 0), (0x3401, 20, 18, 0),
    (0x3001, 21, 19, 0), (0x2801, 22, 19, 0), (0x2401, 23, 20, 0), (0x2201, 24, 21, 0),
    (0x1C01, 25, 22, 0), (0x1801, 26, 23, 0), (0x1601, 27, 24, 0), (0x1401, 28, 25, 0),
    (0x1201, 29, 26, 0), (0x1101, 30, 27, 0), (0x0AC1, 31, 28, 0), (0x09C1, 32, 29, 0),
    (0x08A1, 33, 30, 0), (0x0521, 34, 31, 0), (0x0441, 35, 32, 0), (0x02A1, 36, 33, 0),
    (0x0221, 37, 34, 0), (0x0141, 38, 35, 0), (0x0111, 39, 36, 0), (0x0085, 40, 37, 0),
    (0x0049, 41, 38, 0), (0x0025, 42, 39, 0), (0x0015, 43, 40, 0), (0x0009, 44, 41, 0),
    (0x0005, 45, 42, 0), (0x0001, 45, 43, 0), (0x5601, 46, 46, 0),
]


class MqEncoder:
    def __init__(self):
        self.a, self.c, self.count = 0x8000, 0, 12
        self.out = bytearray([0])
        self.contexts = {}

    def _byte_out(self):
        if self.out[-1] == 0xFF:
            stuffed = True
        elif self.c < 0x8000000:
            stuffed = False
        else:
            self.out[-1] += 1
            stuffed = self.out[-1] == 0xFF
            if stuffed:
                self.c &= 0x7FFFFFF
        shift = 20 if stuffed else 19
        self.out.append(self.c >> shift & 0xFF)
        self.c &= (1 << shift) - 1
        self.count = 7 if stuffed else 8

    def encode(self, context, bit):
        state, mps = self.contexts.get(context, (0, 0))
        qe, after_mps, after_lps, swap = MQ_STATES[state]
        self.a -= qe
        if bit == mps:
            if self.a & 0x8000:
                self.c += qe
                return
            if self.a < qe:
                self.a = qe
            else:
                self.c += qe
            self.contexts[context] = (after_mps, mps)
        else:
            if self.a < qe:
                self.c += qe
            else:
                self.a = qe
            self.contexts[context] = (after_lps, mps ^ swap)
        while not self.a & 0x8000:
            self.a <<= 1
            self.c <<= 1
            self.count -= 1
            if self.count == 0:
                self._byte_out()

    def finish(self):
        end = self.c + self.a
        self.c |= 0xFFFF
        if self.c >= end:
            self.c -= 0x8000
        for _ in range(2):
            self.c <<= self.count
            self._byte_out()
        return bytes(self.out[1:]) + b"\xff\xac"


def jbig2(mask):
    """One generic region with template 0, as jbig2enc writes without symbols."""
    encoder = MqEncoder()
    blank = [0] * (WIDTH + 8)
    above2, above1 = blank, blank
    for y in range(HEIGHT):
        row = blank[:]
        packed = mask[y * WIDTH // 8:(y + 1) * WIDTH // 8]
        for i, byte in enumerate(packed):
            if byte != 0xFF:
                for bit in range(8):
                    row[4 + i * 8 + bit] = 1 - (byte >> 7 - bit & 1)
        for x in range(4, WIDTH + 4):
            context = (above2[x - 2] << 15 | above2[x - 1] << 14 | above2[x] << 13
                       | above2[x + 1] << 12 | above2[x + 2] << 11 | above1[x - 3] << 10
                       | above1[x - 2] << 9 | above1[x - 1] << 8 | above1[x] << 7
                       | above1[x + 1] << 6 | above1[x + 2] << 5 | above1[x + 3] << 4
                       | row[x - 4] << 3 | row[x - 3] << 2 | row[x - 2] << 1 | row[x - 1])
            encoder.encode(context, row[x])
        above2, above1 = above1, row

    def number(value, size=4):
        return value.to_bytes(size, "big")

    def segment(index, kind, data):
        return number(index) + bytes([kind, 0, 1]) + number(len(data)) + data

    page = number(WIDTH) + number(HEIGHT) + number(0) * 2 + b"\0" + number(0, 2)
    region = number(WIDTH) + number(HEIGHT) + number(0) * 2 + b"\0"
    adaptive = bytes([3, 0xFF, 0xFD, 0xFF, 2, 0xFE, 0xFE, 0xFE])
    return segment(0, 48, page) + segment(1, 38, region + b"\0" + adaptive + encoder.finish())


def jpeg2000(data):
    return subprocess.run([
        "ffmpeg", "-v", "error", "-f", "rawvideo", "-pixel_format", "rgb24",
        "-video_size", f"{WIDTH}x{HEIGHT}", "-i", "-", "-frames:v", "1", "-c:v", "jpeg2000",
        "-pix_fmt", "rgb24", "-q:v", "20", "-f", "image2pipe", "-",
    ], input=bytes(data), check=True, capture_output=True).stdout


def converted_jpeg(data, mode):
    out = io.BytesIO()
    Image.frombytes("RGB", (WIDTH, HEIGHT), bytes(data)).convert(mode).save(out, "JPEG", quality=80)
    return out.getvalue()


def group4(mask):
    out = io.BytesIO()
    picture = Image.frombytes("1", (WIDTH, HEIGHT), bytes(mask))
    picture.save(out, "TIFF", compression="group4", tiffinfo={278: HEIGHT})
    with Image.open(out) as tiff:
        [offset], [length] = tiff.tag_v2[273], tiff.tag_v2[279]
    return out.getvalue()[offset:offset + length]


def scans(seed):
    paper, mask = sheet(seed)
    bilevel = b"/ColorSpace /DeviceGray /BitsPerComponent 1 "
    return {
        "jpeg": raster(jpeg(paper, WIDTH, HEIGHT)),
        "gray": raster(converted_jpeg(paper, "L"), space=b"/DeviceGray"),
        "cmyk": raster(converted_jpeg(paper, "CMYK"), space=b"/DeviceCMYK"),
        "jpx": image(WIDTH, HEIGHT, b"/Filter /JPXDecode", jpeg2000(paper)),
        "ccitt": image(WIDTH, HEIGHT, bilevel + b"/Filter /CCITTFaxDecode /DecodeParms << /K -1 /BlackIs1 true "
                       b"/Columns %d /Rows %d >>" % (WIDTH, HEIGHT), group4(mask)),
        "jbig2": image(WIDTH, HEIGHT, bilevel + b"/Filter /JBIG2Decode", jbig2(mask)),
    }


def embed(doc, name):
    path = Path("/System/Library/Fonts/Supplemental") / name
    with TTFont(path) as font:
        cmap = font.getBestCmap()
        scale = 1000 / font["head"].unitsPerEm
        widths = b" ".join(b"%d" % round(font["hmtx"][cmap[i]][0] * scale) for i in range(32, 127))
    data = path.read_bytes()
    program = doc.add(stream(b"/Length1 %d /Filter /FlateDecode" % len(data), zlib.compress(data)))
    base = name.replace(" ", "").removesuffix(".ttf").encode()
    descriptor = doc.add(
        b"<< /Type /FontDescriptor /FontName /%s /Flags 32 /FontBBox [-500 -400 1500 1300]"
        b" /ItalicAngle 0 /Ascent 900 /Descent -200 /CapHeight 700 /StemV 80 /FontFile2 %s >>"
        % (base, program))
    return doc.add(
        b"<< /Type /Font /Subtype /TrueType /BaseFont /%s /Encoding /WinAnsiEncoding"
        b" /FirstChar 32 /LastChar 126 /Widths [%s] /FontDescriptor %s >>"
        % (base, widths, descriptor))


def prose(seed):
    rng = random.Random(seed)
    lines = [b"BT 48 806 Td 11 TL"]
    for number in range(70):
        font, size = (b"F1", 13) if number % 14 == 0 else (b"F2" if number % 9 == 4 else b"F0", 9)
        words = b" ".join(rng.choices(WORDS, k=11)).capitalize()
        lines.append(b"/%s %d Tf (%d %s) '" % (font, size, number, words))
    return b"\n".join(lines) + b" ET"


def drawing(seed):
    rng = random.Random(seed)
    paths = [b"0.4 w"]
    for number in range(24000):
        x, y = rng.randint(10, 565), rng.randint(10, 820)
        if number % 6 == 0:
            paths.append(b"%.2f %.2f 0.6 rg %d %d m %d %d l %d %d %d %d %d %d c f" % (
                rng.random(), rng.random(), x, y, x + 9, y + 3, x + 8, y + 9, x + 2, y + 12, x - 5, y + 5))
        elif number % 3 == 0:
            paths.append(b"%d %d m %d %d l S" % (x, y, x + rng.randint(-40, 40), y + rng.randint(-40, 40)))
        else:
            paths.append(b"%d %d m %d %d %d %d %d %d c S" % (
                x, y, x + 10, y - 8, x - 6, y + 10, x + 12, y + 4))
    return b"\n".join(paths)


def marks(doc, seed):
    rng = random.Random(seed)
    refs = []
    for number in range(80):
        x, y = rng.randint(40, 400), rng.randint(40, 780)
        rect = b"/Rect [%d %d %d %d]" % (x, y, x + 120, y + 14)
        kind = [
            b"/Subtype /Highlight /C [1 0.9 0.2] /QuadPoints [%d %d %d %d %d %d %d %d]"
            % (x, y + 14, x + 120, y + 14, x, y, x + 120, y),
            b"/Subtype /Square /C [0.8 0.1 0.1] /IC [0.9 0.9 1]",
            b"/Subtype /Ink /C [0 0.2 0.8] /InkList [[%s]]" % b" ".join(
                b"%d %d" % (x + 2 * i, y + rng.randint(0, 14)) for i in range(60)),
            b"/Subtype /FreeText /DA (/Helv 9 Tf 0 g) /Contents (Check this paragraph)",
        ][number % 4]
        refs.append(doc.add(b"<< /Type /Annot %s /F 4 %s >>" % (rect, kind)))
    return b"/Annots [%s]" % b" ".join(refs)


def distinct_scans(directory):
    """A 600 dpi control, with a different source image for each page."""
    doc = Document()
    w, h = 2 * WIDTH, 2 * HEIGHT
    for seed in range(PAGES):
        photo = Image.frombytes("RGB", (WIDTH, HEIGHT), bytes(sheet(seed + 1)[0]))
        data = jpeg(photo.resize((w, h)).tobytes(), w, h)
        doc.page(DRAW, {b"Scan": raster(data, w, h)})
    doc.write(directory / "distinct600.pdf")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--distinct-600", action="store_true", help="Only make the distinct scan control")
    args = parser.parse_args()
    directory = args.directory
    directory.mkdir(parents=True, exist_ok=True)
    if args.distinct_600:
        return distinct_scans(directory)
    with ProcessPoolExecutor(PAGES) as pool:
        encoded = list(pool.map(scans, range(1, PAGES + 1)))
    docs = {name: Document() for name in
            (*encoded[0], "text", "vector", "annotations", "gallery", "large", "strips")}
    for name in encoded[0]:
        for page in encoded:
            docs[name].page(DRAW, {b"Scan": page[name]})
    for name in ("text", "annotations"):
        fonts = b" ".join(b"/F%d %s" % (i, embed(docs[name], font)) for i, font in enumerate(FONTS))
        docs[name].font += b" " + fonts
    photo = Image.frombytes("RGB", (WIDTH, HEIGHT), bytes(sheet(9)[0]))
    detail = photo.resize((1600, 1200)).tobytes()
    big = photo.resize((2 * WIDTH, 2 * HEIGHT)).tobytes()
    for seed in range(PAGES):
        docs["text"].page(prose(seed), {})
        docs["vector"].page(drawing(seed), {})
        docs["annotations"].page(prose(seed), {}, attrs=marks(docs["annotations"], seed))
        docs["gallery"].page(
            b"\n".join(b"q 140 0 0 105 %d %d cm /I%d Do Q" % (10 + i % 4 * 145, 20 + i // 4 * 130, i)
                       for i in range(24)),
            {b"I%d" % i: raster(jpeg(detail, 1600, 1200), 1600, 1200) for i in range(24)})
        docs["large"].page(DRAW, {b"Scan": raster(jpeg(big, 2 * WIDTH, 2 * HEIGHT),
                                                  2 * WIDTH, 2 * HEIGHT)})
        paper, rows = sheet(seed + 1)[0], HEIGHT // STRIPS
        docs["strips"].page(
            b"\n".join(b"q 595 0 0 %f 0 %f cm /I%d Do Q" % (842 / STRIPS, 842 - 842 * (i + 1) / STRIPS, i)
                       for i in range(STRIPS)),
            {b"I%d" % i: raster(jpeg(paper[i * rows * WIDTH * 3:(i + 1) * rows * WIDTH * 3], WIDTH, rows),
                                WIDTH, rows) for i in range(STRIPS)})
    for name, doc in docs.items():
        doc.write(directory / f"{name}.pdf")


if __name__ == "__main__":
    main()
