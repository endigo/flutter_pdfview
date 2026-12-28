"""Opt-in PGO experiment. Production builds need neither Python nor a profile.

From this package on an arm64 Mac, install the matching llvm-tools-preview
component, then run with the comparison and scan fixtures already generated.

    python3 tool/profile_engine.py train ../../build/compare/pdfs ../../build/scans
    python3 tool/profile_engine.py build aarch64-apple-darwin

Only train on trusted local PDFs. Reserve the page benchmark for evaluation.
"""

import argparse
import ctypes as ffi
import hashlib
import os
import subprocess
import sys
import tempfile
from pathlib import Path

RUST = Path(__file__).resolve().parents[1] / "rust"
HOST = "aarch64-apple-darwin"
PROFILE = RUST / "target" / "pgo"
FLAGS = ["-Cllvm-args=--pgso", "-Cllvm-args=--pgso-cold-code-only-for-instr-pgo"]


def compiler(*args):
    return subprocess.check_output(["rustc", *args], cwd=RUST).decode().strip()


def fingerprint(target):
    digest = hashlib.sha256()
    digest.update(compiler("-Vv").encode())
    digest.update(target.encode())
    files = [RUST / "Cargo.toml", RUST / "Cargo.lock", Path(__file__).resolve()]
    for directory in ("src", "vendor", ".cargo"):
        files.extend(sorted(p for p in (RUST / directory).rglob("*") if p.is_file()))
    for path in files:
        digest.update(str(path.relative_to(RUST.parent)).encode())
        digest.update(hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def stored_profile(target):
    directory = PROFILE / target / fingerprint(target)
    try:
        expected = (directory / "sha256").read_text().strip()
        if len(expected) != 64 or not all(c in "0123456789abcdef" for c in expected):
            return None
        path = directory / f"{expected}.profdata"
        if expected == hashlib.sha256(path.read_bytes()).hexdigest():
            return path
    except (OSError, UnicodeError):
        pass
    return None


def build(target, extra=(), *, training=False):
    env = os.environ.copy()
    args = ["cargo", "rustc", "--locked", "--lib", "--target", target]
    if training:
        args += ["--target-dir", PROFILE / "instrumented"]
    if target == "wasm32-unknown-unknown":
        args += ["--release", "--", "-C", "link-arg=--compress-relocations"]
    else:
        args += [
            "--crate-type",
            "cdylib",
            "--profile",
            "native",
            "--",
        ]
    args += ["-C", "llvm-args=--inline-threshold=50"]
    if target == HOST:
        env["MACOSX_DEPLOYMENT_TARGET"] = "10.15"
        extra = ["-C", "link-arg=-Wl,-headerpad_max_install_names", "-Cforce-unwind-tables=no", *extra]
    elif target == "aarch64-linux-android":
        args += [
            "-Cllvm-args=--enable-machine-outliner=always",
            "-Cllvm-args=--outliner-benefit-threshold=192",
        ]
        host = "darwin-x86_64" if sys.platform == "darwin" else "linux-x86_64"
        clang = (
            Path(env["ANDROID_NDK_HOME"])
            / "toolchains/llvm/prebuilt"
            / host
            / "bin/clang"
        )
        env["CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER"] = str(clang)
        extra = [
            "-C",
            "link-arg=--target=aarch64-linux-android24",
            "-C",
            "link-arg=-Wl,-z,max-page-size=16384,--pack-dyn-relocs=android,--icf=all",
            "-Cforce-unwind-tables=no",
            *extra,
        ]
    env["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join(extra)
    subprocess.run(args, cwd=RUST, env=env, check=True)


def exercise(library, directories):
    lib = ffi.CDLL(str(library))
    if lib.fpv_abi_version() != 5:
        raise RuntimeError("Expected engine ABI 5")
    lib.fpv_open.argtypes = [ffi.c_char_p, ffi.c_size_t, ffi.c_char_p, ffi.c_size_t]
    lib.fpv_render.argtypes = [
        ffi.c_int,
        ffi.c_int,
        ffi.c_float,
        *([ffi.c_int] * 6),
        ffi.c_void_p,
        ffi.c_size_t,
    ]
    lib.fpv_page_sizes.argtypes = [ffi.c_int, ffi.c_void_p, ffi.c_size_t]
    lib.fpv_free.argtypes = [ffi.c_void_p, ffi.c_size_t]
    lib.fpv_free.restype = lib.fpv_close.restype = None
    pixels = ffi.create_string_buffer(1080 * 1530 * 4)

    def output(fn, *args):
        ptr, size = ffi.c_void_p(), ffi.c_size_t()
        if fn(*args, ffi.byref(ptr), ffi.byref(size)):
            raise RuntimeError(f"{fn.__name__} failed for {path}")
        lib.fpv_free(ptr, size)

    for directory in directories:
        paths = sorted(directory.glob("*.pdf"))
        if not paths:
            raise ValueError(f"No PDFs in {directory}")
        for path in paths:
            data = path.read_bytes()
            doc = lib.fpv_open(data, len(data), None, 0)
            if doc <= 0:
                raise RuntimeError(f"Cannot open {path} ({doc})")
            try:
                output(lib.fpv_outline, doc)
                count = lib.fpv_page_count(doc)
                sizes = (ffi.c_float * (2 * count))()
                if lib.fpv_page_sizes(doc, sizes, len(sizes)) != len(sizes):
                    raise RuntimeError(f"Cannot read page sizes of {path}")
                tiles = [
                    (1.0, 0, 0, 595, 842),
                    (1.82, 0, 0, 1080, 1530),
                    (4.5, 600, 650, 1080, 1000),
                    (4.5, 1220, 650, 1080, 1000),
                ]
                for page in range(count):
                    for order, (scale, x, y, w, h) in enumerate(tiles):
                        if lib.fpv_render(
                            doc, page, scale, x, y, w, h, 0, order, pixels, w * h * 4
                        ):
                            raise RuntimeError(f"Cannot draw {path}, page {page}")
                    output(lib.fpv_page_links, doc, page)
                    output(lib.fpv_page_text, doc, page)
            finally:
                lib.fpv_close(doc)


def train(directories):
    if f"host: {HOST}" not in compiler("-Vv"):
        raise RuntimeError(f"Training needs {HOST}")
    profdata = (
        Path(compiler("--print", "sysroot"))
        / "lib/rustlib"
        / HOST
        / "bin/llvm-profdata"
    )
    if not profdata.is_file():
        raise RuntimeError("Install llvm-tools-preview for this Rust toolchain")
    directory = PROFILE / HOST / fingerprint(HOST)
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory) as temp:
        raw = Path(temp) / "raw"
        raw.mkdir()
        build(HOST, [f"-Cprofile-generate={raw}"], training=True)
        # The profiler writes its counters when this child exits.
        env = dict(os.environ, LLVM_PROFILE_FILE=str(raw / "%m-%p.profraw"))
        subprocess.run(
            [sys.executable, __file__, "exercise", *directories], env=env, check=True
        )
        path = Path(temp) / "engine.profdata"
        subprocess.run([profdata, "merge", "-o", path, raw], check=True)
        checksum = hashlib.sha256(path.read_bytes()).hexdigest()
        # A new training result must also invalidate Cargo’s cached rustc invocation.
        path.replace(directory / f"{checksum}.profdata")
        (directory / "sha256").write_text(checksum + "\n")
    print(directory)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("train", "exercise"):
        commands.add_parser(name).add_argument("directories", type=Path, nargs="+")
    commands.add_parser("build").add_argument(
        "target", choices=[HOST, "aarch64-linux-android", "wasm32-unknown-unknown"]
    )
    args = parser.parse_args()
    if args.command == "train":
        train(args.directories)
    elif args.command == "exercise":
        lib = PROFILE / "instrumented" / HOST / "native/libflutter_pdfview_engine.dylib"
        exercise(lib, args.directories)
    else:
        profile = stored_profile(args.target)
        if profile:
            try:
                build(args.target, [f"-Cprofile-use={profile}", *FLAGS])
                return
            except (subprocess.CalledProcessError, FileNotFoundError):
                print("Profile build failed. Retrying without PGO.", file=sys.stderr)
        else:
            print("No matching profile. Building without PGO.", file=sys.stderr)
        build(args.target)


if __name__ == "__main__":
    main()
