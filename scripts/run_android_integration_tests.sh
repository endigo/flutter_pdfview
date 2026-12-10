#!/usr/bin/env bash
set -uo pipefail

test_log="$(mktemp)" || exit 1
trap 'rm -f "$test_log"' EXIT
fail=0
for test_file in integration_test/*_test.dart; do
  for attempt in 1 2; do
    echo "=== $test_file (attempt $attempt)"
    timeout 30 adb wait-for-device || exit 1
    timeout 30 adb logcat -c || true
    # Connect directly to the VM Service to avoid DDS startup failures.
    rc=0
    timeout 900 flutter test "$test_file" --no-dds -r expanded "$@" 2>&1 |
      tee "$test_log" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
      break
    fi
    if [[ "$attempt" -eq 1 ]] &&
      grep -qE 'No tests ran\.|Connecting to the VM Service timed out|The VM Service is not available on the test device' "$test_log"; then
      echo "--- $test_file failed to attach; resetting adb forwards and retrying"
      timeout 30 adb forward --remove-all || true
      continue
    fi
    fail=1
    echo "--- engine log for $test_file"
    timeout 30 adb logcat -d -v brief -s FlutterPDFView:V AndroidRuntime:E | tail -n 250
    break
  done
done
exit "$fail"
