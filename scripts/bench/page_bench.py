#!/usr/bin/env python3
"""Time a phone's first page, jump and zoom, for every PDF in a directory.

python3 scripts/bench/page_bench.py build/pages old.dylib new.dylib [--runs 15] [--only text]

The draws are those of PageRenderer on a phone 1080 pixels wide. Libraries take turns, and each
run opens the document again. The last columns say how many pixels differ from the first library's,
the largest difference, and the peak memory of a fresh process that opens, jumps and zooms once.
"""

import argparse
import ctypes as ffi
import resource
import statistics
import subprocess
import sys
import time
from pathlib import Path

from scan_bench import engine

WIDTH, VIEW = 1080, 2200
ZOOM = 2.5
PAGE = (595, 842)
STEPS = ("open", "jump", "back", "zoom", "pan")


def page_tile(index, zoom=1.0, x=0, y=0, width=None, height=None):
    scale = WIDTH * zoom / PAGE[0]
    return (index, scale, x, y, width or WIDTH, height or int(PAGE[1] * scale))


ZOOMED = [page_tile(0, ZOOM, 768, y, 1280, height) for y, height in ((800, 1024), (1824, VIEW - 1024))]
PANNED = [page_tile(0, ZOOM, 2048, y, 652, height) for y, height in ((800, 1024), (1824, VIEW - 1024))]
DRAWS = ([page_tile(0)], [page_tile(1)], [page_tile(2), page_tile(0)], ZOOMED, PANNED)
BUFFER = WIDTH * int(PAGE[1] * WIDTH / PAGE[0]) * 4


def session(lib, data, keep=None):
    out = ffi.create_string_buffer(max(BUFFER, 1280 * 1200 * 4))
    times = []
    doc = 0
    for step, tiles in enumerate(DRAWS):
        start = time.perf_counter()
        if step == 0:
            doc = lib.fpv_open(data, len(data), None, 0)
            if doc <= 0:
                raise RuntimeError(f"open failed ({doc})")
        spent = time.perf_counter() - start
        for order, (index, scale, x, y, width, height) in enumerate(tiles):
            length = width * height * 4
            start = time.perf_counter()
            result = lib.fpv_render(doc, index, scale, x, y, width, height, 0, step * 8 + order, out, length)
            spent += time.perf_counter() - start
            if result:
                raise RuntimeError(f"render failed ({result})")
            if keep is not None:
                keep.append(bytes(memoryview(out)[:length]))
        times.append(spent * 1000)
    lib.fpv_close(doc)
    return times


def difference(old, new):
    if old == new:
        return "same"
    changed = largest = 0
    for a, b in zip(old, new):
        if a != b:
            for left, right in zip(a, b):
                if left != right:
                    changed += 1
                    largest = max(largest, abs(left - right))
    return f"{changed}/{largest}"


def peak(library, path):
    result = subprocess.run([sys.executable, __file__, str(path), str(library), "--peak"],
                            check=True, capture_output=True, text=True)
    return float(result.stdout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("libraries", nargs="+", type=Path)
    parser.add_argument("--runs", type=int, default=15)
    parser.add_argument("--only", nargs="*")
    parser.add_argument("--peak", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    libs = [engine(path) for path in args.libraries]
    if args.peak:
        data = args.directory.read_bytes()
        before = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        session(libs[0], data)
        after = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        print((after - before) / (1 << 20 if sys.platform == "darwin" else 1 << 10))
        return
    print("minimum/median ms".ljust(28), *(step.rjust(13) for step in STEPS), "   pixels  peak MiB")
    for path in sorted(args.directory.glob("*.pdf")):
        if args.only and path.stem not in args.only:
            continue
        data = path.read_bytes()
        pixels = [[] for _ in libs]
        for lib, kept in zip(libs, pixels):
            session(lib, data, kept)
        samples = [[] for _ in libs]
        for run in range(args.runs):
            for offset in range(len(libs)):
                at = (run + offset) % len(libs)
                samples[at].append(session(libs[at], data))
        for at, library in enumerate(args.libraries):
            cells = (f"{min(step):6.1f}/{statistics.median(step):6.1f}" for step in zip(*samples[at]))
            print(f"{path.stem:12}{library.stem:16}", *cells,
                  difference(pixels[0], pixels[at]).rjust(9), f"{peak(library, path):8.0f}", flush=True)


if __name__ == "__main__":
    main()
