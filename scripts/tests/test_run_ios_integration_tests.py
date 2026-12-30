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

ALL_SUITES = [
    "annotation",
    "password",
    "layout",
    "outline",
    "page places on iOS",
    "page tap",
    "page text",
    "paging",
    "pdf document",
    "progressive",
    "sources",
    "text layer",
    "zoom",
    "landscape",
]
SHARD_1_SUITES = [name for name in ALL_SUITES if name not in ("page places on iOS", "zoom")]
RUST_1_SUITES = ["layout", "page places on iOS", "landscape"]

CLOSE_HANG_TAIL = (
    STOPPED
    + "unhandled error during finalization of test:\n"
    + "/repo/packages/flutter_pdfview/example/integration_test/all_suites.dart\n"
    + "Error: Unable to terminate io.endigo.flutter.pdfview.example on udid:\n"
    + "ProcessException: Process exited abnormally with exit code -15:\n"
    + "  Command: /usr/bin/arch -arm64e xcrun simctl terminate udid io.endigo.flutter.pdfview.example\n"
    + "09:09 +84 ~6 -1: loading /repo/packages/flutter_pdfview/example/integration_test/all_suites.dart [E]\n"
)


REBOOT = ["60 shutdown", "60 boot", "300 bootstatus"]


def build_suite_log(
    suites,
    *,
    with_hooks=("password", "sources", "text layer"),
    skip_hooks=(),
    final_teardown=True,
    all_skipped=False,
    stall_last=False,
):
    """Builds a realistic expanded-reporter log for [suites]."""
    lines = [BUILT.rstrip("\n")]
    passed = 0
    skipped = 0

    def prefix():
        return f"00:10 +{passed}" + (f" ~{skipped}" if skipped else "")

    for suite in suites:
        if suite in with_hooks:
            lines.append(f"{prefix()}: {suite} (setUpAll)")
        lines.append(f"{prefix()}: {suite} runs its check")
        if all_skipped:
            skipped += 1
        elif not (stall_last and suite == suites[-1]):
            passed += 1
        if suite in with_hooks and suite not in skip_hooks:
            lines.append(f"{prefix()}: {suite} (tearDownAll)")

    if final_teardown:
        lines.append(f"{prefix()}: (tearDownAll)")
    return "\n".join(lines) + "\n"


class RetryTest(unittest.TestCase):
    def run_attempts(self, *attempts, broken="", hangs_once="", extra_env=None, extra_args=()):
        """Runs the script; each attempt is the (output, exit code) of flutter.

        Returns the exit code, supervised commands, and stdout.
        The simctl command named by [broken] fails, and [hangs_once] times out the first time.
        """
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for index, (output, code) in enumerate(attempts, start=1):
                (root / f"output{index}").write_text(output)
                (root / f"code{index}").write_text(str(code))
            (root / "tmp").mkdir()
            self.write_tool(root / "plutil", "echo example.bundle\n")
            self.write_tool(
                root / "python3",
                'limit="$3"; shift 5\n'
                'if [ "$1" = --ios-launch-log ]; then test -f "$2" || exit 1; shift 2; fi\n'
                'if [ "$1" = --ios-installed ]; then shift; fi\n'
                'shift\n'
                'if [ "$1" = xcrun ]; then name="$3"; else name="$1"; fi\n'
                'echo "$limit $name" >> "$FAKES/commands"\n'
                'exec "$@"\n',
            )
            report = (
                'echo "$@" >> "$FAKES/runs"\n'
                'run=$(($(wc -l < "$FAKES/runs")))\n'
                'cat "$FAKES/output$run"\n'
                'exit "$(cat "$FAKES/code$run")"\n'
            )
            self.write_tool(root / "flutter", report)
            self.write_tool(
                root / "xcrun",
                '[ "$2" != "$BROKEN" ] || exit 1\n'
                'if [ "$2" = "$HANGS_ONCE" ] && mkdir "$FAKES/hung" 2>/dev/null; then exit 124; fi\n'
                'case "$2" in\n'
                '  get_app_container) echo "$FAKES";;\n'
                '  launch) test "$(cat "$FAKES/tmp/pdfview-shard")" = "$IOS_TEST_SHARD" || exit 2\n'
                + report + '  ;;\nesac\n',
            )
            env = {
                **os.environ,
                "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                "FAKES": str(root),
                "BROKEN": broken,
                "HANGS_ONCE": hangs_once,
                "SIMULATOR": "udid",
            }
            if extra_env:
                env.update(extra_env)
            standalone = bool(env.get("IOS_TEST_APP"))
            args = [str(SCRIPT)] if standalone else [str(SCRIPT), "--dart-define=A=b", *extra_args]
            result = subprocess.run(
                args,
                env=env,
                capture_output=True,
                text=True,
            )
            (root / "runs").touch()
            for run in (root / "runs").read_text().splitlines():
                if standalone:
                    self.assertIn("simctl launch --console udid example.bundle", run)
                    self.assertIn("--enable-checked-mode --verify-entry-points", run)
                    self.assertIn("-PDFKit2_UsePageAnalyzerV2 NO", run)
                else:
                    self.assertIn("-d udid", run)
                    self.assertIn("--dart-define=A=b", run)
            return result.returncode, (root / "commands").read_text().splitlines(), result.stdout

    @staticmethod
    def write_tool(path, body):
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def assert_runs_once(self, output, code, **kwargs):
        rc, cmds, _ = self.run_attempts((output, code), **kwargs)
        self.assertEqual((rc, cmds), (code, ["1200 flutter"]))

    def assert_retried(self, output, code, **kwargs):
        rc, cmds, _ = self.run_attempts((output, code), (PASSED, 0), **kwargs)
        self.assertEqual((rc, cmds), (0, ["1200 flutter", *REBOOT, "780 flutter"]))

    def test_success_runs_once(self):
        self.assert_runs_once(PASSED, 0)

    def run_app(self, *attempts, **kwargs):
        return self.run_attempts(*attempts, extra_env={
            "IOS_TEST_APP": "Runner.app", "IOS_TEST_ENGINE": "rust", "IOS_TEST_SHARD": "2/2",
        }, **kwargs)

    @staticmethod
    def app_report():
        # The standalone reporter counts hooks. One PDFKit-only case is skipped.
        return (
            "00:00 +0: (setUpAll)\n"
            + "".join(f"00:02 +{i}: page places on iOS case {i}\n" for i in range(1, 22))
            + "00:03 +21 ~1: zoom first\n00:04 +22 ~1: zoom second\n"
            + "00:05 +23 ~1: (tearDownAll)\n00:05 +24 ~1: All tests passed!\n"
            + "Integration binding passed: rust\n"
        )

    def test_prebuilt_app_requires_both_reports_and_every_suite(self):
        report = self.app_report()
        self.assertEqual(self.run_app((report, 0))[0], 0)
        for incomplete in (
            "", report.split("00:05")[0], report.split("Integration binding")[0],
            report.replace("All tests passed!", "Some tests failed."),
            report.replace("rust", "pdfkit"), report.replace("zoom", "other"),
            report.replace("00:04 +22 ~1: zoom second\n", ""),
            report.replace("00:05 +23 ~1", "00:05 +22 ~2").replace("+24 ~1", "+23 ~2"),
            report.replace("(tearDownAll)", "zoom third"),
            "Uncaught error: bad shard\n" + report, FAILED + report,
        ):
            with self.subTest(tail=incomplete[-140:]):
                rc, commands, _ = self.run_app((incomplete, 0))
                self.assertNotEqual(rc, 0)
                self.assertEqual(commands.count("1200 launch"), 1)
        self.assertNotEqual(self.run_app((report, 1))[0], 0)

    def test_prebuilt_retries_silent_launch_only(self):
        hang = "--- no output for 120s after app install\n" + STOPPED
        rc, commands, _ = self.run_app((hang, 124), (self.app_report(), 0))
        self.assertEqual(rc, 0)
        prepare = ["180 install", "60 get_app_container"]
        self.assertEqual(commands, [*prepare, "1200 launch", *REBOOT, *prepare, "780 launch"])
        for output in (FAILED + hang, STARTED + STOPPED, STARTED + hang,
                       "Uncaught error: bad shard\n" + hang):
            self.assertEqual(self.run_app((output, 124))[:2], (124, [*prepare, "1200 launch"]))

    def test_prebuilt_app_is_prepared_again_after_a_hang(self):
        prepare = ["180 install", "60 get_app_container"]
        for count, command in enumerate(("install", "get_app_container"), start=1):
            with self.subTest(command):
                rc, commands, _ = self.run_app((self.app_report(), 0), hangs_once=command)
                self.assertEqual(rc, 0)
                self.assertEqual(commands, [*prepare[:count], *REBOOT, *prepare, "780 launch"])
        rc, commands, _ = self.run_app(broken="install")
        self.assertEqual(rc, 1)
        self.assertEqual(commands, [prepare[0], *REBOOT, prepare[0], *REBOOT, prepare[0]])

    def test_hang_while_closing_without_complete_suites_fails(self):
        self.assert_runs_once(
            PASSED + STOPPED + "00:44 +32 ~4 -1: loading all_suites.dart [E]\n", 124,
        )

    def test_hang_during_simctl_terminate_after_all_suites_passes_with_warning(self):
        full_log = build_suite_log(ALL_SUITES) + CLOSE_HANG_TAIL
        rc, cmds, stdout = self.run_attempts((full_log, 124))
        self.assertEqual(rc, 0)
        self.assertEqual(cmds, ["1200 flutter"])
        self.assertIn("::warning::", stdout)
        self.assertIn("simctl terminate", stdout)

    def test_hang_during_simctl_terminate_on_sharded_run_passes_with_warning(self):
        for shard, suites in (
            ("1/2", SHARD_1_SUITES),
            ("2/2", [name for name in ALL_SUITES if name not in SHARD_1_SUITES]),
            ("rust-1", RUST_1_SUITES),
            ("rust-2", [name for name in ALL_SUITES if name not in RUST_1_SUITES]),
        ):
            with self.subTest(shard):
                shard_log = build_suite_log(suites) + CLOSE_HANG_TAIL
                rc, cmds, stdout = self.run_attempts(
                    (shard_log, 124),
                    extra_args=(f"--dart-define=PDFVIEW_SHARD={shard}",),
                )
                self.assertEqual(rc, 0)
                self.assertEqual(cmds, ["1200 flutter"])
                self.assertIn("::warning::", stdout)

    def test_hang_during_simctl_terminate_when_last_suite_has_teardown_passes(self):
        custom_log = build_suite_log(["password", "text layer"]) + CLOSE_HANG_TAIL
        rc, cmds, stdout = self.run_attempts(
            (custom_log, 124),
            extra_env={"IOS_EXPECTED_SUITES": "password\ntext layer"},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(cmds, ["1200 flutter"])
        self.assertIn("::warning::", stdout)

    def test_missing_suite_cannot_count_as_passed_on_close_hang(self):
        missing_last = build_suite_log(ALL_SUITES[:-1]) + CLOSE_HANG_TAIL
        missing_middle = build_suite_log(ALL_SUITES[:5] + ALL_SUITES[6:]) + CLOSE_HANG_TAIL
        wrong_shard = build_suite_log(SHARD_1_SUITES) + CLOSE_HANG_TAIL
        for name, log, args in (
            ("missing last suite", missing_last, ()),
            ("missing middle suite", missing_middle, ()),
            ("shard 1/2 checked against all suites", wrong_shard, ()),
            ("unknown shard", wrong_shard, ("--dart-define=PDFVIEW_SHARD=bogus",)),
        ):
            with self.subTest(name):
                self.assert_runs_once(log, 124, extra_args=args)

    def test_failed_test_cannot_count_as_passed_on_close_hang(self):
        with_e = (
            build_suite_log(ALL_SUITES)
            .replace("00:10 +1: password runs its check", "00:10 +1 -1: password runs its check [E]")
            + CLOSE_HANG_TAIL
        )
        with_exception = (
            build_suite_log(ALL_SUITES)
            .replace(
                "00:10 +1: password runs its check",
                "00:10 +1: password runs its check\n══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞══",
            )
            + CLOSE_HANG_TAIL
        )
        for name, log in (("failed test [E]", with_e), ("flutter exception", with_exception)):
            with self.subTest(name):
                self.assert_runs_once(log, 124)

    def test_crash_or_incomplete_run_cannot_count_as_passed(self):
        # Non-timeout exit code (crash / non-zero exit without hitting supervisor timeout).
        crashed = build_suite_log(ALL_SUITES) + CLOSE_HANG_TAIL
        self.assert_runs_once(crashed, 1)

        # Device disconnect before timeout.
        disconnected = build_suite_log(ALL_SUITES) + "Lost connection to device.\n" + CLOSE_HANG_TAIL
        self.assert_runs_once(disconnected, 124)

        # Missing final top-level (tearDownAll) (e.g. hung inside the last test).
        no_final_teardown = build_suite_log(ALL_SUITES, final_teardown=False) + CLOSE_HANG_TAIL
        self.assert_runs_once(no_final_teardown, 124)

        # A test was still running when timeout fired ("did not complete [E]").
        did_not_complete = (
            build_suite_log(ALL_SUITES)
            + CLOSE_HANG_TAIL
            + "09:09 +84 ~6 -1: zoom a resize - did not complete [E]\n"
        )
        self.assert_runs_once(did_not_complete, 124)

        # Top-level (tearDownAll) itself failed after timeout.
        teardown_failed = (
            build_suite_log(ALL_SUITES)
            + CLOSE_HANG_TAIL
            + "09:09 +84 ~6 -1: (tearDownAll) [E]\n"
        )
        self.assert_runs_once(teardown_failed, 124)

        # Hung after (tearDownAll) without the `Unable to terminate ... simctl terminate` signature.
        no_terminate_error = build_suite_log(ALL_SUITES) + STOPPED + "09:09 +84 ~6 -1: loading all_suites.dart [E]\n"
        self.assert_runs_once(no_terminate_error, 124)

        # Suite ran (setUpAll) without its matching (tearDownAll).
        missing_suite_teardown = build_suite_log(ALL_SUITES, skip_hooks=("sources",)) + CLOSE_HANG_TAIL
        self.assert_runs_once(missing_suite_teardown, 124)

        # All tests skipped (+0 ~13).
        all_skipped = build_suite_log(ALL_SUITES, all_skipped=True) + CLOSE_HANG_TAIL
        self.assert_runs_once(all_skipped, 124)

        # Last test started but never incremented the count before (tearDownAll).
        stalled_last = build_suite_log(ALL_SUITES, stall_last=True) + CLOSE_HANG_TAIL
        self.assert_runs_once(stalled_last, 124)

    def test_running_out_of_time_during_a_test_fails(self):
        self.assert_runs_once(STARTED + CUT_OFF, 124)

    def test_app_that_never_starts_is_retried_twice(self):
        commands = ["1200 flutter", *REBOOT, "780 flutter", *REBOOT, "780 flutter"]
        hang = (BUILT + STOPPED, 124)
        self.assertEqual(self.run_attempts(hang, hang, (PASSED, 0))[:2], (0, commands))
        self.assertEqual(self.run_attempts(hang, hang, hang)[:2], (124, commands))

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
                    self.run_attempts((output, code), (PASSED, 0))[:2],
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
            )[:2],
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
                    self.run_attempts((STOPPED, 124), broken=broken)[:2],
                    (124, ["1200 flutter", *REBOOT[:count]]),
                )
        # It may have shut down by itself, so only booting has to work.
        self.assertEqual(
            self.run_attempts((BUILT + STOPPED, 124), (PASSED, 0), broken="shutdown")[:2],
            (0, ["1200 flutter", *REBOOT, "780 flutter"]),
        )


if __name__ == "__main__":
    unittest.main()
