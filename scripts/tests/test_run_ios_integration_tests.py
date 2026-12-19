"""When the iOS integration tests are retried (no Flutter or simulator required)."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "run_ios_integration_tests.sh"

STARTED = "00:00 +0: password (setUpAll)\n"
PASSED = STARTED + "00:26 +32 ~4: (tearDownAll)\n"
FAILED = STARTED + "00:02 +1 -1: password opens [E]\n"
# What the supervisor and flutter print when the time is up. The supervisor then
# exits with 124, as the fake flutter does here, so no test has to wait.
STOPPED = "--- command exceeded 900s; stopping process group 1 (SIGKILL after 30s)\n"
CUT_OFF = STOPPED + "00:12 +9: password reloads - did not complete [E]\n"


class RetryTest(unittest.TestCase):
    def run_attempts(self, *attempts):
        """Runs the script; each attempt is the (output, exit code) of flutter."""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for index, (output, code) in enumerate(attempts, start=1):
                (root / f"output{index}").write_text(output)
                (root / f"code{index}").write_text(str(code))
            self.write_tool(
                root / "flutter",
                'echo "$@" >> "$FAKES/runs"\n'
                'run=$(($(wc -l < "$FAKES/runs")))\n'
                'cat "$FAKES/output$run"\n'
                'exit "$(cat "$FAKES/code$run")"\n',
            )
            self.write_tool(root / "xcrun", 'echo "$2" >> "$FAKES/simctl"\n')
            result = subprocess.run(
                [str(SCRIPT), "--dart-define=A=b"],
                env={
                    **os.environ,
                    "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                    "FAKES": str(root),
                    "SIMULATOR": "udid",
                },
                capture_output=True,
                text=True,
            )
            runs = (root / "runs").read_text().splitlines()
            for run in runs:
                self.assertIn("-d udid", run)
                self.assertIn("--dart-define=A=b", run)
            simctl = root / "simctl"
            reboots = simctl.read_text().split() if simctl.exists() else []
            self.assertEqual(reboots, ["shutdown", "boot", "bootstatus"] * (len(runs) - 1))
            return len(runs), result.returncode

    @staticmethod
    def write_tool(path, body):
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def test_success_runs_once(self):
        self.assertEqual(self.run_attempts((PASSED, 0)), (1, 0))

    def test_hang_while_closing_is_retried(self):
        closing = PASSED + STOPPED + "00:44 +32 ~4 -1: loading all_suites.dart [E]\n"
        self.assertEqual(self.run_attempts((closing, 124), (PASSED, 0)), (2, 0))

    def test_running_out_of_time_is_retried(self):
        self.assertEqual(self.run_attempts((STARTED + CUT_OFF, 124), (PASSED, 0)), (2, 0))

    def test_app_that_never_starts_is_retried_twice(self):
        self.assertEqual(self.run_attempts((STOPPED, 124), (STOPPED, 124), (PASSED, 0)), (3, 0))
        self.assertEqual(self.run_attempts(*[(STOPPED, 124)] * 3), (3, 124))

    def test_failed_connection_is_retried(self):
        failed = "Connecting to the VM Service timed out\n"
        self.assertEqual(self.run_attempts((failed, 1), (PASSED, 0)), (2, 0))

    def test_failed_tests_are_not_retried(self):
        self.assertEqual(self.run_attempts((FAILED, 1)), (1, 1))
        self.assertEqual(self.run_attempts((FAILED + CUT_OFF, 124)), (1, 124))

    def test_failed_build_is_not_retried(self):
        self.assertEqual(self.run_attempts(("Xcode build failed\n", 1)), (1, 1))


if __name__ == "__main__":
    unittest.main()
