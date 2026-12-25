"""Run after make_pdfs.py and cargo build --release. Isolate each seed in a child."""

import ctypes as ffi
import json
import random
import re
import subprocess
import sys
from pathlib import Path

from compare import DEFAULT_PDFS, RustEngine, default_lib_path


def mutations(data):
    yield "original", data
    for cut in (1, len(data) // 3, len(data) - 12):
        yield f"truncate-{cut}", data[:cut]
    for i, replacement in enumerate((b"NaN", b"1e300", b"-90000000")):
        yield f"rect-{i}", re.sub(rb"(/Rect\s*\[)\s*[-.0-9]+", rb"\g<1>" + replacement, data)
    yield "size", re.sub(rb"/Size\s+\d+", b"/Size 4294967295", data)
    yield "cycle", re.sub(rb"/Parent\s+\d+ 0 R", b"/Parent 1 0 R", data)
    rng = random.Random(42)
    for i in range(8):
        altered = bytearray(data)
        pos = rng.randrange(len(data))
        altered[pos] ^= 1 << rng.randrange(8)
        yield f"bit-{i}", bytes(altered)


def read_text(lib, doc, page):
    out, length = ffi.POINTER(ffi.c_uint8)(), ffi.c_size_t()
    result = lib.fpv_page_text(doc, page, ffi.byref(out), ffi.byref(length))
    if result == -100:
        raise RuntimeError("text: panicked")
    if result < 0:
        return
    page_text = json.loads(ffi.string_at(out, length.value))
    lib.fpv_free(out, length)
    units = len(page_text["text"].encode("utf-16-le", "surrogatepass")) // 2
    if len(page_text["boxes"]) != 4 * units:
        raise RuntimeError(f"text: {units} units, {len(page_text['boxes'])} edges")


def check(path):
    lib = RustEngine(default_lib_path()).lib
    pixels = (ffi.c_uint8 * (96 * 96 * 4))()
    for case, data in mutations(path.read_bytes()):
        print(path.stem, case, flush=True)
        doc = lib.fpv_open(data, len(data), None, 0)
        if doc <= 0:
            if doc == -100 or case == "original":
                raise RuntimeError(f"open: {doc}")
            continue
        try:
            for page in range(min(lib.fpv_page_count(doc), 8)):
                result = lib.fpv_render(doc, page, 0.25, 0, 0, 96, 96, 0, 0, pixels, len(pixels))
                if result == -100 or (case == "original" and result):
                    raise RuntimeError(f"render: {result}")
                read_text(lib, doc, page)
        finally:
            lib.fpv_close(doc)


def main():
    count = 0
    for path in sorted(DEFAULT_PDFS.glob("*.pdf")):
        try:
            run = subprocess.run([sys.executable, __file__, str(path)], capture_output=True,
                                 timeout=15, text=True)
        except subprocess.TimeoutExpired as error:
            raise RuntimeError(f"{path.name} timeout after {error.stdout!r}") from error
        if run.returncode or "panicked" in run.stderr:
            raise RuntimeError(f"{path.name} exit {run.returncode}\n{run.stdout}\n{run.stderr}")
        count += len(run.stdout.splitlines())
    if not count:
        sys.exit("Generate the corpus with make_pdfs.py first.")
    print(f"Opened and exercised {count} cases without a panic, crash or timeout")


if __name__ == "__main__":
    if len(sys.argv) > 1:
        check(Path(sys.argv[1]))
    else:
        main()
