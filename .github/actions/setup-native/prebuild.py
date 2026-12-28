"""Warm Cargo's target directory while flutter-action installs the SDK."""

import os
from pathlib import Path
import subprocess
import sys
import time


def build(target):
    # Match engine_library.dart. The hook still runs and Cargo rechecks its inputs.
    package = "flutter_pdfview_rust"
    env = os.environ.copy()
    if target in ("aarch64-apple-ios", "aarch64-apple-ios-sim"):
        package = "flutter_pdfview_ios_rust"
        env["IPHONEOS_DEPLOYMENT_TARGET"] = "15.0"
    elif target == "aarch64-apple-darwin":
        env["MACOSX_DEPLOYMENT_TARGET"] = "13.0"
    if "-apple-" in target:
        # Apple's python3 launcher can inject the host macOS SDK into an iOS link.
        env.pop("SDKROOT", None)
        env["RUSTFLAGS"] = "-C link-arg=-Wl,-headerpad_max_install_names -Cforce-unwind-tables=no"
    elif target.endswith("-linux-gnu"):
        env["RUSTFLAGS"] = ("-Cforce-unwind-tables=no " + env.get("RUSTFLAGS", "")).rstrip()
    # Leave one core for the SDK archive on the three-core Mac runners.
    jobs = 2 if "-apple-" in target else 3
    cargo = Path.cwd() / ".dart_tool/hooks_runner/shared" / package / "build/cargo"
    return subprocess.call(
        [
            "cargo", "rustc", "--lib", "--crate-type=cdylib", "--profile=native",
            "--locked", f"--target={target}", f"--target-dir={cargo}", f"--jobs={jobs}",
            "--", "-C", "llvm-args=--inline-threshold=50",
        ],
        cwd="packages/flutter_pdfview_rust/rust",
        env=env,
    )


def main():
    state = Path(os.environ["RUNNER_TEMP"]) / "engine-build"
    log = state / "cargo.log"
    result = state / "exit-code"
    mode = sys.argv[1]
    if mode == "start":
        state.mkdir()
        with log.open("wb") as output:
            subprocess.Popen(
                [sys.executable, __file__, "build", sys.argv[2]],
                stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT,
                start_new_session=True,
            )
        return 0
    if mode == "build":
        code = 1
        try:
            code = build(sys.argv[2])
        finally:
            pending = state / "pending"
            pending.write_text(str(code))
            pending.rename(result)
        return code
    if mode != "wait":
        raise ValueError(mode)
    deadline = time.monotonic() + 900
    while not result.exists() and time.monotonic() < deadline:
        time.sleep(1)
    print(log.read_text(encoding="utf-8", errors="replace"))
    if not result.exists():
        sys.exit("Timed out waiting for the native build")
    return int(result.read_text())


if __name__ == "__main__":
    sys.exit(main())
