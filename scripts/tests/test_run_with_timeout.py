"""Process-level regressions for CI's timeout supervisor (no Flutter required)."""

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


class IOSLaunchTest(unittest.TestCase):
    def setUp(self):
        self.wait = runpy.run_path(str(SUPERVISOR))["wait_for_ios_launch"]
        self.process = mock.Mock(args=["flutter"])
        self.log = mock.Mock()

    def test_only_silence_after_a_completed_build_has_a_shorter_deadline(self):
        self.log.read_bytes.side_effect = [
            b"loading\n", b"Running Xcode build...\n",
            b"Xcode build done. 159.9s\n", b"Xcode build done. 159.9s\n",
        ]
        self.process.wait.side_effect = subprocess.TimeoutExpired("flutter", 1)
        with mock.patch("time.monotonic", side_effect=[0, 1, 210, 300, 480]):
            with self.assertRaises(subprocess.TimeoutExpired) as raised:
                self.wait(self.process, 900, self.log)
        self.assertEqual(raised.exception.timeout, 180)
        self.assertEqual(self.process.wait.call_count, 3)

    def test_first_test_disarms_launch_timer_and_keeps_original_deadline(self):
        built = b"Xcode build done. 159.9s\n"
        self.log.read_bytes.side_effect = [built, built + b"00:00 +0: layout a pair\n"]
        self.process.wait.side_effect = [subprocess.TimeoutExpired("flutter", 1), 7]
        with mock.patch("time.monotonic", side_effect=[0, 120, 187]):
            self.assertEqual(self.wait(self.process, 900, self.log), 7)
        self.process.wait.assert_called_with(timeout=713)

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
                self.wait(self.process, 900, self.log, installed=True)
        self.assertEqual(raised.exception.timeout, 120)

    def test_installed_app_keeps_original_timeout_after_first_report(self):
        self.log.read_bytes.return_value = b"Runner: warning\n00:00 +0: (setUpAll)\n"
        self.process.wait.return_value = 0
        with mock.patch("time.monotonic", side_effect=[0, 30]):
            self.assertEqual(self.wait(self.process, 900, self.log, installed=True), 0)
        self.process.wait.assert_called_with(timeout=870)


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
