#!/usr/bin/env python3
"""Time a phone's first page, jump and zoom, for every PDF in a directory.

python3 scripts/bench/page_bench.py build/pages old.dylib new.dylib [--runs 15] [--only text]

The draws are those of PageRenderer on a phone 1080 pixels wide. Libraries take turns, and each
run opens the document again. Totals sum the minimum time of each step. The last columns show
the number of differing channels, the largest difference and the cumulative peak RSS increase
at each step in a fresh process, including the output buffer. With --peak-runs N the
reported peak is the median of N independent high-water marks.
"""

import argparse
import ctypes as ffi
import math
import resource
import statistics
import subprocess
import sys
import time
from collections import Counter
from pathlib import Path

from scan_bench import engine

WIDTH, VIEW = 1080, 2200
ZOOM = 2.5
PAGE = (595, 842)
STEPS = ("open", "first", "next", "jump", "zoom", "pan")


def page_tile(index, zoom=1.0, x=0, y=0, width=None, height=None):
    scale = WIDTH * zoom / PAGE[0]
    return (index, scale, x, y, width or WIDTH, height or math.ceil(PAGE[1] * scale))


ZOOMED = [page_tile(0, ZOOM, 768, y, 1280, height) for y, height in ((800, 1024), (1824, VIEW - 1024))]
PANNED = [page_tile(0, ZOOM, 2048, y, 652, height) for y, height in ((800, 1024), (1824, VIEW - 1024))]
DRAWS = ([page_tile(0)], [page_tile(1)], [page_tile(2), page_tile(0)], ZOOMED, PANNED)
BUFFER = WIDTH * math.ceil(PAGE[1] * WIDTH / PAGE[0]) * 4


def session(lib, data, keep=None, peaks=None):
    out = ffi.create_string_buffer(max(BUFFER, 1280 * 1200 * 4))
    start = time.perf_counter()
    doc = lib.fpv_open(data, len(data), None, 0)
    times = [(time.perf_counter() - start) * 1000]
    if doc <= 0:
        raise RuntimeError(f"open failed ({doc})")
    try:
        if peaks is not None:
            peaks.append(peak_rss())
        for step, tiles in enumerate(DRAWS):
            spent = 0.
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
            if peaks is not None:
                peaks.append(peak_rss())
        return times
    finally:
        lib.fpv_close(doc)


def difference(old, new):
    gaps = Counter(abs(a - b) for x, y in zip(old, new) if x != y for a, b in zip(x, y) if a != b)
    return f"{sum(gaps.values())}/{max(gaps)}" if gaps else "same"


def peak_rss():
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1 << 20 if sys.platform == "darwin" else 1 << 10)


def peak(library, path):
    result = subprocess.run([sys.executable, __file__, str(path), str(library), "--peak"],
                            check=True, capture_output=True, text=True)
    return result.stdout.strip()


def median_peaks(libraries, path, runs):
    samples = [[] for _ in libraries]
    for run in range(runs):
        for offset in range(len(libraries)):
            at = (run + offset) % len(libraries)
            samples[at].append([float(n) for n in peak(libraries[at], path).split("/")])
    return ["/".join(f"{statistics.median(col):.1f}" for col in zip(*rows)) for rows in samples]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("libraries", nargs="+", type=Path)
    parser.add_argument("--runs", type=int, default=15)
    parser.add_argument("--only", nargs="*")
    parser.add_argument("--peak-runs", type=int, default=1)
    parser.add_argument("--peak", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    libs = [engine(path) for path in args.libraries]
    if args.peak:
        data = args.directory.read_bytes()
        peaks = []
        before = peak_rss()
        session(libs[0], data, peaks=peaks)
        print("/".join(f"{value - before:.1f}" for value in peaks))
        return
    print("minimum/median ms".ljust(28), *(step.rjust(15) for step in STEPS), "  total  channels  peak MiB by step")
    totals = [0.] * len(libs)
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
        rss = median_peaks(args.libraries, path, args.peak_runs)
        for at, library in enumerate(args.libraries):
            steps = list(zip(*samples[at]))
            total = sum(map(min, steps))
            totals[at] += total
            cells = (f"{min(step):7.3f}/{statistics.median(step):7.3f}" for step in steps)
            print(f"{path.stem:12}{library.stem:16}", *cells, f"{total:7.2f}",
                  difference(pixels[0], pixels[at]).rjust(9), rss[at], flush=True)
    for library, total in zip(args.libraries, totals):
        print(f"{library.stem} total {total:.2f} ms")


if __name__ == "__main__":
    main()
