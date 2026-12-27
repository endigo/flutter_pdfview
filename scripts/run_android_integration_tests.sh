#!/usr/bin/env bash
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if command -v timeout >/dev/null 2>&1; then
  limited() { timeout --kill-after=30 "$1" "${@:2}"; }
else
  limited() { python3 "$script_dir/run_with_timeout.py" --timeout "$1" --kill-after 30 -- "${@:2}"; }
fi

# Whether the reporter named anything but the loading of the suite.
tests_started() {
  grep -E '^([0-9]+:)+[0-9]+ \+[0-9]+' "$test_log" |
    grep -vE ': (loading .*|Some tests failed\.|No tests ran\.)$|: loading .* \[E\]$' >/dev/null
}

test_log="$(mktemp)" || exit 1
trap 'rm -f "$test_log"' EXIT
for attempt in 1 2 3; do
  echo "=== Android integration tests (attempt $attempt)"
  limited 30 adb wait-for-device || exit 1
  limited 30 adb logcat -c || true
  # All suites share one app launch and one DDS connection.
  rc=0
  limited 300 flutter test integration_test/all_suites.dart -r expanded "$@" 2>&1 |
    tee "$test_log" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    exit 0
  fi

  echo "--- engine log"
  limited 30 adb logcat -d -v brief -s FlutterPDFView:V AndroidRuntime:E flutter:W | tail -n 250

  retry=false
  if ! tests_started &&
    grep -qE 'Failed to start Dart Development Service|No tests ran\.|Connecting to the VM Service timed out|The VM Service is not available on the test device|Service connection disposed|VmServiceDisappearedException' "$test_log"; then
    retry=true
  elif [[ "$rc" -eq 124 ]] &&
    grep -qE '^([0-9]+:)+[0-9]+ \+0: password \(setUpAll\) - did not complete \[E\]$' "$test_log"; then
    retry=true
  fi
  if [[ "$attempt" -eq 3 || "$retry" == false ]]; then
    exit 1
  fi

  echo "--- Suite startup failed; resetting the app and adb forwards"
  limited 30 adb wait-for-device || exit 1
  limited 30 adb uninstall com.example.flutter_pdfview_example || true
  limited 30 adb forward --remove-all || true
  sleep 2
done
