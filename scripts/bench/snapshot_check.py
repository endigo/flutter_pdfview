"""Run from the repository root after make_large.py and cargo build --release.

Check the lifetime of a real mapped scan in a child that skips cleanup.
"""

import ctypes as ffi
import hashlib
import os
import shutil
import tempfile
from multiprocessing import get_context
from pathlib import Path

from large_bench import LIB
from scan_bench import engine


def render(lib, doc, page):
    out = ffi.create_string_buffer(595 * 842 * 4)
    assert lib.fpv_render(doc, page, 1, 0, 0, 595, 842, 0, 0, out, len(out)) == 0
    return hashlib.sha256(out).digest()


def engine_v4():
    lib = engine(LIB)
    assert lib.fpv_abi_version() == 4
    lib.fpv_open_path.argtypes = lib.fpv_open.argtypes + [ffi.c_char_p, ffi.c_size_t, ffi.c_uint32]
    return lib


def check_appearance():
    lib = engine_v4()
    source = Path("build/large/annotated800.pdf")
    name = bytes(source)
    before = source.stat()
    doc = lib.fpv_open_path(name, len(name), None, 0, None, 0, 0)
    assert doc > 0
    try:
        pixel = ffi.create_string_buffer(4)
        assert lib.fpv_render(doc, 0, 1, 100, 742, 1, 1, 0, 0, pixel, 4) == 0
        assert pixel.raw == bytes([0, 255, 0, 255])
    finally:
        lib.fpv_close(doc)
    assert before.st_size == source.stat().st_size
    assert before.st_mtime_ns == source.stat().st_mtime_ns
    print("800 MB generated square visible, original size and mtime unchanged")


def check(path, cache, temporary):
    lib = engine_v4()
    name, folder = bytes(path), bytes(cache)

    def open_file(flags):
        handle = lib.fpv_open_path(name, len(name), None, 0, folder, len(folder), flags)
        assert handle > 0, handle
        return handle

    first = open_file(0)
    last = lib.fpv_page_count(first) - 1
    expected = render(lib, first, last)
    lib.fpv_close(first)
    doc = open_file(temporary)
    assert path.exists() != temporary
    path.write_bytes(b"changed")
    assert render(lib, doc, last) == expected
    os._exit(0)


if __name__ == "__main__":
    check_appearance()
    for temporary in (False, True):
        with tempfile.TemporaryDirectory(dir="build") as root:
            source = Path(root) / "source.pdf"
            cache = Path(root) / "cache"
            cache.mkdir()
            shutil.copyfile("build/large/scan50.pdf", source)
            child = get_context("spawn").Process(target=check, args=(source, cache, temporary))
            child.start()
            child.join()
            assert child.exitcode == 0
            assert not list(cache.iterdir())
            assert source.read_bytes() == b"changed"
            print("temporary" if temporary else "ordinary", "last page unchanged, cache empty")
