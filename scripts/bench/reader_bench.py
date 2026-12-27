#!/usr/bin/env python3
"""Separate visible work, idle work and preview latency at phone width.

python3 scripts/bench/reader_bench.py build/pages build/current.dylib --runs 9

Idle is the full second-page render after the first has finished. A completed
prefetch needs no further engine work on a turn. The preview trial opens a new
document. Sharp time includes the preview, both measured since the open began.
CPU time includes the helper threads. It estimates work, not energy consumption.
These are engine times and do not include the final Flutter upload.
"""
import argparse
import ctypes as ffi
import math
import time
from pathlib import Path

from page_bench import BUFFER, PAGE, WIDTH
from scan_bench import engine


def read(lib, data, preview, keep=None):
    out = ffi.create_string_buffer(BUFFER)
    cpu = time.process_time()
    start = time.perf_counter()
    doc = lib.fpv_open(data, len(data), None, 0)
    if doc <= 0:
        raise RuntimeError(f"open failed ({doc})")

    def draw(index, scale, order):
        w, h = (math.ceil(n * scale - .001) for n in PAGE)
        rc = lib.fpv_render(doc, index, scale, 0, 0, w, h, 0, order, out, w * h * 4)
        if rc:
            raise RuntimeError(f"render failed ({rc})")
        if keep is not None:
            keep.append(bytes(memoryview(out)[:w * h * 4]))
        return (time.perf_counter() - start) * 1000, (time.process_time() - cpu) * 1000

    try:
        if preview:
            early, _ = draw(0, 768 / PAGE[1], 0)
            sharp, work = draw(0, WIDTH / PAGE[0], 1)
            return early, sharp, work
        first, work = draw(0, WIDTH / PAGE[0], 0)
        total, both = draw(1, WIDTH / PAGE[0], 1)
        return first, total - first, total, work, both - work, both
    finally:
        lib.fpv_close(doc)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("library", type=Path)
    parser.add_argument("--runs", type=int, default=9)
    parser.add_argument("--reference", type=Path, help="Compare preview, sharp and idle pixels")
    args = parser.parse_args()
    lib = engine(args.library)
    reference = engine(args.reference) if args.reference else lib
    print("kind first_ms idle_ms total_ms first_cpu idle_cpu total_cpu preview_ms sharp_ms sharp_cpu")
    for path in sorted(args.directory.glob("*.pdf")):
        data = path.read_bytes()
        plain, progressive = [], []
        read(lib, data, False, plain)
        read(lib, data, True, progressive)
        if progressive[-1] != plain[0]:
            raise RuntimeError(f"{path.name} sharp pixels changed after preview")
        if args.reference:
            for preview, actual in enumerate([plain, progressive]):
                expected = []
                read(reference, data, preview, expected)
                if actual != expected:
                    raise RuntimeError(f"{path.name} pixels differ from reference")
        trials = [[], []]
        for i in range(args.runs):
            for preview in (i % 2, 1 - i % 2):
                trials[preview].append(read(lib, data, preview))
        print(path.stem, *(f"{min(step):.3f}" for trial in trials for step in zip(*trial)), flush=True)


if __name__ == "__main__":
    main()
