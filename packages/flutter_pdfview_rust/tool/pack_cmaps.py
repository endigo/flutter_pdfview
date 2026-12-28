"""Repack hayro-cmap's cmaps.brotli for the engine. Requires Python Brotli."""

import argparse
import struct
import zlib
from pathlib import Path

import brotli

OUTPUT = Path(__file__).resolve().parents[1] / "rust/vendor/hayro-cmap/assets/cmaps.zlib"
WINDOW = 32768
MIN_MATCH = 16


def pack(bundle):
    # Related maps share long runs beyond DEFLATE's window. Replace them
    # with zeros and append (source, destination, length) copies in order.
    data = bytearray(bundle)
    seen = {}
    start = 0
    while start + MIN_MATCH <= len(bundle):
        key = bundle[start:start + MIN_MATCH]
        prev = seen.setdefault(key, start)
        if start - prev <= WINDOW:
            start += 1
            continue

        length = MIN_MATCH
        while (prev + length < start and start + length < len(bundle)
               and bundle[prev + length] == bundle[start + length]):
            length += 1
        data[start:start + length] = bytes(length)
        data.extend(struct.pack(">III", prev, start, length))
        start += length

    return struct.pack(">II", len(bundle), len(data)) + zlib.compress(data, 9)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path)
    args = parser.parse_args()
    bundle = brotli.decompress(args.original.read_bytes())
    packed = pack(bundle)
    size, inflated = struct.unpack_from(">II", packed)
    data = bytearray(zlib.decompress(packed[8:]))
    assert len(data) == inflated
    for src, dst, count in struct.iter_unpack(">III", data[size:]):
        data[dst:dst + count] = data[src:src + count]
    assert data[:size] == bundle
    OUTPUT.write_bytes(packed)
    print(f"{len(bundle)} bytes round-tripped in {len(packed)} bytes")


if __name__ == "__main__":
    main()
