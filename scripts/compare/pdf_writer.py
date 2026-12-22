"""Minimal deterministic PDF 1.7 writer and embedded-asset builders.

Pure standard library: generates byte-for-byte deterministic PDFs, TrueType
fonts, CFF (Type1C) fonts, baseline JPEGs, and CCITT Group 3/4 bitstreams
with no third-party dependencies or external font licenses.
"""

from __future__ import annotations

import math
import struct
import zlib
from dataclasses import dataclass, field


def pdf_str(text: str) -> str:
    if text.isascii():
        escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        return f"({escaped})"
    return "<" + (b"\xfe\xff" + text.encode("utf-16-be")).hex() + ">"


def pdf_hex(data: bytes) -> str:
    return "<" + data.hex() + ">"


class PdfBuilder:
    def __init__(self, version: str = "1.7") -> None:
        self.version = version
        self.objects: list[bytes] = []
        self.pages: list[int] = []
        self.catalog_extras: dict[str, str] = {}
        # Reserve object 1 (Catalog) and object 2 (Pages).
        self.objects.append(b"")
        self.objects.append(b"")

    def reserve(self) -> int:
        self.objects.append(b"")
        return len(self.objects)

    def set_obj(self, num: int, body: bytes | str) -> int:
        self.objects[num - 1] = body.encode("latin-1") if isinstance(body, str) else body
        return num

    def add_obj(self, body: bytes | str) -> int:
        raw = body.encode("latin-1") if isinstance(body, str) else body
        self.objects.append(raw)
        return len(self.objects)

    def add_stream(
        self,
        data: bytes | str,
        extra_dict: str = "",
        compress: bool = False,
    ) -> int:
        raw = data.encode("latin-1") if isinstance(data, str) else data
        filters = ""
        if compress:
            raw = zlib.compress(raw, level=9)
            filters = " /Filter /FlateDecode"
        header = f"<< /Length {len(raw)}{filters}"
        if extra_dict:
            header += " " + extra_dict.strip()
        header += " >>\nstream\n"
        return self.add_obj(header.encode("latin-1") + raw + b"\nendstream")

    def add_form_xobject(
        self,
        bbox: tuple[float, float, float, float],
        content: bytes | str,
        resources: str = "<< >>",
        extra: str = "",
    ) -> int:
        x0, y0, x1, y1 = bbox
        d = (
            f"/Type /XObject /Subtype /Form /FormType 1 "
            f"/BBox [{x0:g} {y0:g} {x1:g} {y1:g}] "
            f"/Resources {resources}"
        )
        if extra:
            d += " " + extra.strip()
        return self.add_stream(content, d)

    def add_std_font(self, base_font: str, encoding: str | None = "WinAnsiEncoding") -> int:
        enc = f" /Encoding /{encoding}" if encoding else ""
        return self.add_obj(f"<< /Type /Font /Subtype /Type1 /BaseFont /{base_font}{enc} >>")

    def add_page(
        self,
        content: bytes | str,
        media_box: tuple[float, float, float, float] = (0, 0, 320, 240),
        resources: str = "<< >>",
        annots: list[int] | None = None,
        crop_box: tuple[float, float, float, float] | None = None,
        rotate: int = 0,
        extra: str = "",
    ) -> int:
        content_id = self.add_stream(content)
        x0, y0, x1, y1 = media_box
        parts = [
            "/Type /Page",
            "/Parent 2 0 R",
            f"/MediaBox [{x0:g} {y0:g} {x1:g} {y1:g}]",
            f"/Resources {resources}",
            f"/Contents {content_id} 0 R",
        ]
        if crop_box is not None:
            cx0, cy0, cx1, cy1 = crop_box
            parts.append(f"/CropBox [{cx0:g} {cy0:g} {cx1:g} {cy1:g}]")
        if rotate:
            parts.append(f"/Rotate {rotate}")
        if annots:
            refs = " ".join(f"{a} 0 R" for a in annots)
            parts.append(f"/Annots [{refs}]")
        if extra:
            parts.append(extra.strip())
        page_id = self.add_obj("<< " + " ".join(parts) + " >>")
        self.pages.append(page_id)
        return page_id

    def build(self) -> bytes:
        catalog_parts = ["/Type /Catalog", "/Pages 2 0 R"]
        for k, v in self.catalog_extras.items():
            catalog_parts.append(f"/{k} {v}")
        self.set_obj(1, "<< " + " ".join(catalog_parts) + " >>")
        kids = " ".join(f"{p} 0 R" for p in self.pages)
        self.set_obj(2, f"<< /Type /Pages /Kids [{kids}] /Count {len(self.pages)} >>")

        out = bytearray(f"%PDF-{self.version}\n%\xe2\xe3\xcf\xd3\n".encode("latin-1"))
        offsets: list[int] = []
        for idx, body in enumerate(self.objects, start=1):
            offsets.append(len(out))
            out += f"{idx} 0 obj\n".encode("ascii") + body + b"\nendobj\n"
        xref_offset = len(out)
        out += f"xref\n0 {len(self.objects) + 1}\n".encode("ascii")
        out += b"0000000000 65535 f \n"
        for off in offsets:
            out += f"{off:010d} 00000 n \n".encode("ascii")
        out += (
            f"trailer\n<< /Size {len(self.objects) + 1} /Root 1 0 R >>\n"
            f"startxref\n{xref_offset}\n%%EOF\n"
        ).encode("ascii")
        return bytes(out)


# ---------------------------------------------------------------------------
# Pure-Python minimal TrueType (.ttf) and CFF (Type1C) font builders
# ---------------------------------------------------------------------------

Point = tuple[int, int]
Contour = list[Point]


def rect_cw(x0: int, y0: int, x1: int, y1: int) -> Contour:
    """Clockwise rectangle (outer contour in TrueType)."""
    return [(x0, y0), (x0, y1), (x1, y1), (x1, y0)]


def rect_ccw(x0: int, y0: int, x1: int, y1: int) -> Contour:
    """Counter-clockwise rectangle (inner hole in TrueType)."""
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


@dataclass
class GlyphDef:
    codepoint: int  # Unicode codepoint (-1 for .notdef)
    name: str
    width: int
    contours: list[Contour] = field(default_factory=list)  # TrueType winding (CW outer)
    sid: int = 0  # CFF Standard String ID (for CFF fonts)


def _sfnt_checksum(data: bytes) -> int:
    pad = (-len(data)) % 4
    padded = data + b"\x00" * pad
    total = 0
    for (val,) in struct.iter_unpack(">I", padded):
        total = (total + val) & 0xFFFFFFFF
    return total


def _encode_glyf_entry(contours: list[Contour]) -> bytes:
    if not contours:
        return b""
    all_pts = [pt for c in contours for pt in c]
    xs = [p[0] for p in all_pts]
    ys = [p[1] for p in all_pts]
    xmin, ymin, xmax, ymax = min(xs), min(ys), max(xs), max(ys)

    end_pts: list[int] = []
    idx = -1
    for c in contours:
        idx += len(c)
        end_pts.append(idx)

    buf = bytearray()
    buf += struct.pack(">hhhhh", len(contours), xmin, ymin, xmax, ymax)
    for ep in end_pts:
        buf += struct.pack(">H", ep)
    buf += struct.pack(">H", 0)  # instructionLength = 0
    # Flag 0x01 = on-curve; 16-bit signed deltas for both x and y.
    buf += bytes([0x01] * len(all_pts))

    prev_x = 0
    for x, _ in all_pts:
        buf += struct.pack(">h", x - prev_x)
        prev_x = x
    prev_y = 0
    for _, y in all_pts:
        buf += struct.pack(">h", y - prev_y)
        prev_y = y

    while len(buf) % 4 != 0:
        buf.append(0)
    return bytes(buf)


def _build_cmap_format4(cp_to_gid: dict[int, int]) -> bytes:
    # Build one segment per contiguous run of codepoints, plus 0xFFFF sentinel.
    cps = sorted(cp_to_gid.keys())
    segments: list[tuple[int, int, list[int]]] = []
    for cp in cps:
        gid = cp_to_gid[cp]
        if segments and cp == segments[-1][1] + 1 and gid == segments[-1][2][-1] + 1:
            start, _, gids = segments[-1]
            gids.append(gid)
            segments[-1] = (start, cp, gids)
        else:
            segments.append((cp, cp, [gid]))
    segments.append((0xFFFF, 0xFFFF, [0]))

    seg_count = len(segments)
    seg_count_x2 = seg_count * 2
    entry_selector = int(math.floor(math.log2(seg_count)))
    search_range = (1 << entry_selector) * 2
    range_shift = seg_count_x2 - search_range

    end_codes = bytearray()
    start_codes = bytearray()
    id_deltas = bytearray()
    id_range_offsets = bytearray()
    for start, end, gids in segments:
        end_codes += struct.pack(">H", end)
        start_codes += struct.pack(">H", start)
        delta = (gids[0] - start) & 0xFFFF if start != 0xFFFF else 1
        id_deltas += struct.pack(">H", delta)
        id_range_offsets += struct.pack(">H", 0)

    subtable = bytearray()
    length = 16 + 8 * seg_count
    subtable += struct.pack(
        ">HHHHHHH", 4, length, 0, seg_count_x2, search_range, entry_selector, range_shift
    )
    subtable += end_codes
    subtable += struct.pack(">H", 0)  # reservedPad
    subtable += start_codes
    subtable += id_deltas
    subtable += id_range_offsets

    # cmap header: version=0, numTables=1 (Platform 3, Encoding 1 -> offset 12)
    header = struct.pack(">HH", 0, 1) + struct.pack(">HHI", 3, 1, 12)
    return header + bytes(subtable)


def _build_name_table(family: str, ps_name: str) -> bytes:
    records_data = [
        (1, family),
        (2, "Regular"),
        (4, family),
        (6, ps_name),
    ]
    strings = bytearray()
    records = bytearray()
    for name_id, text in records_data:
        encoded = text.encode("utf-16-be")
        records += struct.pack(">HHHHHH", 3, 1, 0x0409, name_id, len(encoded), len(strings))
        strings += encoded
    storage_offset = 6 + len(records)
    return struct.pack(">HHH", 0, len(records_data), storage_offset) + bytes(records) + bytes(strings)


def build_truetype_font(glyphs: list[GlyphDef], family: str = "CorpusTTF", ps_name: str = "CorpusTTF") -> bytes:
    """Build a valid, minimal, deterministic SFNT TrueType font."""
    assert glyphs and glyphs[0].name == ".notdef"
    num_glyphs = len(glyphs)
    units_per_em = 1000
    ascent = 850
    descent = -150

    glyf_buf = bytearray()
    loca_offsets: list[int] = []
    max_points = 0
    max_contours = 0
    global_xmin, global_ymin, global_xmax, global_ymax = 0, 0, 0, 0
    have_bbox = False
    hmtx_buf = bytearray()
    max_adv = 0
    min_lsb = 0
    min_rsb = 0
    max_x_extent = 0
    cp_to_gid: dict[int, int] = {}

    for gid, g in enumerate(glyphs):
        loca_offsets.append(len(glyf_buf))
        entry = _encode_glyf_entry(g.contours)
        glyf_buf += entry
        pts = [pt for c in g.contours for pt in c]
        max_points = max(max_points, len(pts))
        max_contours = max(max_contours, len(g.contours))
        if pts:
            xs = [p[0] for p in pts]
            ys = [p[1] for p in pts]
            xmin, ymin, xmax, ymax = min(xs), min(ys), max(xs), max(ys)
            lsb = xmin
            rsb = g.width - xmax
            if not have_bbox:
                global_xmin, global_ymin, global_xmax, global_ymax = xmin, ymin, xmax, ymax
                min_lsb, min_rsb, max_x_extent = lsb, rsb, xmax
                have_bbox = True
            else:
                global_xmin = min(global_xmin, xmin)
                global_ymin = min(global_ymin, ymin)
                global_xmax = max(global_xmax, xmax)
                global_ymax = max(global_ymax, ymax)
                min_lsb = min(min_lsb, lsb)
                min_rsb = min(min_rsb, rsb)
                max_x_extent = max(max_x_extent, xmax)
        else:
            lsb = 0
        max_adv = max(max_adv, g.width)
        hmtx_buf += struct.pack(">Hh", g.width, lsb)
        if g.codepoint >= 0:
            cp_to_gid[g.codepoint] = gid
    loca_offsets.append(len(glyf_buf))

    loca_buf = b"".join(struct.pack(">I", off) for off in loca_offsets)

    head_buf = bytearray(
        struct.pack(
            ">IIIIHHqqhhhhHHhhh",
            0x00010000,
            0x00010000,
            0,
            0x5F0F3CF5,
            0x000B,
            units_per_em,
            0,
            0,
            global_xmin,
            global_ymin,
            global_xmax,
            global_ymax,
            0,
            8,
            2,
            1,
            0,
        )
    )
    assert len(head_buf) == 54

    hhea_buf = struct.pack(
        ">IhhhHhhhhhhhhhhhH",
        0x00010000,
        ascent,
        descent,
        0,
        max_adv,
        min_lsb,
        min_rsb,
        max_x_extent,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        num_glyphs,
    )
    assert len(hhea_buf) == 36

    maxp_buf = struct.pack(
        ">IHHHHHHHHHHHHHH",
        0x00010000,
        num_glyphs,
        max_points,
        max_contours,
        0,
        0,
        2,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
    )
    assert len(maxp_buf) == 32

    first_cp = min(cp_to_gid.keys()) if cp_to_gid else 0x20
    last_cp = max(cp_to_gid.keys()) if cp_to_gid else 0x20
    avg_w = sum(g.width for g in glyphs) // num_glyphs
    os2_buf = struct.pack(
        ">HhHHHhhhhhhhhhhh10sIIII4sHHHhhhHHIIhhHHH",
        4,  # version
        avg_w,
        400,  # weight
        5,  # width
        0,  # fsType
        650,
        600,
        0,
        75,
        650,
        600,
        0,
        350,
        50,
        300,
        0,  # sFamilyClass
        b"\x00" * 10,  # panose
        0,
        0,
        0,
        0,  # ulUnicodeRange1..4
        b"TEST",
        0x0040,  # fsSelection REGULAR
        first_cp,
        last_cp,
        ascent,
        descent,
        0,
        ascent,
        abs(descent),
        1,
        0,  # ulCodePageRange1..2
        500,  # sxHeight
        700,  # sCapHeight
        0,
        32,
        0,
    )
    assert len(os2_buf) == 96

    cmap_buf = _build_cmap_format4(cp_to_gid)
    name_buf = _build_name_table(family, ps_name)
    post_buf = struct.pack(">IihhIIIII", 0x00030000, 0, -100, 50, 0, 0, 0, 0, 0)
    assert len(post_buf) == 32

    tables: dict[bytes, bytes] = {
        b"OS/2": os2_buf,
        b"cmap": cmap_buf,
        b"glyf": bytes(glyf_buf),
        b"head": bytes(head_buf),
        b"hhea": hhea_buf,
        b"hmtx": bytes(hmtx_buf),
        b"loca": loca_buf,
        b"maxp": maxp_buf,
        b"name": name_buf,
        b"post": post_buf,
    }

    sorted_tags = sorted(tables.keys())
    num_tables = len(sorted_tags)
    entry_selector = int(math.floor(math.log2(num_tables)))
    search_range = (1 << entry_selector) * 16
    range_shift = num_tables * 16 - search_range

    header = struct.pack(">IHHHH", 0x00010000, num_tables, search_range, entry_selector, range_shift)
    directory = bytearray()
    body = bytearray()
    data_offset = 12 + num_tables * 16
    head_offset = 0

    for tag in sorted_tags:
        raw = tables[tag]
        if tag == b"head":
            head_offset = data_offset + len(body)
        directory += struct.pack(">4sIII", tag, _sfnt_checksum(raw), data_offset + len(body), len(raw))
        body += raw
        pad = (-len(raw)) % 4
        body += b"\x00" * pad

    font = bytearray(header + directory + body)
    total_csum = _sfnt_checksum(bytes(font))
    adjust = (0xB1B0AFBA - total_csum) & 0xFFFFFFFF
    struct.pack_into(">I", font, head_offset + 8, adjust)
    return bytes(font)


def _cff_index(items: list[bytes]) -> bytes:
    if not items:
        return struct.pack(">H", 0)
    total = sum(len(i) for i in items)
    off_size = 1 if total + 1 < 256 else (2 if total + 1 < 65536 else 4)
    fmt = {1: ">B", 2: ">H", 4: ">I"}[off_size]
    out = bytearray(struct.pack(">HB", len(items), off_size))
    offset = 1
    out += struct.pack(fmt, offset)
    for item in items:
        offset += len(item)
        out += struct.pack(fmt, offset)
    for item in items:
        out += item
    return bytes(out)


def _cff_dict_int32(val: int) -> bytes:
    return struct.pack(">Bi", 29, val)


def _cff_dict_int16(val: int) -> bytes:
    return struct.pack(">Bh", 28, val)


def _t2_int(val: int) -> bytes:
    if -107 <= val <= 107:
        return bytes([val + 139])
    return struct.pack(">Bh", 28, val)


def _build_t2_charstring(contours: list[Contour]) -> bytes:
    # CFF outer winding is CCW (reverse of our CW TrueType contours).
    out = bytearray()
    cx, cy = 0, 0
    for contour in contours:
        pts = list(reversed(contour))
        x0, y0 = pts[0]
        out += _t2_int(x0 - cx) + _t2_int(y0 - cy) + bytes([21])  # rmoveto
        cx, cy = x0, y0
        for x, y in pts[1:]:
            out += _t2_int(x - cx) + _t2_int(y - cy) + bytes([5])  # rlineto
            cx, cy = x, y
    out.append(14)  # endchar
    return bytes(out)


def build_cff_font(glyphs: list[GlyphDef], font_name: str = "CorpusCFF", default_width: int = 650) -> bytes:
    """Build a valid, minimal, deterministic CFF 1.0 (Type1C) font."""
    assert glyphs and glyphs[0].name == ".notdef"
    header = bytes([1, 0, 4, 1])
    name_index = _cff_index([font_name.encode("ascii")])
    string_index = _cff_index([])
    gsubr_index = _cff_index([])

    charset = bytearray([0])  # format 0
    for g in glyphs[1:]:
        charset += struct.pack(">H", g.sid)

    charstrings = _cff_index([_build_t2_charstring(g.contours) for g in glyphs])
    private_dict = _cff_dict_int16(default_width) + bytes([20]) + _cff_dict_int16(0) + bytes([21])

    def make_top_dict(charset_off: int, charstrings_off: int, private_off: int) -> bytes:
        d = bytearray()
        for v in (0, -200, 1000, 850):
            d += _cff_dict_int16(v)
        d.append(5)  # FontBBox
        d += _cff_dict_int32(charset_off) + bytes([15])  # charset
        d += _cff_dict_int32(charstrings_off) + bytes([17])  # CharStrings
        d += _cff_dict_int32(len(private_dict)) + _cff_dict_int32(private_off) + bytes([18])  # Private
        return bytes(d)

    # Fixed-size Top DICT because offsets always use 5-byte int32.
    dummy_top_index = _cff_index([make_top_dict(0, 0, 0)])
    prefix_len = len(header) + len(name_index) + len(dummy_top_index) + len(string_index) + len(gsubr_index)
    charset_off = prefix_len
    charstrings_off = charset_off + len(charset)
    private_off = charstrings_off + len(charstrings)

    top_index = _cff_index([make_top_dict(charset_off, charstrings_off, private_off)])
    assert len(top_index) == len(dummy_top_index)
    return header + name_index + top_index + string_index + gsubr_index + bytes(charset) + charstrings + private_dict


# ---------------------------------------------------------------------------
# Geometric glyph library (100% authored here: Latin, Arabic, CJK)
# ---------------------------------------------------------------------------


def _stroke(x0: int, y0: int, x1: int, y1: int, t: int = 80) -> Contour:
    """Axis-aligned or diagonal thick stroke as a clockwise quad."""
    dx, dy = x1 - x0, y1 - y0
    length = math.hypot(dx, dy)
    if length == 0:
        return rect_cw(x0 - t // 2, y0 - t // 2, x0 + t // 2, y0 + t // 2)
    nx = -dy / length * (t / 2)
    ny = dx / length * (t / 2)
    p0 = (round(x0 + nx), round(y0 + ny))
    p1 = (round(x1 + nx), round(y1 + ny))
    p2 = (round(x1 - nx), round(y1 - ny))
    p3 = (round(x0 - nx), round(y0 - ny))
    # Ensure clockwise area (signed area < 0 in y-up coordinates).
    pts = [p0, p1, p2, p3]
    area2 = sum(pts[i][0] * pts[(i + 1) % 4][1] - pts[(i + 1) % 4][0] * pts[i][1] for i in range(4))
    return pts if area2 < 0 else list(reversed(pts))


def latin_glyphs() -> list[GlyphDef]:
    """Minimal geometric Latin uppercase + digits for TTF and CFF tests."""
    # Standard CFF SIDs: space=1, 0..9=17..26, A..Z=34..59
    t = 90
    g: list[GlyphDef] = [
        GlyphDef(-1, ".notdef", 650, [rect_cw(60, 0, 590, 700), rect_ccw(130, 70, 520, 630)], sid=0),
        GlyphDef(0x20, "space", 650, [], sid=1),
        GlyphDef(
            ord("A"),
            "A",
            650,
            [_stroke(80, 0, 325, 700, t), _stroke(570, 0, 325, 700, t), rect_cw(170, 220, 480, 310)],
            sid=34,
        ),
        GlyphDef(
            ord("C"),
            "C",
            650,
            [rect_cw(80, 0, 170, 700), rect_cw(80, 610, 560, 700), rect_cw(80, 0, 560, 90)],
            sid=36,
        ),
        GlyphDef(
            ord("E"),
            "E",
            650,
            [
                rect_cw(80, 0, 170, 700),
                rect_cw(80, 610, 560, 700),
                rect_cw(80, 310, 480, 400),
                rect_cw(80, 0, 560, 90),
            ],
            sid=38,
        ),
        GlyphDef(
            ord("F"),
            "F",
            650,
            [rect_cw(80, 0, 170, 700), rect_cw(80, 610, 560, 700), rect_cw(80, 310, 480, 400)],
            sid=39,
        ),
        GlyphDef(
            ord("H"),
            "H",
            650,
            [rect_cw(80, 0, 170, 700), rect_cw(480, 0, 570, 700), rect_cw(80, 310, 570, 400)],
            sid=41,
        ),
        GlyphDef(
            ord("O"),
            "O",
            650,
            [rect_cw(80, 0, 570, 700), rect_ccw(170, 90, 480, 610)],
            sid=48,
        ),
        GlyphDef(
            ord("P"),
            "P",
            650,
            [
                rect_cw(80, 0, 170, 700),
                rect_cw(80, 610, 540, 700),
                rect_cw(450, 340, 540, 700),
                rect_cw(80, 340, 540, 430),
            ],
            sid=49,
        ),
        GlyphDef(
            ord("R"),
            "R",
            650,
            [
                rect_cw(80, 0, 170, 700),
                rect_cw(80, 610, 540, 700),
                rect_cw(450, 340, 540, 700),
                rect_cw(80, 340, 540, 430),
                _stroke(310, 380, 550, 0, t),
            ],
            sid=51,
        ),
        GlyphDef(
            ord("T"),
            "T",
            650,
            [rect_cw(60, 610, 590, 700), rect_cw(280, 0, 370, 700)],
            sid=53,
        ),
        GlyphDef(
            ord("U"),
            "U",
            650,
            [rect_cw(80, 0, 170, 700), rect_cw(480, 0, 570, 700), rect_cw(80, 0, 570, 90)],
            sid=54,
        ),
        GlyphDef(
            ord("Y"),
            "Y",
            650,
            [_stroke(80, 700, 325, 350, t), _stroke(570, 700, 325, 350, t), rect_cw(280, 0, 370, 380)],
            sid=58,
        ),
        GlyphDef(
            ord("1"),
            "one",
            650,
            [rect_cw(280, 0, 370, 700), rect_cw(180, 570, 370, 660), rect_cw(160, 0, 490, 90)],
            sid=18,
        ),
        GlyphDef(
            ord("2"),
            "two",
            650,
            [
                rect_cw(100, 610, 550, 700),
                rect_cw(460, 340, 550, 700),
                rect_cw(100, 340, 550, 430),
                rect_cw(100, 0, 190, 430),
                rect_cw(100, 0, 550, 90),
            ],
            sid=19,
        ),
        GlyphDef(
            ord("3"),
            "three",
            650,
            [
                rect_cw(100, 610, 550, 700),
                rect_cw(460, 0, 550, 700),
                rect_cw(160, 310, 550, 400),
                rect_cw(100, 0, 550, 90),
            ],
            sid=20,
        ),
    ]
    return g


def arabic_glyphs() -> list[GlyphDef]:
    """Minimal geometric Arabic glyphs (سلام / مرحبا) for CIDFontType2."""
    return [
        GlyphDef(-1, ".notdef", 700, [rect_cw(60, 0, 640, 700), rect_ccw(140, 80, 560, 620)]),
        GlyphDef(0x0020, "space", 400, []),
        # U+0633 SEEN (س) - three teeth + baseline connector
        GlyphDef(
            0x0633,
            "seen",
            700,
            [
                rect_cw(40, 200, 660, 290),
                rect_cw(120, 200, 210, 460),
                rect_cw(310, 200, 400, 460),
                rect_cw(500, 200, 590, 460),
            ],
        ),
        # U+0644 LAM (ل) - tall vertical + baseline foot
        GlyphDef(
            0x0644,
            "lam",
            500,
            [rect_cw(260, 200, 360, 760), rect_cw(40, 200, 360, 290)],
        ),
        # U+0627 ALEF (ا) - tall vertical stroke
        GlyphDef(0x0627, "alef", 360, [rect_cw(130, 180, 230, 760)]),
        # U+0645 MEEM (م) - loop + descending tail
        GlyphDef(
            0x0645,
            "meem",
            600,
            [rect_cw(180, 200, 460, 460), rect_ccw(250, 270, 390, 390), rect_cw(180, -40, 270, 240)],
        ),
        # U+0631 REH (ر) - curved descending stroke
        GlyphDef(
            0x0631,
            "reh",
            450,
            [rect_cw(220, 140, 320, 400), _stroke(270, 180, 90, 20, 90)],
        ),
        # U+062D HAH (ح) - top bar + diagonal + baseline
        GlyphDef(
            0x062D,
            "hah",
            650,
            [_stroke(140, 430, 520, 430, 85), _stroke(500, 430, 180, 220, 85), rect_cw(40, 200, 610, 290)],
        ),
        # U+0628 BEH (ب) - bowl + dot below
        GlyphDef(
            0x0628,
            "beh",
            600,
            [
                rect_cw(40, 200, 560, 290),
                rect_cw(460, 200, 560, 410),
                rect_cw(240, 30, 350, 130),
            ],
        ),
    ]


def chinese_glyphs() -> list[GlyphDef]:
    """Minimal geometric CJK glyphs (中文日月山水王大) for CIDFontType2."""
    return [
        GlyphDef(-1, ".notdef", 1000, [rect_cw(80, 0, 920, 840), rect_ccw(160, 80, 840, 760)]),
        # U+4E2D 中
        GlyphDef(
            0x4E2D,
            "zhong",
            1000,
            [
                rect_cw(160, 280, 840, 660),
                rect_ccw(250, 360, 750, 580),
                rect_cw(455, 40, 545, 820),
            ],
        ),
        # U+6587 文
        GlyphDef(
            0x6587,
            "wen",
            1000,
            [
                rect_cw(455, 680, 545, 820),
                rect_cw(140, 580, 860, 660),
                _stroke(700, 600, 180, 60, 80),
                _stroke(300, 600, 820, 60, 80),
            ],
        ),
        # U+65E5 日
        GlyphDef(
            0x65E5,
            "ri",
            1000,
            [
                rect_cw(220, 80, 780, 780),
                rect_ccw(310, 470, 690, 700),
                rect_ccw(310, 160, 690, 390),
            ],
        ),
        # U+6708 月
        GlyphDef(
            0x6708,
            "yue",
            1000,
            [
                rect_cw(220, 60, 310, 780),
                rect_cw(220, 700, 780, 780),
                rect_cw(690, 60, 780, 780),
                rect_cw(220, 490, 780, 565),
                rect_cw(220, 290, 780, 365),
            ],
        ),
        # U+5C71 山
        GlyphDef(
            0x5C71,
            "shan",
            1000,
            [
                rect_cw(455, 100, 545, 800),
                rect_cw(160, 100, 250, 560),
                rect_cw(750, 100, 840, 560),
                rect_cw(160, 100, 840, 190),
            ],
        ),
        # U+6C34 水
        GlyphDef(
            0x6C34,
            "shui",
            1000,
            [
                rect_cw(455, 80, 545, 820),
                rect_cw(160, 480, 400, 560),
                _stroke(390, 510, 160, 140, 80),
                _stroke(820, 680, 540, 420, 80),
                _stroke(540, 440, 860, 120, 80),
            ],
        ),
        # U+738B 王
        GlyphDef(
            0x738B,
            "wang",
            1000,
            [
                rect_cw(180, 680, 820, 765),
                rect_cw(240, 390, 760, 475),
                rect_cw(120, 100, 880, 185),
                rect_cw(455, 100, 545, 765),
            ],
        ),
        # U+5927 大
        GlyphDef(
            0x5927,
            "da",
            1000,
            [
                rect_cw(140, 490, 860, 575),
                rect_cw(455, 420, 545, 820),
                _stroke(500, 480, 140, 60, 85),
                _stroke(500, 480, 860, 60, 85),
            ],
        ),
    ]


# ---------------------------------------------------------------------------
# Pure-Python deterministic baseline JPEG encoder (8x8 DCT + Annex K Huffman)
# ---------------------------------------------------------------------------

_ZIGZAG = [
    0, 1, 8, 16, 9, 2, 3, 10,
    17, 24, 32, 25, 18, 11, 4, 5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
]

# Standard Annex K DC/AC Huffman specifications (bits counts + symbol values).
_STD_DC_LUM_BITS = [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0]
_STD_DC_LUM_VALS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
_STD_DC_CHR_BITS = [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0]
_STD_DC_CHR_VALS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]

_STD_AC_LUM_BITS = [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 125]
_STD_AC_LUM_VALS = [
    0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07,
    0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08, 0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0,
    0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0A, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28,
    0x29, 0x2A, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
    0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
    0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
    0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7,
    0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
    0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2,
    0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
    0xF9, 0xFA,
]
_STD_AC_CHR_BITS = [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 119]
_STD_AC_CHR_VALS = [
    0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71,
    0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0,
    0x15, 0x62, 0x72, 0xD1, 0x0A, 0x16, 0x24, 0x34, 0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26,
    0x27, 0x28, 0x29, 0x2A, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
    0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68,
    0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
    0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5,
    0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3,
    0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA,
    0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
    0xF9, 0xFA,
]

_COS_TABLE = [[math.cos((2 * x + 1) * u * math.pi / 16.0) for x in range(8)] for u in range(8)]


def _build_huff_table(bits: list[int], vals: list[int]) -> dict[int, tuple[int, int]]:
    table: dict[int, tuple[int, int]] = {}
    code = 0
    idx = 0
    for length in range(1, 17):
        for _ in range(bits[length - 1]):
            table[vals[idx]] = (code, length)
            code += 1
            idx += 1
        code <<= 1
    return table


def _jpeg_magnitude(val: int) -> tuple[int, int]:
    if val == 0:
        return 0, 0
    abs_v = abs(val)
    size = abs_v.bit_length()
    bits = val if val > 0 else ((1 << size) - 1 + val)
    return size, bits


def _dct_8x8(block: list[float], quant: list[int]) -> list[int]:
    # Separable 2D DCT.
    tmp = [0.0] * 64
    for y in range(8):
        row = block[y * 8 : y * 8 + 8]
        for u in range(8):
            cu = 0.7071067811865476 if u == 0 else 1.0
            s = sum(row[x] * _COS_TABLE[u][x] for x in range(8))
            tmp[y * 8 + u] = 0.5 * cu * s
    out = [0] * 64
    for u in range(8):
        for v in range(8):
            cv = 0.7071067811865476 if v == 0 else 1.0
            s = sum(tmp[y * 8 + u] * _COS_TABLE[v][y] for y in range(8))
            out[v * 8 + u] = round((0.5 * cv * s) / quant[v * 8 + u])
    return out


class _BitWriter:
    def __init__(self, byte_stuff: bool = False) -> None:
        self.buf = bytearray()
        self.acc = 0
        self.nbits = 0
        self.byte_stuff = byte_stuff

    def write(self, code: int, length: int) -> None:
        self.acc = (self.acc << length) | (code & ((1 << length) - 1))
        self.nbits += length
        while self.nbits >= 8:
            self.nbits -= 8
            b = (self.acc >> self.nbits) & 0xFF
            self.buf.append(b)
            if self.byte_stuff and b == 0xFF:
                self.buf.append(0x00)

    def flush(self, pad_bit: int = 1) -> bytes:
        if self.nbits > 0:
            rem = 8 - self.nbits
            pad = ((1 << rem) - 1) if pad_bit else 0
            self.write(pad, rem)
        return bytes(self.buf)


def build_jpeg(width: int, height: int, rgb: bytes) -> bytes:
    """Encode an RGB buffer (width and height multiples of 8) as baseline JPEG."""
    assert width % 8 == 0 and height % 8 == 0
    assert len(rgb) == width * height * 3

    q_lum = [4] * 64
    q_chr = [4] * 64
    dc_lum = _build_huff_table(_STD_DC_LUM_BITS, _STD_DC_LUM_VALS)
    dc_chr = _build_huff_table(_STD_DC_CHR_BITS, _STD_DC_CHR_VALS)
    ac_lum = _build_huff_table(_STD_AC_LUM_BITS, _STD_AC_LUM_VALS)
    ac_chr = _build_huff_table(_STD_AC_CHR_BITS, _STD_AC_CHR_VALS)

    out = bytearray(b"\xff\xd8")  # SOI
    # APP0 JFIF
    out += b"\xff\xe0" + struct.pack(">H", 16) + b"JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
    # DQT 0 & 1
    out += b"\xff\xdb" + struct.pack(">HB", 67, 0) + bytes(q_lum[_ZIGZAG[i]] for i in range(64))
    out += b"\xff\xdb" + struct.pack(">HB", 67, 1) + bytes(q_chr[_ZIGZAG[i]] for i in range(64))
    # SOF0 (Baseline DCT, 8-bit, 3 components 4:4:4)
    out += b"\xff\xc0" + struct.pack(">HBHHB", 17, 8, height, width, 3)
    out += bytes([1, 0x11, 0, 2, 0x11, 1, 3, 0x11, 1])

    # DHT
    for tc_th, bits, vals in (
        (0x00, _STD_DC_LUM_BITS, _STD_DC_LUM_VALS),
        (0x01, _STD_DC_CHR_BITS, _STD_DC_CHR_VALS),
        (0x10, _STD_AC_LUM_BITS, _STD_AC_LUM_VALS),
        (0x11, _STD_AC_CHR_BITS, _STD_AC_CHR_VALS),
    ):
        out += b"\xff\xc4" + struct.pack(">HB", 3 + 16 + len(vals), tc_th) + bytes(bits) + bytes(vals)

    # SOS
    out += b"\xff\xda" + struct.pack(">HB", 12, 3) + bytes([1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0])

    bw = _BitWriter(byte_stuff=True)
    prev_dc = [0, 0, 0]

    def encode_block(coeffs: list[int], comp_idx: int, dc_tbl: dict, ac_tbl: dict) -> None:
        zz = [coeffs[_ZIGZAG[i]] for i in range(64)]
        diff = zz[0] - prev_dc[comp_idx]
        prev_dc[comp_idx] = zz[0]
        sz, bits = _jpeg_magnitude(diff)
        bw.write(*dc_tbl[sz])
        if sz:
            bw.write(bits, sz)
        zeros = 0
        for i in range(1, 64):
            val = zz[i]
            if val == 0:
                zeros += 1
            else:
                while zeros >= 16:
                    bw.write(*ac_tbl[0xF0])
                    zeros -= 16
                sz, bits = _jpeg_magnitude(val)
                bw.write(*ac_tbl[(zeros << 4) | sz])
                bw.write(bits, sz)
                zeros = 0
        if zeros > 0:
            bw.write(*ac_tbl[0x00])

    for by in range(0, height, 8):
        for bx in range(0, width, 8):
            yb: list[float] = []
            cbb: list[float] = []
            crb: list[float] = []
            for y in range(by, by + 8):
                base = (y * width + bx) * 3
                for x in range(8):
                    r = rgb[base + x * 3]
                    g = rgb[base + x * 3 + 1]
                    b = rgb[base + x * 3 + 2]
                    yb.append(0.299 * r + 0.587 * g + 0.114 * b - 128.0)
                    cbb.append(-0.168736 * r - 0.331264 * g + 0.5 * b)
                    crb.append(0.5 * r - 0.418688 * g - 0.081312 * b)
            encode_block(_dct_8x8(yb, q_lum), 0, dc_lum, ac_lum)
            encode_block(_dct_8x8(cbb, q_chr), 1, dc_chr, ac_chr)
            encode_block(_dct_8x8(crb, q_chr), 2, dc_chr, ac_chr)

    out += bw.flush(pad_bit=1)
    out += b"\xff\xd9"  # EOI
    return bytes(out)


# ---------------------------------------------------------------------------
# Pure-Python CCITT Group 3 1D (/K 0) and Group 4 2D (/K -1) encoders
# ---------------------------------------------------------------------------

_WHITE_TERM = [
    "00110101", "000111", "0111", "1000", "1011", "1100", "1110", "1111",
    "10011", "10100", "00111", "01000", "001000", "000011", "110100", "110101",
    "101010", "101011", "0100111", "0001100", "0001000", "0010111", "0000011", "0000100",
    "0101000", "0101011", "0010011", "0100100", "0011000", "00000010", "00000011", "00011010",
    "00011011", "00010010", "00010011", "00010100", "00010101", "00010110", "00010111", "00101000",
    "00101001", "00101010", "00101011", "00101100", "00101101", "00000100", "00000101", "00001010",
    "00001011", "01010010", "01010011", "01010100", "01010101", "00100100", "00100101", "01011000",
    "01011001", "01011010", "01011011", "01001010", "01001011", "00110010", "00110011", "00110100",
]
_WHITE_MAKEUP = {64: "11011", 128: "10010", 192: "010111", 256: "0110111"}

_BLACK_TERM = [
    "0000110111", "010", "11", "10", "011", "0011", "0010", "00011",
    "000101", "000100", "0000100", "0000101", "0000111", "00000100", "00000111", "000011000",
    "0000010111", "0000011000", "0000001000", "00001100111", "00001101000", "00001101100",
    "00000110111", "00000101000", "00000010111", "00000011000", "000011001010", "000011001011",
    "000011001100", "000011001101", "000001101000", "000001101001", "000001101010",
    "000001101011", "000011010010", "000011010011", "000011010100", "000011010101",
    "000011010110", "000011010111", "000001101100", "000001101101", "000011011010",
    "000011011011", "000001010100", "000001010101", "000001010110", "000001010111",
    "000001100100", "000001100101", "000001010010", "000001010011", "000000100100",
    "000000110111", "000000111000", "000000100111", "000000101000", "000001011000",
    "000001011001", "000000101011", "000000101100", "000001011010", "000001100110",
    "000001100111",
]
_BLACK_MAKEUP = {64: "0000001111", 128: "000011001000", 192: "000011001001", 256: "000001011011"}


def _write_bits_str(bw: _BitWriter, s: str) -> None:
    bw.write(int(s, 2), len(s))


def _encode_ccitt_run(bw: _BitWriter, length: int, black: bool) -> None:
    term = _BLACK_TERM if black else _WHITE_TERM
    makeup = _BLACK_MAKEUP if black else _WHITE_MAKEUP
    while length >= 64:
        chunk = min(256, (length // 64) * 64)
        _write_bits_str(bw, makeup[chunk])
        length -= chunk
    _write_bits_str(bw, term[length])


def build_ccitt_g3_1d(rows: list[list[int]]) -> bytes:
    """Encode 0=white, 1=black rows as CCITT Group 3 1D (/K 0, no EOL)."""
    bw = _BitWriter(byte_stuff=False)
    for row in rows:
        pos = 0
        color = 0  # Always starts with a white run.
        n = len(row)
        while pos < n:
            start = pos
            while pos < n and row[pos] == color:
                pos += 1
            _encode_ccitt_run(bw, pos - start, black=bool(color))
            color ^= 1
    return bw.flush(pad_bit=0)


def _next_change(row: list[int], start: int, color: int) -> int:
    n = len(row)
    i = max(0, start)
    while i < n and row[i] == color:
        i += 1
    return i


def build_ccitt_g4(rows: list[list[int]]) -> bytes:
    """Encode 0=white, 1=black rows as CCITT Group 4 2D (/K -1) with EOFB."""
    bw = _BitWriter(byte_stuff=False)
    width = len(rows[0])
    ref = [0] * width
    v_codes = {
        0: "1",
        1: "011",
        -1: "010",
        2: "000011",
        -2: "000010",
        3: "0000011",
        -3: "0000010",
    }
    for row in rows:
        a0 = -1
        color = 0
        while a0 < width:
            if a0 == -1:
                a1 = _next_change(row, 0, 0)
            else:
                a1 = _next_change(row, a0, color)
            # Find b1: first changing element in ref strictly right of a0 with opposite color.
            b_search = 0 if a0 < 0 else a0
            b1 = b_search
            if b1 < width:
                # If ref[b1] is already opposite color and b1 == a0 (only when a0 >= 0), skip it.
                if a0 >= 0 and ref[b1] != color:
                    b1 = _next_change(ref, b1, ref[b1])
                b1 = _next_change(ref, b1, color)
            b2 = _next_change(ref, b1, 1 - color) if b1 < width else width

            if b2 < a1:
                _write_bits_str(bw, "0001")  # Pass mode
                a0 = b2
            elif abs(a1 - b1) <= 3:
                _write_bits_str(bw, v_codes[a1 - b1])
                a0 = a1
                color ^= 1
            else:
                a2 = _next_change(row, a1, 1 - color) if a1 < width else width
                _write_bits_str(bw, "001")  # Horizontal mode
                a0_pos = 0 if a0 < 0 else a0
                _encode_ccitt_run(bw, a1 - a0_pos, black=bool(color))
                _encode_ccitt_run(bw, a2 - a1, black=bool(1 - color))
                a0 = a2
        ref = row
    # EOFB (two EOL codes)
    _write_bits_str(bw, "000000000001000000000001")
    return bw.flush(pad_bit=0)
