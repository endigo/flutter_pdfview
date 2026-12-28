"""The early Cargo build must match the target and profile of the Flutter hook."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / ".github/actions/setup-native/prebuild.py"


class NativeBuildTest(unittest.TestCase):
    def run_build(self, target, exit_code, **profile):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "packages/flutter_pdfview_rust/rust").mkdir(parents=True)
            cargo = root / "cargo"
            cargo.write_text(
                '#!/bin/sh\n'
                'echo "$@"\n'
                'echo "ios=$IPHONEOS_DEPLOYMENT_TARGET macos=$MACOSX_DEPLOYMENT_TARGET"\n'
                'echo "lto=$CARGO_PROFILE_NATIVE_LTO"\n'
                'echo "sdk=$SDKROOT"\n'
                'echo "rustflags=$RUSTFLAGS"\n'
                'exit "$FAKE_STATUS"\n'
            )
            cargo.chmod(0o755)
            env = {
                "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                "RUNNER_TEMP": directory,
                "FAKE_STATUS": str(exit_code),
                **profile,
            }
            cmd = [sys.executable, str(SCRIPT)]
            subprocess.run([*cmd, "start", target], cwd=root, env=env, check=True)
            result = subprocess.run(
                [*cmd, "wait"], cwd=root, env=env, capture_output=True, text=True, timeout=15,
            )
            self.assertEqual(result.returncode, exit_code, result.stderr)
            self.assertIn("--profile=native", result.stdout)
            self.assertIn(f"--target={target}", result.stdout)
            return result.stdout

    def test_simulator_uses_phone_hook_and_inherits_fast_profile(self):
        output = self.run_build(
            "aarch64-apple-ios-sim", 0, CARGO_PROFILE_NATIVE_LTO="off", SDKROOT="/host/MacOSX.sdk",
        )
        self.assertIn("shared/flutter_pdfview_ios_rust/build/cargo", output)
        self.assertIn("ios=15.0", output)
        self.assertIn("lto=off", output)
        self.assertIn("sdk=\n", output)
        self.assertIn("-Wl,-headerpad_max_install_names -Cforce-unwind-tables=no", output)

    def test_desktop_preserves_release_profile_and_build_failure(self):
        output = self.run_build("aarch64-apple-darwin", 7)
        self.assertIn("shared/flutter_pdfview_rust/build/cargo", output)
        self.assertIn("macos=13.0", output)
        self.assertIn("lto=\n", output)
        self.assertIn("-Wl,-headerpad_max_install_names -Cforce-unwind-tables=no", output)

    def test_linux_preserves_extra_flags_and_windows_requires_unwind_tables(self):
        output = self.run_build("x86_64-unknown-linux-gnu", 0, RUSTFLAGS="-Cdebuginfo=0")
        self.assertIn("rustflags=-Cforce-unwind-tables=no -Cdebuginfo=0", output)
        output = self.run_build("aarch64-pc-windows-msvc", 0)
        self.assertIn("rustflags=\n", output)
