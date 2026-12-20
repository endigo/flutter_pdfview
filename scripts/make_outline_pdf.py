#!/usr/bin/env python3
"""Generate the PDF fixture with nested bookmarks and unusual page boxes.

Used by the outline and page-tap tests. Like make_text_pdf.py it writes a
minimal PDF directly, so no PDF tool is needed.

Pages are 400 x 600 points. Every page has a magenta square of 12 points whose
center is at (106, 406) in PDF coordinates (from the bottom left of the paper),
which is where a tap test aims. Seen on the displayed page, from its top left:

    page 0  cover, with links                    (106, 194)
    page 1  Trees                                (106, 194)
    page 2  Oak                                  (106, 194)
    page 3  Birds, /Rotate 90                    (406, 106)
    page 4  Owl, cropped to [50 100 350 500]     (56, 94)
    page 5  Index, /Rotate 270 and cropped       (94, 274)

Bookmarks:

    Cover                     -> page 0
    Trees                     -> page 1
      Oak                     -> page 2, a named destination
      Growth rings            -> page 2, 300 points from the top
    Animals                   no destination
      Birds                   -> page 3, a GoTo action
        Owl                   -> page 4, at (50, 100) as displayed
    Index (in UTF-16)         -> page 5
    Website                   https://example.com/

Usage: python3 scripts/make_outline_pdf.py [output.pdf]
"""

import sys
from pathlib import Path

# Title, /Rotate, CropBox.
PAGES = [
    ("Field guide", 0, None),
    ("1 Trees", 0, None),
    ("1.1 Oak", 0, None),
    ("2 Birds", 90, None),
    ("2.1 Owl", 0, (50, 100, 350, 500)),
    ("Index", 270, (20, 40, 380, 500)),
]

FIRST_PAGE = 5


def page_ref(index: int) -> str:
    return f"{FIRST_PAGE + index * 2} 0 R"


# Title, what it points to, children.
OUTLINE = [
    ("Cover", f"/Dest [{page_ref(0)} /Fit]", []),
    (
        "Trees",
        f"/Dest [{page_ref(1)} /XYZ 0 600 null]",
        [
            ("Oak", "/Dest (oak)", []),
            ("Growth rings", f"/Dest [{page_ref(2)} /XYZ 40 300 null]", []),
        ],
    ),
    (
        "Animals",
        "",
        [
            (
                "Birds",
                f"/A << /S /GoTo /D [{page_ref(3)} /Fit] >>",
                [("Owl", f"/Dest [{page_ref(4)} /XYZ 100 400 null]", [])],
            ),
        ],
    ),
    ("Index \u7d22\u5f15", f"/Dest [{page_ref(5)} /Fit]", []),
    ("Website", "/A << /S /URI /URI (https://example.com/) >>", []),
]

LINKS = [
    ((40, 440, 220, 464), "Open the owl page", f"/Dest [{page_ref(4)} /XYZ 100 400 null]"),
    ((40, 340, 220, 364), "Open the website", "/A << /S /URI /URI (https://example.com/) >>"),
]


def text_string(text: str) -> str:
    if text.isascii():
        return f"({text})"
    return "<" + (b"\xfe\xff" + text.encode("utf-16-be")).hex() + ">"


def content(index: int) -> bytes:
    title, rotate, _ = PAGES[index]
    # Upright on the page as displayed.
    matrix = {0: "1 0 0 1 60 450", 90: "0 1 -1 0 80 120", 270: "0 -1 1 0 320 440"}[rotate]
    out = ["1 0 1 rg", "100 400 12 12 re f", "0 g", "BT", f"/F1 28 Tf {matrix} Tm ({title}) Tj", "ET"]
    if index == 0:
        out[4] = f"/F1 28 Tf 1 0 0 1 40 520 Tm ({title}) Tj"
        out.append("0 0 0.8 rg")
        for (left, bottom, _, _), label, _ in LINKS:
            out += ["BT", f"/F1 18 Tf {left} {bottom + 6} Td ({label}) Tj", "ET"]
    return "\n".join(out).encode("ascii")


def build_pdf() -> bytes:
    outline_root = FIRST_PAGE + len(PAGES) * 2
    links = outline_root + 1
    items: dict[int, str] = {}

    def add_items(entries: list, parent: int) -> tuple[int, int, int]:
        """Adds `entries` and what is below them; returns first, last, count."""
        numbers = []
        for _ in entries:
            numbers.append(links + len(LINKS) + len(items))
            items[numbers[-1]] = ""
        total = len(entries)
        for position, (title, target, children) in enumerate(entries):
            number = numbers[position]
            body = f"<< /Title {text_string(title)} /Parent {parent} 0 R {target}"
            if position > 0:
                body += f" /Prev {numbers[position - 1]} 0 R"
            if position + 1 < len(entries):
                body += f" /Next {numbers[position + 1]} 0 R"
            if children:
                first, last, count = add_items(children, number)
                body += f" /First {first} 0 R /Last {last} 0 R /Count {count}"
                total += count
            items[number] = body + " >>"
        return numbers[0], numbers[-1], total

    first, last, count = add_items(OUTLINE, outline_root)

    kids = " ".join(page_ref(i) for i in range(len(PAGES)))
    objects: list[bytes] = [
        (
            f"<< /Type /Catalog /Pages 2 0 R /Outlines {outline_root} 0 R /Names << /Dests 4 0 R >> >>"
        ).encode("ascii"),
        f"<< /Type /Pages /Kids [{kids}] /Count {len(PAGES)} >>".encode("ascii"),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        f"<< /Names [(oak) [{page_ref(2)} /XYZ 0 600 null]] >>".encode("ascii"),
    ]
    for index, (_, rotate, crop) in enumerate(PAGES):
        page = (
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 600] "
            "/Resources << /Font << /F1 3 0 R >> >> "
            f"/Contents {FIRST_PAGE + index * 2 + 1} 0 R"
        )
        if rotate:
            page += f" /Rotate {rotate}"
        if crop:
            page += " /CropBox [{} {} {} {}]".format(*crop)
        if index == 0:
            page += " /Annots [" + " ".join(f"{links + i} 0 R" for i in range(len(LINKS))) + "]"
        objects.append((page + " >>").encode("ascii"))
        stream = content(index)
        objects.append(
            f"<< /Length {len(stream)} >>\nstream\n".encode("ascii") + stream + b"\nendstream"
        )
    objects.append(
        f"<< /Type /Outlines /First {first} 0 R /Last {last} 0 R /Count {count} >>".encode("ascii")
    )
    for (left, bottom, right, top), _, target in LINKS:
        objects.append(
            (
                "<< /Type /Annot /Subtype /Link /Border [0 0 0] "
                f"/Rect [{left} {bottom} {right} {top}] {target} >>"
            ).encode("ascii")
        )
    objects += [items[number].encode("ascii") for number in sorted(items)]

    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode("ascii") + body + b"\nendobj\n"
    xref_offset = len(out)
    out += f"xref\n0 {len(objects) + 1}\n".encode("ascii")
    out += b"0000000000 65535 f \n"
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode("ascii")
    out += (
        f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
        f"startxref\n{xref_offset}\n%%EOF\n"
    ).encode("ascii")
    return bytes(out)


def main() -> None:
    destination = Path(
        sys.argv[1]
        if len(sys.argv) > 1
        else Path(__file__).resolve().parent.parent
        / "packages/flutter_pdfview/example/assets/demo-outline.pdf"
    )
    destination.write_bytes(build_pdf())
    print(f"wrote {destination} ({destination.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
