#!/usr/bin/env python3
"""Run a POSIX command with live output and bounded process-group cleanup."""

import argparse
import os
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--timeout", type=positive_seconds, default=600)
    parser.add_argument("--kill-after", type=positive_seconds, default=30)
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
            result = process.wait(timeout=args.timeout)
        except subprocess.TimeoutExpired:
            print(
                f"--- command exceeded {args.timeout:g}s; stopping process group "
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
