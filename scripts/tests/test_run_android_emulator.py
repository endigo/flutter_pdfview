"""Unit tests for overlapped Android emulator runner (no SDK or KVM required)."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "run_android_emulator.sh"


class AndroidEmulatorRunnerTest(unittest.TestCase):
    @staticmethod
    def write_tool(path, body):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def setup_fakes(self, root, *, build_rc=0, test_rc=0, emu_crash=False):
        sdk = root / "sdk"
        avd_dir = root / "home" / ".android" / "avd" / "test.avd"
        avd_dir.mkdir(parents=True)
        (avd_dir / "config.ini").write_text("hw.ramSize=2048\n")

        self.write_tool(
            sdk / "cmdline-tools" / "latest" / "bin" / "avdmanager",
            'echo "avdmanager $*" >> "$FAKES/events"\n',
        )
        emu_body = (
            'echo "emulator_start $*" >> "$FAKES/events"\n'
            if not emu_crash
            else 'echo "emulator_crash" >> "$FAKES/events"; exit 1\n'
        )
        if not emu_crash:
            emu_body += (
                'touch "$FAKES/emu_running"\n'
                'while [ -f "$FAKES/emu_running" ]; do sleep 0.05; done\n'
                'echo "emulator_stopped" >> "$FAKES/events"\n'
            )
        self.write_tool(sdk / "emulator" / "emulator", emu_body)

        self.write_tool(
            sdk / "platform-tools" / "adb",
            'echo "adb $*" >> "$FAKES/adb.log"\n'
            'case "$*" in\n'
            '  *"emu kill"*) rm -f "$FAKES/emu_running" ;;\n'
            '  *"getprop sys.boot_completed"*) [ -f "$FAKES/emu_running" ] && echo "1" ;;\n'
            'esac\n',
        )
        self.write_tool(
            root / "bin" / "flutter",
            'if [ "$1" = "build" ]; then\n'
            '  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do\n'
            '    [ -f "$FAKES/emu_running" ] && break\n'
            '    sleep 0.05\n'
            '  done\n'
            '  [ -f "$FAKES/emu_running" ] && echo "emu_live_during_build" >> "$FAKES/events"\n'
            'fi\n'
            'echo "flutter $*" >> "$FAKES/events"\n'
            f'if [ "$1" = "build" ]; then exit {build_rc}; fi\n'
            f'exit {test_rc}\n',
        )
        return sdk

    def run_script(self, root, sdk, *args):
        env = {
            **os.environ,
            "PATH": f"{root / 'bin'}{os.pathsep}{sdk / 'platform-tools'}{os.pathsep}{os.environ['PATH']}",
            "ANDROID_HOME": str(sdk),
            "HOME": str(root / "home"),
            "FAKES": str(root),
            "EMULATOR_API": "35",
            "EMULATOR_BOOT_TIMEOUT": "5",
        }
        return subprocess.run(
            [str(SCRIPT), *args],
            env=env,
            capture_output=True,
            text=True,
        )

    def test_boots_emulator_before_apk_build_and_cleans_up(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk = self.setup_fakes(root)
            result = self.run_script(root, sdk, "--dart-define=PDFVIEW_ENGINE=rust")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

            events = (root / "events").read_text().splitlines()
            self.assertIn("emu_live_during_build", events)
            build_idx = next(i for i, e in enumerate(events) if e.startswith("flutter build apk"))
            test_idx = next(i for i, e in enumerate(events) if e.startswith("flutter test"))
            stop_idx = next(i for i, e in enumerate(events) if e == "emulator_stopped")
            self.assertLess(build_idx, test_idx)
            self.assertLess(test_idx, stop_idx)

            self.assertIn("-t integration_test/all_suites.dart", events[build_idx])
            self.assertIn("--dart-define=PDFVIEW_ENGINE=rust", events[build_idx])
            self.assertIn("--dart-define=PDFVIEW_ENGINE=rust", events[test_idx])

            config = (root / "home" / ".android" / "avd" / "test.avd" / "config.ini").read_text()
            self.assertIn("hw.cpu.ncore=2", config)

            adb_log = (root / "adb.log").read_text()
            self.assertIn("window_animation_scale 0.0", adb_log)
            self.assertIn("emu kill", adb_log)

    def test_cleans_up_emulator_when_apk_build_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk = self.setup_fakes(root, build_rc=2)
            result = self.run_script(root, sdk, "--dart-define=PDFVIEW_ENGINE=rust")
            self.assertEqual(result.returncode, 2)
            events = (root / "events").read_text().splitlines()
            self.assertIn("emulator_stopped", events)
            self.assertFalse(any(e.startswith("flutter test") for e in events))

    def test_fails_fast_when_emulator_exits_during_boot(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk = self.setup_fakes(root, emu_crash=True)
            result = self.run_script(root, sdk)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("exited before finishing boot", result.stderr)


if __name__ == "__main__":
    unittest.main()
