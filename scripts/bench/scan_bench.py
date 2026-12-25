#!/usr/bin/env python3
"""Time make_scans.py fixtures against release engine libraries and verify their pixels.

python3 scripts/bench/scan_bench.py build/scans original.dylib round1.dylib current.dylib
Use --original-grid for the first library's pre-2.6 fit tiles.
"""

import argparse
import ctypes as ffi
import statistics
import time
from pathlib import Path

# The engine may draw the halves of a long page apart, which rounds the lower one differently.
TOLERANCE = {"vector": 2}


def measure(lib, data, original_grid=False, tiles=None):
    doc = lib.fpv_open(data, len(data), None, 0)
    if doc <= 0:
        raise RuntimeError(f"open failed ({doc})")
    out = ffi.create_string_buffer(1024 * 1024 * 4)
    order = (0,) if lib.fpv_abi_version() >= 4 else ()

    def render(page, scale, x, y, width, height):
        length = width * height * 4
        result = lib.fpv_render(doc, page, ffi.c_float(scale), x, y, width, height, 0, *order, out, length)
        if result:
            raise RuntimeError(f"render failed ({result})")
        if tiles is not None:
            tiles.append(bytes(memoryview(out)[:length]))

    def fit(page):
        if original_grid:
            for y, height in [(0, 1024), (1024, 505)]:
                for x, width in [(0, 1024), (1024, 56)]:
                    render(page, 1080 / 595, x, y, width, height)
        else:
            for y, height in [(0, 970), (970, 559)]:
                render(page, 1080 / 595, 0, y, 1080, height)

    try:
        start = time.perf_counter()
        render(0, 768 / 842, 0, 0, 543, 768)
        preview = time.perf_counter() - start
        fit(0)
        start = time.perf_counter()
        render(1, 768 / 842, 0, 0, 543, 768)
        fit(1)
        jump = time.perf_counter() - start
        start = time.perf_counter()
        for y in (0, 1024, 2048):
            for x in (0, 1024):
                render(1, 2700 / 595, x, y, 1024, 1024)
        return tuple(t * 1000 for t in (preview, jump, time.perf_counter() - start))
    finally:
        lib.fpv_close(doc)


def largest_difference(old, new):
    return max((abs(a - b) for x, y in zip(old, new) if x != y for a, b in zip(x, y)), default=0)


def engine(path):
    lib = ffi.CDLL(str(path.resolve()))
    lib.fpv_open.argtypes = [ffi.c_char_p, ffi.c_size_t, ffi.c_char_p, ffi.c_size_t]
    integers = 6 if lib.fpv_abi_version() >= 4 else 5
    lib.fpv_render.argtypes = [ffi.c_int, ffi.c_int, ffi.c_float, *([ffi.c_int] * integers),
                               ffi.c_void_p, ffi.c_size_t]
    lib.fpv_close.argtypes = [ffi.c_int]
    lib.fpv_close.restype = None
    return lib


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("libraries", nargs="+", type=Path)
    parser.add_argument("--original-grid", action="store_true")
    parser.add_argument("--runs", type=int, default=5)
    args = parser.parse_args()
    libs = [engine(path) for path in args.libraries]
    print("document library preview_ms jump_ms zoom_ms (median[min,max])")
    for path in sorted(args.directory.glob("*.pdf")):
        data = path.read_bytes()
        pixels = [[] for _ in libs]
        for lib, tiles in zip(libs, pixels):
            measure(lib, data, tiles=tiles)
        for library, tiles in zip(args.libraries[1:], pixels[1:]):
            difference = largest_difference(pixels[0], tiles)
            if difference > TOLERANCE.get(path.stem, 0):
                raise RuntimeError(f"{path.name} pixels of {library.name} differ by up to {difference}")
        timings = [[] for _ in libs]
        for run in range(args.runs):
            for offset in range(len(libs)):
                i = (run + offset) % len(libs)
                timings[i].append(measure(libs[i], data, args.original_grid and i == 0))
        for library, samples in zip(args.libraries, timings):
            print(path.stem, library.name, *(
                f"{statistics.median(t):.2f}[{min(t):.2f},{max(t):.2f}]" for t in zip(*samples)
            ), flush=True)


if __name__ == "__main__":
    main()
