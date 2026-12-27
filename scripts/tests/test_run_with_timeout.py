"""Process-level regressions for CI's timeout supervisor (no Flutter required)."""

import io
import os
from pathlib import Path
import select
import runpy
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock


SUPERVISOR = Path(__file__).resolve().parents[1] / "run_with_timeout.py"


class IOSWatchdogTest(unittest.TestCase):
    def setUp(self):
        self.wait = runpy.run_path(str(SUPERVISOR))["wait_for_ios"]
        self.process = mock.Mock(args=["flutter"])
        self.log = mock.Mock()
        self.output = io.StringIO()
        capture = mock.patch("sys.stdout", self.output)
        capture.start()
        self.addCleanup(capture.stop)

    def test_only_silence_after_a_completed_build_has_a_shorter_deadline(self):
        self.log.read_bytes.side_effect = [
            b"00:00 +0: loading all_suites.dart\n", b"Running Xcode build...\n",
            b"Xcode build done. 159.9s\n", b"Xcode build done. 159.9s\n",
        ]
        self.process.wait.side_effect = subprocess.TimeoutExpired("flutter", 1)
        with mock.patch("time.monotonic", side_effect=[0, 1, 210, 300, 480]):
            with self.assertRaises(subprocess.TimeoutExpired) as raised:
                self.wait(self.process, 900, self.log)
        self.assertEqual(raised.exception.timeout, 180)
        self.assertEqual(self.process.wait.call_count, 3)

    def test_first_test_disarms_launch_timer(self):
        built = b"Xcode build done. 159.9s\n"
        running = built + b"00:00 +0: layout a pair\n"
        self.log.read_bytes.side_effect = [built, running, running + b"00:20 +1: next\n"]
        self.process.wait.side_effect = [subprocess.TimeoutExpired("flutter", 1)] * 2 + [7]
        with mock.patch("time.monotonic", side_effect=[0, 120, 290, 310]):
            self.assertEqual(self.wait(self.process, 900, self.log), 7)

    def test_launch_does_not_extend_total_timeout(self):
        self.log.read_bytes.return_value = b"Xcode build done. 500s\n"
        self.process.wait.side_effect = subprocess.TimeoutExpired("flutter", 1)
        with mock.patch("time.monotonic", side_effect=[0, 539, 540]):
            with self.assertRaises(subprocess.TimeoutExpired) as raised:
                self.wait(self.process, 540, self.log)
        self.assertEqual(raised.exception.timeout, 540)

    def test_installed_app_waits_two_minutes_for_reporter_not_system_logs(self):
        self.log.read_bytes.return_value = b"Runner: startup warning\n"
        self.process.wait.side_effect = subprocess.TimeoutExpired("simctl", 1)
        with mock.patch("time.monotonic", side_effect=[0, 1, 119, 120]):
            with self.assertRaises(subprocess.TimeoutExpired) as raised:
                self.wait(self.process, 900, self.log, installed="example.bundle")
        self.assertEqual(raised.exception.timeout, 120)

    def test_reporter_progress_does_not_extend_overall_deadline(self):
        self.log.read_bytes.side_effect = [
            b"00:00 +0: (setUpAll)\n", b"00:42 +1: first\n", b"01:24 +2: next\n",
        ]
        self.process.wait.side_effect = subprocess.TimeoutExpired("simctl", 1)
        with mock.patch("time.monotonic", side_effect=[0, 30, 72, 114, 120]):
            with self.assertRaises(subprocess.TimeoutExpired) as raised:
                self.wait(self.process, 120, self.log, installed="example.bundle")
        self.assertEqual(raised.exception.timeout, 120)
        self.assertEqual(self.process.wait.call_count, 3)

    def test_stalled_test_samples_only_its_app_then_fails_despite_other_output(self):
        report = b"01:28 +30 ~1: page places on iOS at zoom 1.0\n"
        self.log.read_bytes.side_effect = [
            report, report + b"Runner: warning\n", report + b"Analysis of sampling Runner\n",
            report + b"Runner: still busy\n", report + b"03:28 +31: incom",
        ]
        self.process.wait.side_effect = subprocess.TimeoutExpired("simctl", 1)
        services = ("101 0 UIKitApplication:example.bundle.extra[aaa]\n"
                    "102 0 UIKitApplication:exampleXbundle[bbb]\n"
                    "103 0 UIKitApplication:example.bundle[ccc][rb-legacy]\n")
        with mock.patch.dict(os.environ, SIMULATOR="phone"), \
                mock.patch("time.monotonic", side_effect=[0, 88, 148, 151, 207, 208]), \
                mock.patch("subprocess.check_output", side_effect=[
                    services, "stack trace\nBinary Images: omitted", "Runner events",
                ]) as run:
            with self.assertRaises(subprocess.TimeoutExpired) as raised:
                self.wait(self.process, 900, self.log, installed="example.bundle")
        self.assertEqual(raised.exception.timeout, 120)
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(commands[0], ["xcrun", "simctl", "spawn", "phone", "launchctl", "list"])
        self.assertEqual(commands[1][:2], ["sample", "103"])
        self.assertEqual(commands[2][:6], ["xcrun", "simctl", "spawn", "phone", "log", "show"])
        self.assertIn("processIdentifier == 103", commands[2])
        self.assertTrue(all(call.kwargs["timeout"] > 0 for call in run.call_args_list))
        self.assertIn("stack trace", self.output.getvalue())
        self.assertIn("Runner events", self.output.getvalue())
        self.assertNotIn("omitted", self.output.getvalue())
        self.assertRegex(self.output.getvalue(), r"::error::.*page places on iOS at zoom 1\.0")

    def test_progress_after_a_sample_gets_a_fresh_deadline(self):
        first = b"00:00 +0: layout a pair\n"
        second = first + b"01:03 +1: page places\n"
        self.log.read_bytes.side_effect = [first, first, second, second]
        self.process.wait.side_effect = [subprocess.TimeoutExpired("flutter", 1)] * 2 + [0]
        with mock.patch("time.monotonic", side_effect=[0, 10, 70, 73, 131]), \
                mock.patch.dict(os.environ, SIMULATOR="phone"), \
                mock.patch("subprocess.check_output", side_effect=OSError("unavailable")) as run:
            self.assertEqual(self.wait(self.process, 900, self.log), 0)
        run.assert_called_once()

    def test_sample_timeout_still_collects_events_and_fails(self):
        self.log.read_bytes.return_value = b"00:00 +0: stuck\n"
        self.process.wait.side_effect = subprocess.TimeoutExpired("simctl", 1)
        with mock.patch.dict(os.environ, SIMULATOR="phone"), \
                mock.patch("time.monotonic", side_effect=[0, 1, 61, 121]), \
                mock.patch("subprocess.check_output", side_effect=[
                    "103 0 UIKitApplication:example.bundle[ccc]\n",
                    subprocess.TimeoutExpired("sample", 25), "Runner events",
                ]) as run:
            with self.assertRaises(subprocess.TimeoutExpired) as raised:
                self.wait(self.process, 900, self.log, installed="example.bundle")
        self.assertEqual(raised.exception.timeout, 120)
        self.assertEqual(run.call_count, 3)
        self.assertIn("Runner events", self.output.getvalue())
        self.assertIn("::error::iOS test stalled for 120s: 00:00 +0: stuck", self.output.getvalue())


class TimeoutTest(unittest.TestCase):
    def start(self, code, timeout=2):
        process = subprocess.Popen(
            [
                sys.executable, str(SUPERVISOR),
                "--timeout", str(timeout), "--kill-after", "0.2", "--",
                sys.executable, "-u", "-c", code,
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        self.addCleanup(process.stdout.close)
        self.addCleanup(self.stop, process)
        return process

    @staticmethod
    def stop(process):
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=3)

    def read_live_line(self, process):
        ready, _, _ = select.select([process.stdout], [], [], 3)
        self.assertTrue(ready, "output was buffered or the command did not start")
        return process.stdout.readline()

    def test_streams_before_completion_and_preserves_success(self):
        process = self.start("import time; print('running'); time.sleep(0.5)")
        self.assertEqual(self.read_live_line(process), "running\n")
        self.assertIsNone(process.poll())
        process.communicate(timeout=4)
        self.assertEqual(process.returncode, 0)

    def test_preserves_failure_and_stderr(self):
        process = self.start("import sys; print('failed', file=sys.stderr); sys.exit(7)")
        output, _ = process.communicate(timeout=4)
        self.assertIn("failed", output)
        self.assertEqual(process.returncode, 7)

    def test_timeout_cannot_pass_when_term_handler_exits_zero(self):
        process = self.start(
            "import signal, sys, time; "
            "signal.signal(signal.SIGTERM, lambda *_: sys.exit(0)); "
            "print('ready'); time.sleep(60)",
            timeout=0.5,
        )
        output, _ = process.communicate(timeout=4)
        self.assertIn("command exceeded", output)
        self.assertEqual(process.returncode, 124)

    def test_force_kills_leader_ignoring_term(self):
        process = self.start(
            "import signal, time; "
            "signal.signal(signal.SIGTERM, signal.SIG_IGN); "
            "print('ready'); time.sleep(60)",
            timeout=0.5,
        )
        process.communicate(timeout=4)
        self.assertEqual(process.returncode, 124)

    @unittest.skipUnless(sys.platform == "darwin", "XNU zombie-group behaviour")
    def test_zombie_group_does_not_report_permission_failure(self):
        signal_group = runpy.run_path(str(SUPERVISOR))["signal_group"]
        process = subprocess.Popen(
            [sys.executable, "-c", "pass"], start_new_session=True,
        )
        try:
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                state = subprocess.check_output(
                    ["ps", "-o", "stat=", "-p", str(process.pid)], text=True,
                ).strip()
                if state.startswith("Z"):
                    break
                time.sleep(0.05)
            else:
                self.fail("child did not become a zombie")
            self.assertFalse(signal_group(process, 0))
        finally:
            if process.poll() is None:
                process.kill()
            process.wait()

    def test_waits_for_a_group_that_refuses_signals_while_exiting(self):
        stop_group = runpy.run_path(str(SUPERVISOR))["stop_group"]
        process = mock.Mock(pid=4242)
        with mock.patch("sys.platform", "darwin"), \
                mock.patch("os.killpg", side_effect=PermissionError) as killpg, \
                mock.patch("subprocess.check_output", side_effect=[
                    "4242 ?E\n", "4242 ?E\n", "4242 Z\n",
                ]):
            stop_group(process, grace=30)
        self.assertEqual(
            [call.args[1] for call in killpg.call_args_list], [signal.SIGTERM, 0, 0],
        )

    def test_group_that_never_accepts_signals_is_given_up_on(self):
        supervisor = runpy.run_path(str(SUPERVISOR))
        process = mock.Mock(pid=4242)

        def wait(timeout=None):
            self.assertIsNotNone(timeout, "would wait forever")
            raise subprocess.TimeoutExpired("command", timeout)

        process.wait.side_effect = wait
        arguments = [str(SUPERVISOR), "--timeout", "0.2", "--kill-after", "0.2", "--", "command"]
        with mock.patch("sys.platform", "darwin"), \
                mock.patch("sys.argv", arguments), \
                mock.patch("subprocess.Popen", return_value=process), \
                mock.patch("os.killpg", side_effect=PermissionError) as killpg, \
                mock.patch("subprocess.check_output", side_effect=[
                    "4242 S+\n", subprocess.TimeoutExpired("ps", 10),
                ] + ["4242 ?E\n"] * 100):
            self.assertEqual(supervisor["main"](), 124)
        self.assertEqual(killpg.call_args_list[0].args, (4242, signal.SIGTERM))
        self.assertEqual(killpg.call_args_list[-1].args, (4242, signal.SIGKILL))

    def assert_stubborn_child_stopped(self, cancel=False, parent_exits=False):
        with tempfile.TemporaryDirectory() as directory:
            pid_file = Path(directory) / "child.pid"
            child_code = (
                "import os, signal, time; "
                "from pathlib import Path; "
                "signal.signal(signal.SIGTERM, signal.SIG_IGN); "
                f"Path({str(pid_file)!r}).write_text(str(os.getpid())); "
                "print('ready', flush=True); time.sleep(60)"
            )
            process = self.start(
                "import subprocess, sys, time; "
                f"subprocess.Popen([sys.executable, '-u', '-c', {child_code!r}]); "
                + ("time.sleep(0.2)" if parent_exits else "time.sleep(60)"),
                timeout=5 if cancel else 0.7,
            )
            child_pid = None
            try:
                self.assertEqual(self.read_live_line(process), "ready\n")
                child_pid = int(pid_file.read_text())
                if cancel:
                    process.send_signal(signal.SIGTERM)
                # The child inherits stdout: communicate cannot reach EOF if
                # cleanup stops when the parent exits and leaves the child alive.
                process.communicate(timeout=4)
                self.assertEqual(process.returncode, 143 if cancel else (0 if parent_exits else 124))
                deadline = time.monotonic() + 2
                while time.monotonic() < deadline:
                    state = subprocess.run(
                        ["ps", "-o", "stat=", "-p", str(child_pid)],
                        capture_output=True, text=True,
                    ).stdout.strip()
                    if not state or state.startswith("Z"):
                        break
                    time.sleep(0.05)
                else:
                    self.fail(f"child {child_pid} survived process-group cleanup")
            finally:
                if child_pid is not None:
                    try:
                        os.kill(child_pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass

    def test_escalates_after_parent_exits_on_term(self):
        self.assert_stubborn_child_stopped()

    def test_cancellation_cleans_up_children(self):
        self.assert_stubborn_child_stopped(cancel=True)

    def test_normal_exit_does_not_leave_children_holding_log_pipe(self):
        self.assert_stubborn_child_stopped(parent_exits=True)

    def test_cancellation_during_cleanup_returns_143(self):
        with tempfile.TemporaryDirectory() as directory:
            pid_file = Path(directory) / "child.pid"
            child_code = (
                "import os, signal, time; "
                "from pathlib import Path; "
                "signal.signal(signal.SIGTERM, lambda *_: print('cleanup', flush=True)); "
                f"pid_file = Path({str(pid_file)!r}); "
                "pending = pid_file.with_suffix('.tmp'); "
                "pending.write_text(str(os.getpid())); pending.rename(pid_file); "
                "time.sleep(60)"
            )
            process = subprocess.Popen(
                [
                    sys.executable, str(SUPERVISOR),
                    "--timeout", "5", "--kill-after", "5", "--",
                    sys.executable, "-u", "-c",
                    "import subprocess, sys, time; "
                    "from pathlib import Path; "
                    f"subprocess.Popen([sys.executable, '-u', '-c', {child_code!r}]); "
                    f"\nwhile not Path({str(pid_file)!r}).exists():\n"
                    "    time.sleep(0.01)\n",
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
            )
            self.addCleanup(process.stdout.close)
            self.addCleanup(self.stop, process)
            try:
                self.assertEqual(self.read_live_line(process), "cleanup\n")
                process.send_signal(signal.SIGTERM)
                process.communicate(timeout=4)
                self.assertEqual(process.returncode, 143)
            finally:
                if pid_file.exists():
                    try:
                        os.kill(int(pid_file.read_text()), signal.SIGKILL)
                    except ProcessLookupError:
                        pass


if __name__ == "__main__":
    unittest.main()
