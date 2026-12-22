"""macOS and Linux. Run from repo root after make_large.py and cargo build --release.
FPV_LIB names another engine library. DROP_CACHES=1 (Linux, root) times cold reads.
uv venv build/compare-venv
uv pip install --python build/compare-venv/bin/python pypdfium2 psutil pillow fonttools
build/compare-venv/bin/python scripts/bench/large_bench.py [c flutter pdfium]
One fresh process per row. Times are for the final document with its peers live.
"""

import ctypes as ffi
import os
import resource
import subprocess
import sys
import time
from pathlib import Path

import psutil

from scan_bench import engine

PACKAGE = Path("packages/flutter_pdfview_rust")
MACOS = sys.platform == "darwin"
LIB = Path(os.environ.get("FPV_LIB", PACKAGE / "rust/target/release/libflutter_pdfview_engine"
                          f"{'.dylib' if MACOS else '.so'}"))
MIB = 1 << 20
MAXRSS_UNIT = 1 if MACOS else 1024


class Native:
    def __init__(self, path):
        if lib.fpv_abi_version() >= 3:
            name = bytes(path)
            options = (None, 0, 0) if lib.fpv_abi_version() >= 4 else ()
            self.doc = lib.fpv_open_path(name, len(name), None, 0, *options)
        else:
            data = path.read_bytes()
            self.doc = lib.fpv_open(data, len(data), None, 0)
        if self.doc <= 0:
            raise ValueError(self.doc)
        self.last = lib.fpv_page_count(self.doc) - 1

    def draw(self, page):
        out = ffi.create_string_buffer(595 * 842 * 4)
        order = (0,) if lib.fpv_abi_version() >= 4 else ()
        result = lib.fpv_render(self.doc, page, 1., 0, 0, 595, 842, 0, *order, out, len(out))
        if result:
            raise RuntimeError(result)

    def close(self):
        lib.fpv_close(self.doc)


class Pdfium:
    def __init__(self, path):
        self.doc = pdfium.PdfDocument(path)
        self.last = len(self.doc) - 1

    def draw(self, index):
        page = self.doc[index]
        page.render(rev_byteorder=True, prefer_bgrx=True).close()
        page.close()

    def close(self):
        self.doc.close()


class MallocStats(ffi.Structure):
    _fields_ = [("blocks", ffi.c_uint), ("used", ffi.c_size_t),
                ("maximum", ffi.c_size_t), ("allocated", ffi.c_size_t)]


def live_heap():
    if not MACOS:
        return None
    stats = MallocStats()
    ffi.CDLL(None).malloc_zone_statistics(None, ffi.byref(stats))
    return round(stats.used / MIB, 2)


def measure(open_doc, path, count, cycles):
    process = psutil.Process()
    for cycle in range(cycles):
        docs = []
        try:
            for _ in range(count):
                start = time.perf_counter()
                doc = open_doc(path)
                docs.append(doc)
                doc.draw(0)
                first = time.perf_counter()
                doc.draw(doc.last)
                jump = time.perf_counter()
            timing = f"{(first-start)*1000:.2f} {(jump-first)*1000:.2f}"
        except ValueError as error:
            timing = f"error({error}) -"
        if cycles == 1:
            time.sleep(.25)
        peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * MAXRSS_UNIT
        settled = process.memory_info().rss
        sample = cycle == 0 or (cycle + 1) % 20 == 0 or cycle == cycles - 1
        live = live_heap() if sample and cycles > 1 else None
        for doc in docs:
            doc.close()
        if sample:
            time.sleep(.1)
            print(cycle + 1, timing, round(peak/MIB), round(settled/MIB),
                  round(process.memory_info().rss/MIB),
                  f"heap_MiB={live}->{live_heap()}" if live is not None else "", flush=True)
        if timing.startswith("error"):
            break


def matrix(backends):
    print("backend file docs cycle first_ms last_ms peak_MiB settled_MiB closed_MiB")
    for backend in backends:
        for path in sorted(Path("build/large").glob("*.pdf")):
            for count in (1, 2):
                if os.environ.get("DROP_CACHES"):
                    Path("/proc/sys/vm/drop_caches").write_text("3")
                if backend == "flutter":
                    run = subprocess.run([
                        "flutter", "test", "--no-pub", "-r", "expanded", "tool/large_bench.dart",
                    ], cwd=PACKAGE, capture_output=True, text=True,
                        env=dict(os.environ, PDF_PATH=str(path.resolve()), DOCS=str(count)))
                    if run.returncode:
                        sys.exit(run.stdout + run.stderr)
                    lines = [line[4:] for line in run.stdout.splitlines() if line.startswith("RSS ")]
                    if not lines:
                        sys.exit(run.stdout)
                else:
                    lines = subprocess.check_output([
                        sys.executable, __file__, "--row", backend, str(path), str(count),
                    ], text=True).splitlines()
                for line in lines:
                    print(backend, path.stem, count, line, flush=True)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--row"]:
        backend, name, number = sys.argv[2:]
        if backend == "c":
            lib = engine(LIB)
            if lib.fpv_abi_version() >= 3:
                options = [ffi.c_char_p, ffi.c_size_t, ffi.c_uint32] if lib.fpv_abi_version() >= 4 else []
                lib.fpv_open_path.argtypes = lib.fpv_open.argtypes + options
        else:
            import pypdfium2 as pdfium
        measure(Native if backend == "c" else Pdfium, Path(name), int(number),
                int(os.environ.get("CYCLES", 1)))
    else:
        matrix(sys.argv[1:] or ["c", "pdfium", "flutter"])
