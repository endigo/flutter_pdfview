#!/usr/bin/env bash
# Boots an Android x86_64 emulator while pre-building the integration test APK,
# then runs the integration test suite against it and shuts the emulator down.
# Run it from packages/flutter_pdfview/example; arguments are passed on to both
# `flutter build apk` and `scripts/run_android_integration_tests.sh`.
set -euo pipefail

: "${EMULATOR_API:?Android API level (e.g. 28 or 35)}"
target="${EMULATOR_TARGET:-google_apis}"
arch="${EMULATOR_ARCH:-x86_64}"
port="${EMULATOR_PORT:-5554}"
boot_timeout="${EMULATOR_BOOT_TIMEOUT:-600}"
avd_name="${EMULATOR_AVD_NAME:-test}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

sdk_root="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
: "${sdk_root:?ANDROID_HOME must be set}"

# The test script calls adb by name.
export PATH="$sdk_root/platform-tools:$PATH"
adb_bin="adb"
emulator_bin="$sdk_root/emulator/emulator"
[[ -x "$emulator_bin" ]] || emulator_bin="emulator"
avdmanager_bin="$sdk_root/cmdline-tools/latest/bin/avdmanager"
[[ -x "$avdmanager_bin" ]] || avdmanager_bin="avdmanager"

package="system-images;android-${EMULATOR_API};${target};${arch}"
serial="emulator-${port}"
emu_log="$(mktemp)"
emu_pid=""

if command -v timeout >/dev/null 2>&1; then
  run_limited() { timeout "$1" "${@:2}"; }
else
  run_limited() { python3 "$script_dir/run_with_timeout.py" --timeout "$1" --kill-after 5 -- "${@:2}"; }
fi

pid_alive() {
  local state
  state="$(ps -o stat= -p "$1" 2>/dev/null | tr -d '[:space:]')" || return 1
  [[ -n "$state" && "${state:0:1}" != "Z" ]]
}

check_emulator() {
  if ! pid_alive "$emu_pid"; then
    echo "::error::Android emulator exited before finishing boot" >&2
    cat "$emu_log" >&2
    exit 1
  fi
}

cleanup() {
  local exit_code=$?
  if [[ -n "$emu_pid" ]]; then
    if pid_alive "$emu_pid"; then
      run_limited 15 "$adb_bin" -s "$serial" emu kill >/dev/null 2>&1 || true
      for _ in $(seq 1 20); do
        pid_alive "$emu_pid" || break
        sleep 1
      done
      if pid_alive "$emu_pid"; then
        kill -9 "$emu_pid" 2>/dev/null || true
      fi
    fi
    wait "$emu_pid" 2>/dev/null || true
  fi
  rm -f "$emu_log"
  exit "$exit_code"
}
trap cleanup EXIT

echo "=== Creating AVD $avd_name ($package)"
# With XDG_CONFIG_HOME set, avdmanager and the emulator disagree on the default.
export ANDROID_AVD_HOME="${ANDROID_AVD_HOME:-$HOME/.android/avd}"
mkdir -p "$ANDROID_AVD_HOME"
"$avdmanager_bin" create avd --force -n "$avd_name" --package "$package" <<< "no"
avd_config="$ANDROID_AVD_HOME/${avd_name}.avd/config.ini"
if [[ ! -f "$ANDROID_AVD_HOME/$avd_name.ini" || ! -f "$avd_config" ]]; then
  echo "::error::avdmanager did not create $avd_name in $ANDROID_AVD_HOME" >&2
  exit 1
fi
awk '!/^hw\.cpu\.ncore[[:space:]]*=/; END { print "hw.cpu.ncore=2" }' "$avd_config" > "$avd_config.tmp"
mv "$avd_config.tmp" "$avd_config"

echo "=== Starting Android emulator on $serial"
run_limited 15 "$adb_bin" start-server >/dev/null 2>&1 || true
"$emulator_bin" -port "$port" -avd "$avd_name" \
  -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim \
  -camera-back none -no-snapshot-save >"$emu_log" 2>&1 &
emu_pid=$!
# Give the launcher a chance to reject the AVD before starting Gradle.
sleep 1
check_emulator

echo "=== Pre-building integration test APK while emulator boots"
flutter build apk --debug --target-platform android-x64 \
  -t integration_test/all_suites.dart "$@"

echo "=== Waiting for $serial to finish booting"
deadline=$(( $(date +%s) + boot_timeout ))
booted=""
while [[ "$booted" != "1" ]]; do
  check_emulator
  if [[ "$(date +%s)" -ge "$deadline" ]]; then
    echo "::error::Android emulator did not boot within ${boot_timeout}s" >&2
    cat "$emu_log" >&2
    exit 124
  fi
  booted="$(run_limited 10 "$adb_bin" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n' || true)"
  if [[ "$booted" != "1" ]]; then
    sleep 2
  fi
done
echo "Emulator $serial booted."

"$adb_bin" -s "$serial" shell input keyevent 82 || true
"$adb_bin" -s "$serial" shell settings put global window_animation_scale 0.0
"$adb_bin" -s "$serial" shell settings put global transition_animation_scale 0.0
"$adb_bin" -s "$serial" shell settings put global animator_duration_scale 0.0

export ANDROID_SERIAL="$serial"
bash "$script_dir/run_android_integration_tests.sh" "$@"
