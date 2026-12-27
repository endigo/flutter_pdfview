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
        self.write_tool(
            sdk / "cmdline-tools" / "latest" / "bin" / "avdmanager",
            'set -e\n'
            'echo "avdmanager $*" >> "$FAKES/events"\n'
            'dir="${ANDROID_AVD_HOME:-$XDG_CONFIG_HOME/.android/avd}"\n'
            'mkdir -p "$dir/test.avd"\n'
            'echo "path=$dir/test.avd" > "$dir/test.ini"\n'
            'printf "hw.ramSize=2048\\nhw.cpu.ncore=4\\n" > "$dir/test.avd/config.ini"\n',
        )
        emu_body = (
            'dir="${ANDROID_AVD_HOME:-$HOME/.android/avd}"\n'
            'if [ ! -f "$dir/test.ini" ]; then echo "Unknown AVD name [test]"; exit 1; fi\n'
        )
        emu_body += (
            'echo "emulator_start $*" >> "$FAKES/events"\n'
            if not emu_crash
            else 'echo "emulator_crash" >> "$FAKES/events"; echo "launch failed"; exit 1\n'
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

    def run_script(self, root, sdk, *args, avd_home=None):
        env = {
            **os.environ,
            "PATH": f"{root / 'bin'}{os.pathsep}/usr/bin{os.pathsep}/bin",
            "ANDROID_HOME": str(sdk),
            "HOME": str(root / "home"),
            "XDG_CONFIG_HOME": str(root / "xdg"),
            "FAKES": str(root),
            "EMULATOR_API": "35",
            "EMULATOR_BOOT_TIMEOUT": "5",
        }
        env.pop("ANDROID_AVD_HOME", None)
        if avd_home:
            env["ANDROID_AVD_HOME"] = str(avd_home)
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
            self.assertEqual(config.count("hw.cpu.ncore="), 1)
            self.assertIn("hw.ramSize=2048", config)

            adb_log = (root / "adb.log").read_text()
            self.assertIn("window_animation_scale 0.0", adb_log)
            self.assertIn("emu kill", adb_log)
            self.assertIn("logcat -c", adb_log)

    def test_uses_custom_avd_home_for_creation_configuration_and_launch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk = self.setup_fakes(root)
            avd_home = root / "custom avd"
            result = self.run_script(root, sdk, avd_home=avd_home)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("hw.cpu.ncore=2", (avd_home / "test.avd/config.ini").read_text())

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
            self.assertIn("launch failed", result.stderr)
            self.assertNotIn("flutter", (root / "events").read_text())


if __name__ == "__main__":
    unittest.main()
