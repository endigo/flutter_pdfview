#!/usr/bin/env bash
# Starts an iPhone simulator in the background so setup steps can overlap with
# CoreSimulator warm-up and boot, then waits for it before builds or tests run.
set -euo pipefail

mode="${1:?usage: run_ios_simulator_boot.sh start|wait <state-dir>}"
state_dir="${2:?usage: run_ios_simulator_boot.sh start|wait <state-dir>}"
timeout_secs="${SIMULATOR_BOOT_TIMEOUT:-600}"

pick_iphone_udid() {
  xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
runtimes = sorted((r for r in devices if "iOS" in r), reverse=True)
print(next(d["udid"] for r in runtimes for d in devices[r] if d["name"].startswith("iPhone")))
'
}

boot_worker() {
  local rc=0
  local udid="${SIMULATOR:-}"
  if [[ -z "$udid" ]]; then
    udid="$(pick_iphone_udid)" || rc=$?
  fi
  if [[ "$rc" -eq 0 && -n "$udid" ]]; then
    printf '%s\n' "$udid" > "$state_dir/udid.tmp"
    mv "$state_dir/udid.tmp" "$state_dir/udid"
    echo "Booting $udid"
    # Exit code 149 means the simulator is already booted.
    local boot_rc=0
    xcrun simctl boot "$udid" || boot_rc=$?
    if [[ "$boot_rc" -ne 0 && "$boot_rc" -ne 149 ]]; then
      rc="$boot_rc"
    else
      xcrun simctl bootstatus "$udid" -b || rc=$?
    fi
  elif [[ "$rc" -eq 0 ]]; then
    echo "No available iPhone simulator found" >&2
    rc=1
  fi
  printf '%s\n' "$rc" > "$state_dir/status.tmp"
  mv "$state_dir/status.tmp" "$state_dir/status"
}

case "$mode" in
  start)
    mkdir -p "$state_dir"
    rm -f "$state_dir/udid" "$state_dir/udid.tmp" "$state_dir/status" "$state_dir/status.tmp" "$state_dir/pid" "$state_dir/boot.log"
    nohup bash "$0" _worker "$state_dir" > "$state_dir/boot.log" 2>&1 </dev/null &
    printf '%s\n' "$!" > "$state_dir/pid"
    disown
    ;;
  _worker)
    boot_worker
    ;;
  wait)
    pid=""
    if [[ -f "$state_dir/pid" ]]; then
      pid="$(cat "$state_dir/pid")"
    fi
    deadline=$(( $(date +%s) + timeout_secs ))
    while [[ ! -f "$state_dir/status" ]]; do
      if [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
        break
      fi
      if [[ "$(date +%s)" -ge "$deadline" ]]; then
        echo "::error::iOS simulator did not boot within ${timeout_secs}s" >&2
        if [[ -n "$pid" ]]; then
          kill "$pid" 2>/dev/null || true
        fi
        if [[ -f "$state_dir/boot.log" ]]; then
          cat "$state_dir/boot.log"
        fi
        exit 124
      fi
      sleep 1
    done
    if [[ -f "$state_dir/boot.log" ]]; then
      cat "$state_dir/boot.log"
    fi
    if [[ ! -f "$state_dir/status" ]]; then
      echo "::error::iOS simulator boot helper exited without writing status" >&2
      exit 1
    fi
    rc="$(cat "$state_dir/status")"
    if [[ "$rc" -ne 0 ]]; then
      exit "$rc"
    fi
    udid="$(cat "$state_dir/udid")"
    if [[ -z "$udid" ]]; then
      echo "::error::iOS simulator UDID was empty" >&2
      exit 1
    fi
    if [[ -n "${GITHUB_ENV:-}" ]]; then
      echo "SIMULATOR=$udid" >> "$GITHUB_ENV"
    fi
    echo "SIMULATOR=$udid"
    ;;
  *)
    echo "Unknown mode: $mode" >&2
    exit 2
    ;;
esac
