#!/usr/bin/env bash
# Runs the example's integration tests on the simulator named by $SIMULATOR.
# Run it from the example; arguments are passed on to `flutter test`.
set -uo pipefail

: "${SIMULATOR:?the UDID of a booted simulator}"
supervisor="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/run_with_timeout.py"
limited() { python3 "$supervisor" --timeout "$1" --kill-after 30 -- "${@:2}"; }

tests_started() {
  grep -E '^([0-9]+:)+[0-9]+ \+[0-9]+' "$test_log" |
    grep -vE ': (loading .*|Some tests failed\.|No tests ran\.)$|: loading .* \[E\]$' >/dev/null
}

test_log="$(mktemp)" || exit 1
trap 'rm -f "$test_log"' EXIT
# Compiling the whole app takes up to 8 minutes on a slow runner, and the tests take 7.
# Attempts after that reuse the build.
limit="${IOS_TEST_TIMEOUT:-1200}"
retry_limit="${IOS_TEST_RETRY_TIMEOUT:-780}"
for attempt in 1 2 3; do
  echo "=== iOS integration tests (attempt $attempt)"
  rc=0
  limited "$limit" flutter test integration_test/all_suites.dart -d "$SIMULATOR" \
    -r expanded "$@" 2>&1 | tee "$test_log" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    exit 0
  fi

  retry=false
  if ! tests_started &&
    # Flutter gives Xcode a minute to list the build settings, and tries twice.
    grep -qE 'No Xcode build settings have been found|No tests ran\.|Connecting to the VM Service timed out|Failed to start Dart Development Service' "$test_log"; then
    retry=true
  elif [[ "$rc" -eq 124 ]] &&
    # The simulator can hang while the app starts or, with every test passed,
    # while it closes. Stopping the run fails the test it was in, so only
    # failures from before that count: a test marked [E], or the exception that
    # flutter_test prints before it. One awk, not a pipe: under pipefail a
    # reader that stops early would make a failed test look like none.
    awk '/--- command exceeded / { exit } /\[E\]|EXCEPTION CAUGHT BY/ { failed = 1; exit } END { exit failed }' "$test_log"; then
    retry=true
  fi
  if [[ "$attempt" -eq 3 || "$retry" == false ]]; then
    exit "$rc"
  fi

  echo "::warning::iOS tests: attempt $attempt did not finish, although no test failed; retrying on a rebooted simulator"
  limited 60 xcrun simctl shutdown "$SIMULATOR" || true
  # Fails unless the simulator did shut down, so the next attempt never gets the one that hung.
  limited 60 xcrun simctl boot "$SIMULATOR" || exit "$rc"
  limited 300 xcrun simctl bootstatus "$SIMULATOR" -b > /dev/null || exit "$rc"
  if grep -qF 'Xcode build done' "$test_log"; then
    limit="$retry_limit"
  fi
done
