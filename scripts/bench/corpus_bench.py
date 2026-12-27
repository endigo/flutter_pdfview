#!/usr/bin/env python3
"""Compare real documents at their own aspect ratios, alternating native libraries.

python3 scripts/bench/corpus_bench.py build/external build/base.dylib build/current.dylib --runs 7
For the 90-file split, use fetch_corpus.py and run separately on dev and held.
The pdfjs.sha256 manifest covers files under test/pdfs at mozilla/pdf.js commit
b2da8b990042c965036c02cf3bca528b69fd158b. To reproduce that sample from a local checkout,
copy only the files listed there to an empty build/external and verify the checksums there.

Each file gets its own process. Open and render page one, turn and jump if possible,
return to page one, then zoom and pan. Single-page documents have no next or jump.
"""

import argparse
import ctypes as ffi
import json
import math
import resource
import statistics
import subprocess
import sys
import time
from pathlib import Path

from scan_bench import engine


def sizes(lib, doc):
    count = lib.fpv_page_count(doc)
    values = (ffi.c_float * (2 * count))()
    if lib.fpv_page_sizes(doc, values, len(values)) != len(values):
        raise RuntimeError("page sizes failed")
    return list(zip(values[::2], values[1::2]))


def session(lib, data, keep=None):
    out = ffi.create_string_buffer(1080 * 2200 * 4)
    start = time.perf_counter()
    doc = lib.fpv_open(data, len(data), None, 0)
    if doc <= 0:
        raise RuntimeError(f"open failed ({doc})")
    try:
        pages = sizes(lib, doc)
        elapsed = [(time.perf_counter() - start) * 1000]
        order = 0

        def render(index, zoom=1, pan=False):
            nonlocal order
            w, h = pages[index]
            scale = min(1080 / w, 2200 / h) * zoom
            width, height = math.ceil(w * scale), math.ceil(h * scale)
            x = max(0, (width - 1080) // 2)
            y = max(0, (height - 2200) // 2)
            if pan:
                x = min(x + 1080, width - 1)
            width = min(540 if pan else 1080, width - x)
            height = min(height, 2200)
            length = width * height * 4
            order += 1
            begin = time.perf_counter()
            rc = lib.fpv_render(doc, index, scale, x, y, width, height, 0, order, out, length)
            ms = (time.perf_counter() - begin) * 1000
            if rc:
                raise RuntimeError(f"page {index} failed ({rc})")
            if keep is not None:
                keep.append(bytes(memoryview(out)[:length]))
            return ms

        elapsed.append(render(0))
        elapsed.append(render(1) if len(pages) > 1 else 0)
        elapsed.append((render(len(pages) - 1) if len(pages) > 2 else 0)
                       + (render(0) if len(pages) > 1 else 0))
        elapsed.extend((render(0, 2.5), render(0, 2.5, True)))
        return elapsed
    finally:
        lib.fpv_close(doc)


def run_file(args):
    data = args.directory.read_bytes()
    libs = [engine(path) for path in args.libraries]
    for lib in libs:
        lib.fpv_page_sizes.argtypes = [ffi.c_int, ffi.POINTER(ffi.c_float), ffi.c_size_t]
    if args.peak:
        before = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        session(libs[0], data)
        peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        print((peak - before) / (1 << 20 if sys.platform == "darwin" else 1 << 10))
        return
    reference = []
    session(libs[0], data, reference)
    for lib in libs[1:]:
        pixels = []
        session(lib, data, pixels)
        if pixels != reference:
            raise RuntimeError(f"{args.directory.name} pixels differ")
    samples = [[] for _ in libs]
    for i in range(args.runs):
        for k in range(len(libs)):
            at = (i + k) % len(libs)
            samples[at].append(session(libs[at], data))
    print(json.dumps([list(map(min, zip(*runs))) for runs in samples]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("libraries", type=Path, nargs="+")
    parser.add_argument("--runs", type=int, default=7)
    parser.add_argument("--peak-runs", type=int, default=1)
    parser.add_argument("--peak", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.directory.is_file():
        run_file(args)
        return
    print("file library open first next jump zoom pan total peak_MiB")
    totals = [[] for _ in args.libraries]
    failed = []
    for path in sorted(args.directory.glob("*.pdf")):
        command = [sys.executable, __file__, path]
        try:
            samples = json.loads(subprocess.check_output(
                [*command, *args.libraries, "--runs", str(args.runs)], timeout=180))
            peaks = [[] for _ in args.libraries]
            for run in range(args.peak_runs):
                for offset in range(len(args.libraries)):
                    i = (run + offset) % len(args.libraries)
                    value = subprocess.check_output([*command, args.libraries[i], "--peak"], timeout=60)
                    peaks[i].append(float(value))
        except subprocess.SubprocessError as error:
            print(path.name, error, file=sys.stderr, flush=True)
            failed.append(path.name)
            continue
        for i, (lib, steps) in enumerate(zip(args.libraries, samples)):
            peak = statistics.median(peaks[i])
            totals[i].append(sum(steps))
            print(path.stem, lib.stem, *(f"{n:.3f}" for n in steps), f"{sum(steps):.3f}",
                  f"{peak:.1f}", flush=True)
    if not totals[0]:
        raise SystemExit("No successful comparisons")
    for library, times in zip(args.libraries, totals):
        changes = [1 - new / old for old, new in zip(totals[0], times)]
        print(library.stem, f"{sum(times):.3f} ms across {len(times)} documents,",
              f"sum reduction {1 - sum(times) / sum(totals[0]):.2%},",
              f"median reduction {statistics.median(changes):.2%}")
    if failed:
        raise SystemExit(f"Failed comparisons: {', '.join(failed)}")


if __name__ == "__main__":
    main()
