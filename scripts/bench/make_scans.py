#!/usr/bin/env python3
"""Generate two-page 300 dpi scanner fixtures. Requires ffmpeg and an RGB ICC profile.

python3 scripts/bench/make_scans.py build/scans [--icc /path/to/sRGB.icc]
"""

import argparse
import random
import subprocess
import zlib
from pathlib import Path

WIDTH, HEIGHT = 2480, 3508
DRAW = b"q 595 0 0 842 0 0 cm /Scan Do Q"
WORDS = b"sample scanned document with a searchable text layer ".split()


def stream(attrs, data):
    return b"<< %s /Length %d >>\nstream\n" % (attrs, len(data)) + data + b"\nendstream"


class Document:
    def __init__(self):
        self.objects = [b"<< /Type /Catalog /Pages 2 0 R >>", b""]
        self.font = self.add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        self.pages = []

    def add(self, obj):
        self.objects.append(obj)
        return b"%d 0 R" % len(self.objects)

    def page(self, content, images, resources=b"", attrs=b""):
        body = self.add(stream(b"/Filter /FlateDecode", zlib.compress(content)))
        refs = b" ".join(b"/%s %s" % (name, self.add(obj)) for name, obj in images.items())
        self.pages.append(self.add(
            b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents %s "
            b"/Resources << /Font << /F %s >> /XObject << %s >> %s >> %s >>"
            % (body, self.font, refs, resources, attrs)
        ))

    def write(self, path):
        self.objects[1] = b"<< /Type /Pages /Count %d /Kids [%s] >>" % (
            len(self.pages), b" ".join(self.pages)
        )
        with path.open("wb") as out:
            out.write(b"%PDF-1.7\n")
            offsets = []
            for number, obj in enumerate(self.objects, 1):
                offsets.append(out.tell())
                out.write(b"%d 0 obj\n" % number)
                out.write(obj)
                out.write(b"\nendobj\n")
            start = out.tell()
            out.write(b"xref\n0 %d\n0000000000 65535 f \n" % (len(offsets) + 1))
            for offset in offsets:
                out.write(b"%010d 00000 n \n" % offset)
            out.write(b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (
                len(offsets) + 1, start
            ))


def image(width, height, attrs, data):
    return stream(b"/Type /XObject /Subtype /Image /Width %d /Height %d " % (width, height)
                  + attrs, data)


def jpeg(data, width, height):
    return subprocess.run([
        "ffmpeg", "-v", "error", "-f", "rawvideo", "-pixel_format", "rgb24",
        "-video_size", f"{width}x{height}", "-i", "-", "-frames:v", "1", "-threads", "1",
        "-q:v", "4", "-pix_fmt", "yuvj420p", "-f", "mjpeg", "-",
    ], input=data, check=True, capture_output=True).stdout


def raster(data, width=WIDTH, height=HEIGHT, space=b"/DeviceRGB"):
    return image(width, height, b"/BitsPerComponent 8 /Filter /DCTDecode /ColorSpace " + space, data)


def sheet(seed):
    rng = random.Random(seed)
    mask = bytearray(b"\xff" * (WIDTH * HEIGHT // 8))
    noise = bytes(232 + v % 24 for v in range(256))
    paper = bytearray(rng.randbytes(WIDTH * HEIGHT * 3).translate(noise))
    for y in range(160, HEIGHT - 160, 60):
        for x in range(24, WIDTH // 8 - 30, 3):
            if rng.random() < .22:
                continue
            for row in range(y, y + rng.randrange(18, 36)):
                at = row * WIDTH // 8 + x
                mask[at:at + 2] = b"\x18\x18"
                paper[at * 24:at * 24 + 48] = b"\x1d\x29\x38" * 16
    return paper, mask


def text(seed):
    rng = random.Random(seed)
    lines = [b"BT /F 10 Tf 48 820 Td 14 TL"]
    for _ in range(54):
        lines.append(b"(%s) '" % b" ".join(rng.choices(WORDS, k=14)))
    return b"\n".join(lines) + b" ET"


def vectors(seed):
    rng = random.Random(seed)
    paths = [b"0.4 w"]
    for _ in range(20000):
        x, y = rng.randint(10, 565), rng.randint(10, 820)
        paths.append(b"%d %d m %d %d %d %d %d %d c S" %
                     (x, y, x + 10, y - 8, x - 6, y + 10, x + 12, y + 4))
    return b"\n".join(paths)


def add_pages(docs, profile, seed):
    paper, mask = sheet(seed)
    encoded = jpeg(paper, WIDTH, HEIGHT)
    scan = {b"Scan": raster(encoded)}
    ocr = b"q " + text(seed).replace(b"BT ", b"BT 3 Tr ") + b" Q"
    docs["plain"].page(DRAW, scan)
    docs["ocr_above"].page(DRAW + b" " + ocr, scan)
    docs["ocr_below"].page(ocr + b" " + DRAW, scan)
    docs["clip"].page(b"q 0 0 595 842 re W n " + DRAW + b" Q", scan)
    docs["state"].page(b"/GS gs " + DRAW, scan,
                       b"/ExtGState << /GS << /Type /ExtGState /ca 1 /CA 1 /BM /Normal >> >>")
    docs["marked"].page(b"/Figure << /MCID 0 >> BDC " + DRAW + b" EMC", scan)
    docs["empty_annots"].page(DRAW, scan, attrs=b"/Annots []")
    link = docs["link"].add(b"<< /Type /Annot /Subtype /Link /Rect [10 10 100 20] "
                            b"/Border [0 0 0] /A << /S /URI /URI (https://example.org/) >> >>")
    docs["link"].page(DRAW, scan, attrs=b"/Annots [%s]" % link)
    icc = docs["icc"].add(stream(b"/N 3 /Alternate /DeviceRGB", profile))
    docs["icc"].page(DRAW, {b"Scan": raster(encoded, space=b"[/ICCBased %s]" % icc)})

    strips = {}
    content = []
    length = len(paper) // 4
    for i in range(4):
        name = b"I%d" % i
        strip = jpeg(paper[i * length:(i + 1) * length], WIDTH, HEIGHT // 4)
        strips[name] = raster(strip, WIDTH, HEIGHT // 4)
        content.append(b"q 595 0 0 210.5 0 %.1f cm /%s Do Q" % ((3 - i) * 210.5, name))
    docs["strips"].page(b"\n".join(content), strips)
    background = bytes([240, 244, 249 - seed]) * (WIDTH * HEIGHT // 16)
    docs["mrc"].page(DRAW + b" 0 g q 595 0 0 842 0 0 cm /Ink Do Q", {
        b"Scan": raster(jpeg(background, WIDTH // 4, HEIGHT // 4), WIDTH // 4, HEIGHT // 4),
        b"Ink": image(WIDTH, HEIGHT, b"/ImageMask true /BitsPerComponent 1 /Filter /FlateDecode",
                      zlib.compress(mask)),
    })
    icon = {b"Scan": image(1, 1, b"/ColorSpace /DeviceGray /BitsPerComponent 8", bytes([seed]))}
    for name, extra in [
        ("text", text(seed)),
        ("vector", vectors(seed)),
        ("explicit_text", text(seed).replace(b"BT ", b"BT 0 Tr ")),
        ("restored_text", b"q BT 3 Tr ET Q " + text(seed)),
        ("fallback", b"12 12 48 48 re B"),
    ]:
        docs[name].page(b"q 5 0 0 5 0 0 cm /Scan Do Q " + extra, icon)

    stamp = stream(b"/Type /XObject /Subtype /Form /BBox [0 0 595 842]", text(seed))
    docs["form_text"].page(b"q 5 0 0 5 0 0 cm /Scan Do Q /Stamp Do", {**icon, b"Stamp": stamp})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--icc", type=Path, default=Path("/System/Library/ColorSync/Profiles/sRGB Profile.icc"))
    args = parser.parse_args()
    args.directory.mkdir(parents=True, exist_ok=True)
    docs = {name: Document() for name in (
        "plain", "ocr_above", "ocr_below", "clip", "state", "marked", "empty_annots", "link",
        "icc", "strips", "mrc", "text", "vector", "explicit_text", "restored_text", "fallback", "form_text",
    )}
    for seed in (1, 2):
        add_pages(docs, args.icc.read_bytes(), seed)
    for name, doc in docs.items():
        doc.write(args.directory / f"{name}.pdf")


if __name__ == "__main__":
    main()
