#!/usr/bin/env python3
"""Run beside the four signed APKs with the phone unlocked in portrait."""
import argparse
import hashlib
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
STEPS = ["text", "guide", "next", "zoom", "read", "hidden", "restored", "closed", "reopened"]


def measure(adb, package, runner, expected):
    command = [*adb, "shell", "am", "instrument", "-w", "-r", "-e", "memory", "1",
               f"{package}.test/.{runner}"]
    seen = []
    passed = False
    with subprocess.Popen(command, stdout=subprocess.PIPE, text=True) as process:
        for line in process.stdout:
            print(line.rstrip(), flush=True)
            passed |= "FPVRN PASS" in line
            if not line.startswith("INSTRUMENTATION_STATUS: step="):
                continue
            step = line.strip().split("=", 1)[1]
            seen.append(step)
            for service in ("meminfo", "gfxinfo"):
                print(f"--- {package} {step} dumpsys {service} ---", flush=True)
                output = subprocess.check_output([*adb, "shell", "dumpsys", service, package],
                                                 text=True, timeout=15)
                print(output, flush=True)
                if not output.strip() or "No process found" in output:
                    raise SystemExit(f"Missing {service} for {package}")
            subprocess.run([*adb, "shell", "am", "broadcast", "-a", f"dev.fpvtest.SAMPLED.{step}",
                            "-p", package], check=True, stdout=subprocess.DEVNULL, timeout=15)
        if process.wait() or not passed or seen != expected:
            raise SystemExit(f"Incomplete run for {package}, captured {seen}")


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("serial", help="adb serial of the Redmi")
    adb = ["adb", "-s", args.parse_args().serial]
    for line in (HERE / "SHA256SUMS").read_text().splitlines():
        digest, name = line.split()
        if hashlib.sha256((HERE / name).read_bytes()).hexdigest() != digest:
            raise SystemExit(f"Checksum mismatch for {name}")
    for apk in ("empty.apk", "empty-test.apk", "app-release.apk", "app-release-androidTest.apk"):
        subprocess.run([*adb, "install", "-r", "-t", str(HERE / apk)], check=True)
    measure(adb, "dev.fpvtest.rnempty", "EmptyInstrumentation", ["empty"])
    subprocess.run([*adb, "shell", "am", "force-stop", "dev.fpvtest.rnempty"], check=True)
    measure(adb, "dev.fpvtest.rnpdf", "ReaderInstrumentation", STEPS)


if __name__ == "__main__":
    main()
