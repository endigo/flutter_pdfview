#!/usr/bin/env python3
"""Run a POSIX command with live output and bounded process-group cleanup."""

import argparse
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time


def signal_group(process, signum):
    try:
        os.killpg(process.pid, signum)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        if sys.platform != "darwin":
            raise
        # XNU skips zombies when signalling a group and may return EPERM if
        # none are alive, or if one is still exiting. The group is gone only in
        # the first case; in the second, stop_group looks again until its
        # deadline. Neither may replace the command's own exit code.
        process.poll()
        try:
            states = subprocess.check_output(
                ["ps", "-axo", "pgid=,stat="], text=True, timeout=10,
            )
        except subprocess.SubprocessError:
            return True
        for line in states.splitlines():
            pgid, state = line.split()
            if int(pgid) == process.pid and not state.startswith("Z"):
                return True
        return False


def stop_group(process, grace):
    if not signal_group(process, signal.SIGTERM):
        return
    deadline = time.monotonic() + grace
    while time.monotonic() < deadline:
        process.poll()  # Reap the leader, but keep checking its surviving children.
        if not signal_group(process, 0):
            return
        time.sleep(min(0.1, max(0, deadline - time.monotonic())))
    signal_group(process, signal.SIGKILL)


def positive_seconds(value):
    seconds = float(value)
    if not 0 < seconds < float("inf"):
        raise argparse.ArgumentTypeError("must be a finite positive number")
    return seconds


IOS_REPORT = re.compile(
    rb"^(?:\d+:)+\d+ \+\d+(?: ~\d+)?(?: -\d+)?: (?!loading )[^\r\n]+(?=\r?\n)", re.MULTILINE,
)


def ios_diagnostics():
    def output(command, timeout):
        try:
            return subprocess.check_output(command, timeout=timeout, text=True, errors="replace")
        except (OSError, subprocess.SubprocessError) as error:
            print(f"--- diagnostic failed: {error}", flush=True)
            return ""

    # simctl itself hangs when the Mac is overloaded, so look from outside the simulator.
    device = os.environ["SIMULATOR"]
    print(output(["sysctl", "vm.loadavg", "vm.swapusage"], 10), flush=True)
    print("\n".join(output(["ps", "-Aro", "pid,pcpu,rss,time,comm"], 10).splitlines()[:10]), flush=True)
    apps = output(["pgrep", "-f", f"{device}/data/Containers/Bundle/Application/"], 10).split()
    if not apps:
        print(f"--- no running app in simulator {device}", flush=True)
        return
    pid = apps[0]
    sample = output(["sample", pid, "2", "10", "-file", "/dev/stdout"], 25)
    print(sample.partition("Binary Images:")[0], flush=True)
    events = output(["xcrun", "simctl", "spawn", device, "log", "show", "--last", "2m", "--style", "compact",
                     "--predicate", f"processIdentifier == {pid}"], 15)
    print("\n".join(events.splitlines()[-80:]), flush=True)


def wait_for_ios(process, timeout, log, *, installed=False):
    """Bound launch silence and stalled tests independently of the overall deadline."""
    start = time.monotonic()
    deadline = start + timeout
    launch_timeout = 120 if installed else 180
    launch_deadline = start + launch_timeout if installed else None
    last_report = None
    while True:
        now = time.monotonic()
        if now >= deadline:
            raise subprocess.TimeoutExpired(process.args, timeout)
        output = log.read_bytes()
        reports = IOS_REPORT.findall(output)
        if reports:
            if reports[-1] != last_report:
                last_report = reports[-1]
                progress = now
                sampled = False
            elapsed = now - progress
            if elapsed >= 60 and not sampled:
                print(f"--- 60s without progress: {last_report.decode(errors='replace')}", flush=True)
                ios_diagnostics()
                sampled = True
                continue
            if elapsed >= 120:
                print(f"::error::iOS test stalled for 120s: {last_report.decode(errors='replace')}", flush=True)
                raise subprocess.TimeoutExpired(process.args, 120)
        elif installed or output.rstrip().split(b"\n")[-1].startswith(b"Xcode build done."):
            if launch_deadline is None:
                launch_deadline = now + launch_timeout
            if now >= launch_deadline:
                phase = "app install" if installed else "Xcode build"
                print(f"--- no output for {launch_timeout}s after {phase}", flush=True)
                raise subprocess.TimeoutExpired(process.args, launch_timeout)
        try:
            return process.wait(timeout=min(1, deadline - now))
        except subprocess.TimeoutExpired:
            pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--timeout", type=positive_seconds, default=600)
    parser.add_argument("--kill-after", type=positive_seconds, default=30)
    parser.add_argument("--ios-launch-log", type=Path)
    parser.add_argument("--ios-installed", action="store_true")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command
    if command and command[0] == "--":
        command = command[1:]
    if not command:
        parser.error("a command is required")

    process = None
    launching = False
    pending_signal = None

    def interrupted(signum, _frame):
        nonlocal pending_signal
        if launching:
            pending_signal = signum
            return
        raise SystemExit(128 + signum)

    previous = {
        signum: signal.signal(signum, interrupted)
        for signum in (signal.SIGINT, signal.SIGTERM)
    }
    result = None
    cleanup_cancel = None
    try:
        # Defer raising inside Popen so the child session is always registered for cleanup.
        launching = True
        try:
            process = subprocess.Popen(command, start_new_session=True)
        finally:
            launching = False
        if pending_signal is not None:
            raise SystemExit(128 + pending_signal)
        try:
            if args.ios_launch_log:
                result = wait_for_ios(
                    process, args.timeout, args.ios_launch_log, installed=args.ios_installed,
                )
            else:
                result = process.wait(timeout=args.timeout)
        except subprocess.TimeoutExpired as error:
            print(
                f"--- command exceeded {error.timeout:g}s; stopping process group "
                f"{process.pid} (SIGKILL after {args.kill_after:g}s)",
                file=sys.stderr,
                flush=True,
            )
            result = 124
    finally:
        if process is not None:
            def escalate(signum, _frame):
                nonlocal cleanup_cancel
                if cleanup_cancel is None:
                    cleanup_cancel = 128 + signum
                signal_group(process, signal.SIGKILL)

            for signum in previous:
                signal.signal(signum, escalate)
            stop_group(process, args.kill_after)
            try:
                process.wait(timeout=args.kill_after)
            except subprocess.TimeoutExpired:
                print(
                    f"--- process {process.pid} is still there after SIGKILL; going on without it",
                    file=sys.stderr,
                    flush=True,
                )
        for signum, handler in previous.items():
            signal.signal(signum, handler)

    if result != 124 and cleanup_cancel is not None:
        return cleanup_cancel
    return result if result >= 0 else 128 - result


if __name__ == "__main__":
    sys.exit(main())
