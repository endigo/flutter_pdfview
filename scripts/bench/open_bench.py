"""Time paired ABI 4 file opens after make_large.py, with no page draws."""

import ctypes as ffi
import statistics
import sys
import time
from pathlib import Path

from make_scans import Document
from scan_bench import engine


def main():
    root = Path("build")
    plain = Document()
    for _ in range(200):
        plain.page(b"", {})
    plain.write(root / "plain200.pdf")
    libraries = {}
    for name in sys.argv[1:]:
        lib = engine(Path(name))
        assert lib.fpv_abi_version() == 4
        lib.fpv_open_path.argtypes = lib.fpv_open.argtypes + [ffi.c_char_p, ffi.c_size_t, ffi.c_uint32]
        libraries[name] = lib
    for path in [root / "plain200.pdf", root / "large/text.pdf", root / "large/scan800.pdf"]:
        name = bytes(path)
        samples = {key: [] for key in libraries}
        for i in range(8 if path.stem == "scan800" else 32):
            for key in reversed(libraries) if i % 2 else libraries:
                lib = libraries[key]
                start = time.perf_counter_ns()
                doc = lib.fpv_open_path(name, len(name), None, 0, None, 0, 0)
                elapsed = (time.perf_counter_ns() - start) / 1e6
                assert doc > 0, doc
                lib.fpv_close(doc)
                if i >= 2:
                    samples[key].append(elapsed)
        for key, values in samples.items():
            print(path.name, key, "median ms", round(statistics.median(values), 3), flush=True)


if __name__ == "__main__":
    main()
