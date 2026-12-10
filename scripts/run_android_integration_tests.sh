#!/usr/bin/env bash
set -uo pipefail

test_log="$(mktemp)" || exit 1
trap 'rm -f "$test_log"' EXIT
for attempt in 1 2 3; do
  echo "=== Android integration tests (attempt $attempt)"
  timeout 30 adb wait-for-device || exit 1
  timeout 30 adb logcat -c || true
  # All suites share one app launch and one DDS connection.
  if timeout --kill-after=30 600 flutter test integration_test/android_suites.dart -r expanded "$@" 2>&1 |
    tee "$test_log"; then
    exit 0
  fi

  echo "--- engine log"
  timeout 30 adb logcat -d -v brief -s FlutterPDFView:V AndroidRuntime:E flutter:W | tail -n 250

  if [[ "$attempt" -eq 3 ]] || grep -qF '(setUpAll)' "$test_log" ||
    ! grep -qE 'Failed to start Dart Development Service|No tests ran\.|Connecting to the VM Service timed out|The VM Service is not available on the test device|Failed to load .*Service connection disposed' "$test_log"; then
    exit 1
  fi

  echo "--- Flutter failed to attach; resetting the app and adb forwards"
  timeout 30 adb wait-for-device || exit 1
  timeout 30 adb uninstall com.example.flutter_pdfview_example || true
  timeout 30 adb forward --remove-all || true
  sleep 2
done
