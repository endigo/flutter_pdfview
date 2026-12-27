#!/usr/bin/env bash
# Runs the example's integration tests on the simulator named by $SIMULATOR.
# Run from the example with flutter test arguments, or supply IOS_TEST_APP.
set -uo pipefail

: "${SIMULATOR:?the UDID of a booted simulator}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
supervisor="$script_dir/run_with_timeout.py"
all_suites_file="integration_test/all_suites.dart"
if [[ ! -f "$all_suites_file" ]]; then
  all_suites_file="$script_dir/../packages/flutter_pdfview/example/integration_test/all_suites.dart"
fi

app="${IOS_TEST_APP:-}"
shard="${IOS_TEST_SHARD:-}"
engine="${IOS_TEST_ENGINE:-}"
for arg in "$@"; do
  case "$arg" in
    --dart-define=PDFVIEW_SHARD=*) shard="${arg#--dart-define=PDFVIEW_SHARD=}" ;;
  esac
done

limited() { python3 "$supervisor" --timeout "$1" --kill-after 30 -- "${@:2}"; }

tests_started() {
  grep -E '^([0-9]+:)+[0-9]+ \+[0-9]+' "$test_log" |
    grep -vE ': (loading .*|Some tests failed\.|No tests ran\.)$|: loading .* \[E\]$' >/dev/null
}

expected_suites_list() {
  if [[ -n "${IOS_EXPECTED_SUITES:-}" ]]; then
    printf '%s\n' "$IOS_EXPECTED_SUITES"
    return
  fi
  [[ -f "$all_suites_file" ]] || return 0
  awk -v shard="$shard" '
    /^[[:space:]]*\(name:[[:space:]]*'\''/ {
      name = $0
      sub(/^.*name:[[:space:]]*'\''/, "", name)
      sub(/'\''.*$/, "", name)

      bal = $0
      if (sub(/^.*balanced:[[:space:]]*'\''/, "", bal)) {
        sub(/'\''.*$/, "", bal)
      } else {
        bal = ""
      }

      rst = $0
      if (sub(/^.*rust:[[:space:]]*'\''/, "", rst)) {
        sub(/'\''.*$/, "", rst)
      } else {
        rst = ""
      }

      if (shard == "" || bal == shard || rst == shard) {
        print name
      }
    }
  ' "$all_suites_file"
}

# simctl can exit zero even if the app crashed. Require the complete report
# for a standalone launch as well as for flutter test's close-hang exception.
finished_suites() {
  local expected
  expected="$(expected_suites_list | paste -sd '|' -)"
  [[ -n "$expected" ]] || return 1

  awk -v expected="$expected" -v min_tests="${IOS_EXPECTED_MIN_TESTS:-0}" \
      -v app="$app" -v engine="$engine" -v shard="$shard" '
    BEGIN {
      n = split(expected, raw, "|")
      count = 0
      for (i = 1; i <= n; i++) {
        if (raw[i] != "") {
          count++
          suite_names[count] = raw[i]
          suite_index[raw[i]] = count
        }
      }
      if (count == 0) {
        exit 1
      }
      after = 0
      saw_timeout = 0
      failed = 0
      bad_after = 0
      saw_unable_to_terminate = 0
      saw_simctl_terminate = 0
      saw_final_teardown = 0
      last_desc = ""
      last_suite = ""
      active_suite = ""
      max_suite_idx = 0
      prev_total = 0
      pending_test = 0
      final_passed = 0
      final_skipped = 0
    }
    function parse_reporter(line,    rest, plus_str, tilde_str, minus_str, p, s, f, d) {
      if (line !~ /^([0-9]+:)+[0-9]+ \+[0-9]+/) {
        return 0
      }
      rest = line
      sub(/^([0-9]+:)+[0-9]+ \+/, "", rest)
      if (!match(rest, /^[0-9]+/)) {
        return 0
      }
      p = substr(rest, 1, RLENGTH) + 0
      rest = substr(rest, RLENGTH + 1)

      s = 0
      if (match(rest, /^ ~[0-9]+/)) {
        tilde_str = substr(rest, 3, RLENGTH - 2)
        s = tilde_str + 0
        rest = substr(rest, RLENGTH + 1)
      }

      f = 0
      if (match(rest, /^ -[0-9]+/)) {
        minus_str = substr(rest, 3, RLENGTH - 2)
        f = minus_str + 0
        rest = substr(rest, RLENGTH + 1)
      }

      if (substr(rest, 1, 2) != ": ") {
        return 0
      }
      d = substr(rest, 3)
      rep_p = p
      rep_s = s
      rep_f = f
      rep_d = d
      return 1
    }
    /--- command exceeded / {
      saw_timeout = 1
      after = 1
      next
    }
    after == 0 {
      if ($0 ~ /\[E\]|EXCEPTION CAUGHT BY|Some tests failed\.|No tests ran\.|Lost connection to device|Uncaught error:|Unhandled Exception:/) {
        failed = 1
      }
      if ($0 == "Integration binding passed: " engine && reporter_passed) {
        binding_passed = 1
      }
      if (!parse_reporter($0)) {
        next
      }
      if (rep_f > 0) {
        failed = 1
      }
      if (app != "") {
        # The standalone Flutter reporter counts successful hooks as passes.
        if (rep_p + rep_s != entries++) failed = 1
        if (rep_d == "All tests passed!") {
          reporter_passed = saw_final_teardown
          next
        }
        if (rep_d ~ /(^| )\((setUpAll|tearDownAll)\)$/) hooks++
      }
      if (rep_d ~ /^loading / || rep_d == "All tests passed!" || rep_d == "Some tests failed." || rep_d == "No tests ran.") {
        next
      }
      total = rep_p + rep_s
      if (total < prev_total) {
        failed = 1
      }
      if (active_suite != "" && total > prev_total) {
        suite_completed[active_suite] += (total - prev_total)
        pending_test = 0
      }
      if (rep_d == "(tearDownAll)") {
        saw_final_teardown = 1
        final_passed = rep_p
        final_skipped = rep_s
        last_desc = rep_d
        active_suite = ""
        prev_total = total
        next
      }
      # Any test or hook after top-level (tearDownAll) invalidates completion.
      if (saw_final_teardown) {
        saw_final_teardown = 0
      }
      last_desc = rep_d
      prev_total = total
      matched = ""
      matched_len = 0
      is_hook = 0
      for (i = 1; i <= count; i++) {
        sn = suite_names[i]
        sn_len = length(sn)
        if (rep_d == sn " (setUpAll)") {
          if (sn_len > matched_len) {
            matched = sn
            matched_len = sn_len
            is_hook = 1
          }
        } else if (rep_d == sn " (tearDownAll)") {
          if (sn_len > matched_len) {
            matched = sn
            matched_len = sn_len
            is_hook = 2
          }
        } else if (index(rep_d, sn " ") == 1 && sn_len > matched_len) {
          matched = sn
          matched_len = sn_len
          is_hook = 0
        }
      }
      if (matched != "") {
        if (is_hook == 1) {
          suite_setup[matched] = 1
        } else if (is_hook == 2) {
          suite_teardown[matched] = 1
        }
        idx = suite_index[matched]
        if (idx < max_suite_idx) {
          failed = 1
        } else {
          max_suite_idx = idx
        }
        if (is_hook == 0) {
          suite_ran[matched] = 1
          last_suite = matched
          active_suite = matched
          pending_test = 1
        } else {
          active_suite = ""
        }
      } else {
        active_suite = ""
      }
      next
    }
    after == 1 {
      if ($0 ~ /Unable to terminate /) {
        saw_unable_to_terminate = 1
      }
      if ($0 ~ /simctl terminate/) {
        saw_simctl_terminate = 1
      }
      if ($0 ~ /- did not complete \[E\]|EXCEPTION CAUGHT BY/) {
        bad_after = 1
      }
      if ($0 ~ /\[E\]/ && $0 !~ /: loading .* \[E\]$/) {
        bad_after = 1
      }
    }
    END {
      if (failed || bad_after) exit 1
      if (app != "") {
        if (saw_timeout || !binding_passed || !reporter_passed) exit 1
        tests = final_passed + final_skipped + 1 - hooks
        minimum = shard == "1/2" ? 67 : (shard == "2/2" ? 23 : 90)
        first_skips = engine == "rust" ? 4 : 6
        second_skips = engine == "rust" ? 1 : 0
        skips = (shard == "2/2" ? 0 : first_skips) + (shard == "1/2" ? 0 : second_skips)
        if (tests < minimum || final_skipped > skips) exit 1
      } else if (!saw_timeout || !saw_unable_to_terminate || !saw_simctl_terminate) {
        exit 1
      }
      if (!saw_final_teardown || last_desc != "(tearDownAll)") {
        exit 1
      }
      if (final_passed <= 0) {
        exit 1
      }
      final_total = final_passed + final_skipped
      if (pending_test != 0 || final_total < count || final_total < (min_tests + 0)) {
        exit 1
      }
      if (last_suite != suite_names[count]) {
        exit 1
      }
      for (i = 1; i <= count; i++) {
        sn = suite_names[i]
        if (!suite_ran[sn] || suite_completed[sn] < 1) {
          exit 1
        }
        if (suite_setup[sn] && !suite_teardown[sn]) {
          exit 1
        }
      }
      if (app != "") {
        print engine ": " tests - final_skipped " tests passed, " final_skipped " skipped, " count " suites"
      }
      exit 0
    }
  ' "$test_log"
}

test_log="$(mktemp)" || exit 1
trap 'rm -f "$test_log"' EXIT
# Compiling the whole app takes up to 8 minutes on a slow runner, and the tests take 7.
# Attempts after that reuse the build.
limit="${IOS_TEST_TIMEOUT:-1200}"
retry_limit="${IOS_TEST_RETRY_TIMEOUT:-780}"
command=(flutter test integration_test/all_suites.dart -d "$SIMULATOR" -r expanded "$@")
watchdog=(--ios-launch-log "$test_log")
if [[ -n "$app" ]]; then
  [[ "$engine" == rust || "$engine" == pdfkit ]] || exit 2
  [[ "$shard" == "" || "$shard" == 1/2 || "$shard" == 2/2 ]] || exit 2
  bundle="$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" || exit 1
  command=(xcrun simctl launch --console "$SIMULATOR" "$bundle" --enable-dart-profiling
    --disable-vm-service-publication --enable-checked-mode --verify-entry-points)
  watchdog+=(--ios-installed)
fi
for attempt in 1 2 3; do
  echo "=== iOS integration tests (attempt $attempt)"
  if [[ -n "$app" ]]; then
    limited 180 xcrun simctl install "$SIMULATOR" "$app" || exit 1
    data="$(limited 60 xcrun simctl get_app_container "$SIMULATOR" "$bundle" data)" || exit 1
    printf '%s' "$shard" > "$data/tmp/pdfview-shard" || exit 1
    echo "Launching $engine ${shard:-all}"
  fi
  : > "$test_log"
  rc=0
  python3 "$supervisor" --timeout "$limit" --kill-after 30 "${watchdog[@]}" -- \
    "${command[@]}" 2>&1 | tee "$test_log" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    if [[ -n "$app" ]] && ! finished_suites; then
      echo "::error::Missing or failed $engine integration results for ${shard:-all}"
      exit 1
    fi
    exit 0
  fi

  if [[ -z "$app" && "$rc" -eq 124 ]] && finished_suites; then
    echo "::warning::iOS tests: every expected suite finished without failures, but closing the app hung (simctl terminate); counting attempt $attempt as passed"
    exit 0
  fi

  retry=false
  if [[ -n "$app" ]]; then
    if [[ "$rc" -eq 124 ]] && ! tests_started &&
      grep -qF -- '--- no output for 120s after app install' "$test_log" &&
      ! grep -qE 'Uncaught error:|Unhandled Exception:|\[E\]|EXCEPTION CAUGHT BY' "$test_log"; then
      retry=true
    fi
  elif ! tests_started &&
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
  if [[ -n "$app" ]] || grep -qF 'Xcode build done' "$test_log"; then
    limit="$retry_limit"
  fi
done
