#!/usr/bin/env bash
# Runs the example's integration tests on the simulator named by $SIMULATOR.
# Run it from the example; arguments are passed on to `flutter test`.
set -uo pipefail

: "${SIMULATOR:?the UDID of a booted simulator}"
supervisor="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/run_with_timeout.py"
limited() { python3 "$supervisor" --timeout "$1" --kill-after 30 -- "${@:2}"; }

test_log="$(mktemp)" || exit 1
trap 'rm -f "$test_log"' EXIT
# The first attempt compiles the whole app, which takes up to 8 minutes on a
# slow runner. Later attempts reuse that build.
limit=900
for attempt in 1 2 3; do
  echo "=== iOS integration tests (attempt $attempt)"
  rc=0
  limited "$limit" flutter test integration_test/all_suites.dart -d "$SIMULATOR" \
    -r expanded "$@" 2>&1 | tee "$test_log" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    exit 0
  fi

  retry=false
  if [[ "$rc" -eq 124 ]]; then
    # The simulator can hang while the app starts or, with every test passed,
    # while it closes. Stopping the run fails the test it was in, so only
    # failures from before that count.
    if ! sed '/--- command exceeded /,$d' "$test_log" | grep -qF '[E]'; then
      retry=true
    fi
  elif ! grep -qF '(setUpAll)' "$test_log" &&
    grep -qE 'No tests ran\.|Connecting to the VM Service timed out|Failed to start Dart Development Service' "$test_log"; then
    retry=true
  fi
  if [[ "$attempt" -eq 3 || "$retry" == false ]]; then
    exit "$rc"
  fi

  echo "--- No test failed, but the run did not finish; rebooting the simulator"
  limited 60 xcrun simctl shutdown "$SIMULATOR" || true
  limited 60 xcrun simctl boot "$SIMULATOR" || true
  limited 300 xcrun simctl bootstatus "$SIMULATOR" -b > /dev/null || exit 1
  limit=480
done
