#!/usr/bin/env python3
"""Compare the released engine with this checkout on an arm64 Android phone.

ANDROID_NDK_HOME=/path/to/ndk python3 scripts/bench/phone.py dev held fresh --runs 5

Requires adb, Python 3.9+, a local v2.10.0 tag, and Rust with aarch64-linux-android.
Use --baseline and --candidate to supply already-built .so files instead.
"""

import argparse
import json
import os
import random
import re
import signal
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ENGINE = Path("packages/flutter_pdfview_rust/rust")
TARGET = "aarch64-linux-android"
BASELINE = "v2.10.0"
COLUMNS = ("load_ms", "snapshot_ms", "parse_ms", "sizes_ms", "alloc_ms", "draw_ms",
           "first_ms", "copy_ms", "zoom_ms", "tiles_ms", "next_ms", "first_kib", "peak_kib")


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def build(tree, target_dir, clang):
    env = dict(os.environ, CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=str(clang),
               RUSTFLAGS="-C link-arg=--target=aarch64-linux-android24 "
                         "-C link-arg=-Wl,-z,max-page-size=16384,--pack-dyn-relocs=android")
    codegen = ["-C", "llvm-args=--inline-threshold=50"]
    if tree == ROOT / ENGINE:
        env["RUSTFLAGS"] += ",--icf=all -Cforce-unwind-tables=no"
        codegen += [
            "-Cllvm-args=--enable-machine-outliner=always",
            "-Cllvm-args=--outliner-benefit-threshold=192",
        ]
    run("cargo", "rustc", "--locked", "--lib", "--crate-type=cdylib", "--profile=native",
        "--target", TARGET, "--target-dir", target_dir, "--", *codegen, cwd=tree, env=env)
    return target_dir / TARGET / "native/libflutter_pdfview_engine.so"


def binaries(args, directory):
    clang = next(args.ndk.glob("toolchains/llvm/prebuilt/*/bin/clang"), None)
    if not clang:
        raise SystemExit("Point ANDROID_NDK_HOME or --ndk at an Android NDK.")
    exe = directory / "phone"
    run(clang, "--target=aarch64-linux-android24", "-O2", "-std=c11", "-Wall", "-Wextra",
        "-Werror", "-I", ROOT / ENGINE / "include", HERE / "phone.c", "-o", exe,
        "-ldl", "-lm", "-lz", "-Wl,-z,max-page-size=16384")
    old = args.baseline
    if old is None:
        archive = directory / "baseline.tar"
        run("git", "archive", "--format=tar", "-o", archive, BASELINE, ENGINE, cwd=ROOT)
        run("tar", "-xf", archive, "-C", directory)
        old = build(directory / ENGINE, directory / "old-target", clang)
    new = args.candidate or build(ROOT / ENGINE, directory / "new-target", clang)
    return {"phone": exe, "old.so": old, "new.so": new}


def commands(count, runs, edge1024):
    mode = " --edge1024" if edge1024 else ""
    yield "set -eu"
    yield ": > results.tsv"
    order = list(range(count))
    rng = random.Random(211)
    for trial in range(runs):
        rng.shuffle(order)
        for i in order:
            for engine in (("old", "new") if (i + trial) % 2 == 0 else ("new", "old")):
                yield f"printf '{trial}\\t{i}\\t{engine}\\t' >> results.tsv"
                yield (f"./phone ./{engine}.so {i}.pdf{mode} >> results.tsv || "
                       f"{{ echo 'failed on {i}.pdf ({engine})' >&2; exit 1; }}")


def measure(adb, directory, files, artifacts, runs, edge1024=False):
    remote = run(*adb, "shell", "mktemp -d /data/local/tmp/pdfview.XXXXXXXX",
                 capture_output=True, text=True).stdout.strip()
    if not re.fullmatch(r"/data/local/tmp/pdfview\.[a-zA-Z0-9]{8}", remote):
        raise RuntimeError(f"Unexpected temporary path {remote!r}")
    try:
        script = directory / "run.sh"
        script.write_text("\n".join(commands(len(files), runs, edge1024)) + "\n")
        for name, path in {**artifacts, "run.sh": script}.items():
            run(*adb, "push", path, f"{remote}/{name}", stdout=subprocess.DEVNULL)
        for i, pdf in enumerate(files):
            run(*adb, "push", pdf, f"{remote}/{i}.pdf", stdout=subprocess.DEVNULL)
        try:
            run(*adb, "shell", f"cd {remote} && chmod 700 phone && sh run.sh")
        except subprocess.CalledProcessError:
            for i, pdf in enumerate(files):
                print(f"{i}.pdf = {pdf}", file=sys.stderr)
            raise
        result = directory / "results.tsv"
        run(*adb, "pull", f"{remote}/results.tsv", result, stdout=subprocess.DEVNULL)
        return result.read_text()
    finally:
        run(*adb, "shell", f"rm -rf {remote}")


def parse(output, files, runs):
    records = {}
    for line in output.splitlines():
        trial, index, engine, payload = line.split("\t")
        trial, index = int(trial), int(index)
        key = trial, index, engine
        if not (0 <= trial < runs and 0 <= index < len(files)
                and engine in ("old", "new") and key not in records):
            raise ValueError(f"Unexpected result {key}")
        records[key] = dict(json.loads(payload), run=trial, file=str(files[index]), engine=engine)
    if len(records) != len(files) * runs * 2:
        raise ValueError("Incomplete results")
    return records


def summarize(records, files, runs):
    print(f"{len(files)} documents, {runs} paired rounds. Median of file medians "
          "and geometric mean of file ratios.")
    print(f"{'metric':>15} {'2.10.0':>11} {'candidate':>11} {'change':>9}")
    for field in COLUMNS:
        pairs = []
        for i in range(len(files)):
            pair = [statistics.median(records[r, i, engine][field] for r in range(runs))
                    for engine in ("old", "new")]
            if min(pair) > 0:
                pairs.append(pair)
        if pairs:
            old, new = map(statistics.median, zip(*pairs))
            ratio = statistics.geometric_mean(b / a for a, b in pairs)
            print(f"{field:>15} {old:11.4f} {new:11.4f} {ratio - 1:+9.2%}")
    different = 0
    for i, path in enumerate(files):
        changed = [key for key in ("pages", "width", "height", "first_crc", "zoom_crc",
                                   "tiles_crc", "next_crc")
                   if len({records[r, i, lib][key] for r in range(runs)
                           for lib in ("old", "new")}) != 1]
        if changed:
            different += 1
            print(f"{path} differs in {', '.join(changed)}")
    print(f"{different} documents with differing dimensions or pixels.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("pdfs", type=Path, nargs="+", help="PDF files or directories of PDFs")
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--edge1024", action="store_true",
                        help="fit the long edge to 1024 instead of fitting in 1080 x 1920")
    parser.add_argument("--serial", help="adb device serial")
    parser.add_argument("--ndk", type=Path, default=os.environ.get("ANDROID_NDK_HOME"))
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--output", type=Path, default=Path("phone-results.jsonl"))
    args = parser.parse_args()
    if not args.ndk or args.runs < 1:
        parser.error("Set ANDROID_NDK_HOME or --ndk and use a positive run count.")
    if args.output.exists():
        parser.error(f"{args.output} exists. Choose a new --output path.")
    inputs = set()
    for path in args.pdfs:
        paths = path.rglob("*") if path.is_dir() else [path]
        matches = {pdf.resolve() for pdf in paths if pdf.is_file() and pdf.suffix.lower() == ".pdf"}
        if not matches:
            parser.error(f"No PDF files found at {path}.")
        inputs.update(matches)
    files = sorted(inputs)
    for lib in (args.baseline, args.candidate):
        if lib is not None and not lib.is_file():
            parser.error(f"Missing engine library {lib}.")
    adb = ["adb"] + (["-s", args.serial] if args.serial else [])
    abis = run(*adb, "shell", "getprop ro.product.cpu.abilist", capture_output=True,
               text=True).stdout.strip().split(",")
    if "arm64-v8a" not in abis:
        parser.error("The selected Android device needs arm64-v8a support.")
    with tempfile.TemporaryDirectory(prefix="pdfview-") as tmp:
        directory = Path(tmp)
        artifacts = binaries(args, directory)
        output = measure(adb, directory, files, artifacts, args.runs, args.edge1024)
    records = parse(output, files, args.runs)
    with args.output.open("x") as result:
        for record in records.values():
            print(json.dumps(record), file=result)
    summarize(records, files, args.runs)
    print(f"Raw results saved to {args.output}")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))
    main()
