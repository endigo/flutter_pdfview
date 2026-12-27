"""Unit tests for async iOS simulator boot helper (no Xcode required)."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "run_ios_simulator_boot.sh"


class SimulatorBootTest(unittest.TestCase):
    @staticmethod
    def write_tool(path, body):
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def make_fake_xcrun(self, root, *, boot_code=0, status_code=0, sleep_secs=0):
        devices = {
            "devices": {
                "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
                    {"name": "iPhone 16", "udid": "OLD-UDID"},
                ],
                "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
                    {"name": "iPad Pro", "udid": "IPAD-UDID"},
                    {"name": "iPhone 17 Pro", "udid": "NEW-UDID"},
                ],
            }
        }
        (root / "devices.json").write_text(json.dumps(devices))
        self.write_tool(
            root / "xcrun",
            'echo "$@" >> "$FAKES/xcrun.log"\n'
            'case "$2" in\n'
            '  list) cat "$FAKES/devices.json" ;;\n'
            f'  boot) sleep {sleep_secs}; exit {boot_code} ;;\n'
            f'  bootstatus) exit {status_code} ;;\n'
            '  *) exit 1 ;;\n'
            'esac\n',
        )

    def run_cmd(self, root, *args, extra_env=None):
        env = {
            **os.environ,
            "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
            "FAKES": str(root),
        }
        env.pop("SIMULATOR", None)
        env.pop("GITHUB_ENV", None)
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            [str(SCRIPT), *args],
            env=env,
            capture_output=True,
            text=True,
        )

    def test_start_and_wait_picks_newest_iphone_and_writes_github_env(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state = root / "state"
            gh_env = root / "github_env"
            self.make_fake_xcrun(root, sleep_secs=0.2)
            start = self.run_cmd(root, "start", str(state))
            self.assertEqual(start.returncode, 0, start.stderr)
            wait = self.run_cmd(root, "wait", str(state), extra_env={"GITHUB_ENV": str(gh_env)})
            self.assertEqual(wait.returncode, 0, wait.stderr)
            self.assertIn("SIMULATOR=NEW-UDID", wait.stdout)
            self.assertEqual(gh_env.read_text().strip(), "SIMULATOR=NEW-UDID")
            calls = (root / "xcrun.log").read_text().splitlines()
            self.assertIn("simctl boot NEW-UDID", calls)
            self.assertIn("simctl bootstatus NEW-UDID -b", calls)

    def test_already_booted_exit_149_still_waits_for_bootstatus(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state = root / "state"
            self.make_fake_xcrun(root, boot_code=149)
            self.assertEqual(self.run_cmd(root, "start", str(state)).returncode, 0)
            wait = self.run_cmd(root, "wait", str(state))
            self.assertEqual(wait.returncode, 0, wait.stderr)
            self.assertIn("SIMULATOR=NEW-UDID", wait.stdout)

    def test_propagates_bootstatus_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state = root / "state"
            self.make_fake_xcrun(root, status_code=7)
            self.assertEqual(self.run_cmd(root, "start", str(state)).returncode, 0)
            wait = self.run_cmd(root, "wait", str(state))
            self.assertEqual(wait.returncode, 7)

    def test_times_out_when_worker_hangs(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state = root / "state"
            self.make_fake_xcrun(root, sleep_secs=30)
            self.assertEqual(self.run_cmd(root, "start", str(state)).returncode, 0)
            wait = self.run_cmd(
                root, "wait", str(state), extra_env={"SIMULATOR_BOOT_TIMEOUT": "1"}
            )
            self.assertEqual(wait.returncode, 124)


if __name__ == "__main__":
    unittest.main()
