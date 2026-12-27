"""When the iOS integration tests are retried (no Flutter or simulator required)."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "run_ios_integration_tests.sh"

BUILT = "Xcode build done.                                           157.7s\n"
STARTED = BUILT + "00:00 +0: password (setUpAll)\n"
PASSED = STARTED + "00:26 +32 ~4: (tearDownAll)\n"
FAILED = STARTED + "00:02 +1 -1: password opens [E]\n"
# What the supervisor and flutter print when the time is up. The supervisor then
# exits with 124, as the fake flutter does here, so no test has to wait.
STOPPED = "--- command exceeded 1200s; stopping process group 1 (SIGKILL after 30s)\n"
NO_CONNECTION = "Connecting to the VM Service timed out\n"
CUT_OFF = STOPPED + "00:12 +9: password reloads - did not complete [E]\n"


REBOOT = ["60 shutdown", "60 boot", "300 bootstatus"]


class RetryTest(unittest.TestCase):
    def run_attempts(self, *attempts, broken="", extra_env=None):
        """Runs the script; each attempt is the (output, exit code) of flutter.

        Returns the exit code and every supervised command with its time limit.
        The simctl command named by [broken] fails.
        """
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for index, (output, code) in enumerate(attempts, start=1):
                (root / f"output{index}").write_text(output)
                (root / f"code{index}").write_text(str(code))
            # Stands in for the supervisor: SCRIPT --timeout N --kill-after N -- COMMAND...
            self.write_tool(
                root / "python3",
                'limit="$3"; shift 6\n'
                'if [ "$1" = xcrun ]; then name="$3"; else name="$1"; fi\n'
                'echo "$limit $name" >> "$FAKES/commands"\n'
                'exec "$@"\n',
            )
            self.write_tool(
                root / "flutter",
                'echo "$@" >> "$FAKES/runs"\n'
                'run=$(($(wc -l < "$FAKES/runs")))\n'
                'cat "$FAKES/output$run"\n'
                'exit "$(cat "$FAKES/code$run")"\n',
            )
            self.write_tool(root / "xcrun", '[ "$2" != "$BROKEN" ]\n')
            env = {
                **os.environ,
                "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                "FAKES": str(root),
                "BROKEN": broken,
                "SIMULATOR": "udid",
            }
            if extra_env:
                env.update(extra_env)
            result = subprocess.run(
                [str(SCRIPT), "--dart-define=A=b"],
                env=env,
                capture_output=True,
                text=True,
            )
            for run in (root / "runs").read_text().splitlines():
                self.assertIn("-d udid", run)
                self.assertIn("--dart-define=A=b", run)
            return result.returncode, (root / "commands").read_text().splitlines()

    @staticmethod
    def write_tool(path, body):
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def assert_runs_once(self, output, code):
        self.assertEqual(self.run_attempts((output, code)), (code, ["1200 flutter"]))

    def assert_retried(self, output, code):
        self.assertEqual(
            self.run_attempts((output, code), (PASSED, 0)),
            (0, ["1200 flutter", *REBOOT, "780 flutter"]),
        )

    def test_success_runs_once(self):
        self.assert_runs_once(PASSED, 0)

    def test_hang_while_closing_is_retried(self):
        self.assert_retried(
            PASSED + STOPPED + "00:44 +32 ~4 -1: loading all_suites.dart [E]\n", 124,
        )

    def test_running_out_of_time_is_retried(self):
        self.assert_retried(STARTED + CUT_OFF, 124)

    def test_app_that_never_starts_is_retried_twice(self):
        commands = ["1200 flutter", *REBOOT, "780 flutter", *REBOOT, "780 flutter"]
        hang = (BUILT + STOPPED, 124)
        self.assertEqual(self.run_attempts(hang, hang, (PASSED, 0)), (0, commands))
        self.assertEqual(self.run_attempts(hang, hang, hang), (124, commands))

    def test_failed_connection_is_retried(self):
        self.assert_retried(BUILT + NO_CONNECTION, 1)
        # Flutter reports it as a failure to load, and can hang after that.
        self.assert_retried(
            BUILT + "00:00 +0 -1: loading all_suites.dart [E]\n" + NO_CONNECTION + STOPPED, 124,
        )

    def test_attempt_after_an_unfinished_build_gets_time_to_build(self):
        no_settings = (
            "No Xcode build settings have been found. Please check possible errors above.\n"
            "Could not build the application for the simulator.\n"
            "00:00 +0 -1: loading all_suites.dart [E]\n"
        )
        for output, code in ((no_settings, 1), (STOPPED, 124)):
            with self.subTest(code):
                self.assertEqual(
                    self.run_attempts((output, code), (PASSED, 0)),
                    (0, ["1200 flutter", *REBOOT, "1200 flutter"]),
                )

    def test_failed_tests_are_not_retried(self):
        self.assert_runs_once(FAILED, 1)
        self.assert_runs_once(FAILED + CUT_OFF, 124)
        self.assert_runs_once(STARTED + NO_CONNECTION, 1)
        # Shards without a setUpAll still count as started once a test line prints.
        shard_started = BUILT + "00:00 +0: layout a pair is shown whole\n"
        self.assert_runs_once(shard_started + NO_CONNECTION, 1)

    def test_custom_timeout_env_vars_override_defaults(self):
        self.assertEqual(
            self.run_attempts(
                (BUILT + NO_CONNECTION, 1),
                (PASSED, 0),
                extra_env={"IOS_TEST_TIMEOUT": "900", "IOS_TEST_RETRY_TIMEOUT": "540"},
            ),
            (0, ["900 flutter", *REBOOT, "540 flutter"]),
        )

    def test_failure_that_is_still_being_reported_is_not_retried(self):
        self.assert_runs_once(
            STARTED + "══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞══\n" + CUT_OFF, 124,
        )

    def test_failure_before_much_output_is_not_retried(self):
        # More than a pipe holds, so that a reader that stops early is noticed.
        trace = "#1      a line of a long stack trace (package:example/example.dart)\n" * 20000
        self.assert_runs_once(FAILED + trace + CUT_OFF, 124)

    def test_failed_build_is_not_retried(self):
        self.assert_runs_once("Xcode build failed\n", 1)

    def test_simulator_that_does_not_reboot_ends_the_run(self):
        for count, broken in ((2, "boot"), (3, "bootstatus")):
            with self.subTest(broken):
                self.assertEqual(
                    self.run_attempts((STOPPED, 124), broken=broken),
                    (124, ["1200 flutter", *REBOOT[:count]]),
                )
        # It may have shut down by itself, so only booting has to work.
        self.assertEqual(
            self.run_attempts((BUILT + STOPPED, 124), (PASSED, 0), broken="shutdown"),
            (0, ["1200 flutter", *REBOOT, "780 flutter"]),
        )


if __name__ == "__main__":
    unittest.main()
