#!/usr/bin/env bash
# Android emulator smoke test. Keep this as a separate Bash file so the
# emulator-runner action never splits a compound shell statement.
set -uo pipefail

API_LEVEL="${1:-unknown}"
PACKAGE="com.subarudrive.os"
ACTIVITY="$PACKAGE/.MainActivity"
LOG_DIR="$GITHUB_WORKSPACE/emulator-logs"
mkdir -p "$LOG_DIR"

echo "===== Android emulator validation (API $API_LEVEL) ====="
adb wait-for-device

BOOT_STATE=""
for attempt in $(seq 1 90); do
  BOOT_STATE="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
  if [ "$BOOT_STATE" = "1" ]; then break; fi
  sleep 2
done
if [ "$BOOT_STATE" != "1" ]; then
  echo "ERROR: Emulator did not finish booting."
  adb devices -l > "$LOG_DIR/api${API_LEVEL}-devices.txt" 2>&1 || true
  adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
  exit 1
fi

adb shell getprop > "$LOG_DIR/api${API_LEVEL}-getprop.txt" 2>&1 || true
ACTUAL_API="$(adb shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r')"
echo "Expected Android API: $API_LEVEL"
echo "Actual Android API:   $ACTUAL_API"
if [ "$ACTUAL_API" != "$API_LEVEL" ]; then
  echo "ERROR: Emulator booted Android API $ACTUAL_API, not the requested API $API_LEVEL."
  exit 6
fi
adb logcat -c

APK="$(find "$GITHUB_WORKSPACE/extracted" -type f -name 'app-debug.apk' -print -quit)"
if [ -z "$APK" ] || [ ! -s "$APK" ]; then
  echo "ERROR: Debug APK not found under $GITHUB_WORKSPACE/extracted"
  find "$GITHUB_WORKSPACE/extracted" -type f -name '*.apk' -print > "$LOG_DIR/api${API_LEVEL}-apk-search.txt" 2>&1 || true
  exit 2
fi

echo "Installing APK: $APK"
if ! adb install -r "$APK" > "$LOG_DIR/api${API_LEVEL}-install.txt" 2>&1; then
  cat "$LOG_DIR/api${API_LEVEL}-install.txt"
  adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
  echo "ERROR: APK installation failed."
  exit 3
fi
cat "$LOG_DIR/api${API_LEVEL}-install.txt"

# Package Manager can take a moment after streamed install to publish all
# activity resolver entries. Confirm the actual component before launching.
PACKAGE_READY=0
for attempt in $(seq 1 15); do
  if adb shell dumpsys package "$PACKAGE" 2>/dev/null | grep -Fq "$ACTIVITY"; then
    PACKAGE_READY=1
    break
  fi
  sleep 1
done
if [ "$PACKAGE_READY" -ne 1 ]; then
  echo "ERROR: Installed package does not expose $ACTIVITY."
  adb shell dumpsys package "$PACKAGE" > "$LOG_DIR/api${API_LEVEL}-package.txt" 2>&1 || true
  adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
  exit 4
fi

adb shell am force-stop "$PACKAGE" >/dev/null 2>&1 || true
LAUNCH_OK=0
for attempt in $(seq 1 5); do
  adb shell am start -W -n "$ACTIVITY" > "$LOG_DIR/api${API_LEVEL}-launch.txt" 2>&1 || true
  cat "$LOG_DIR/api${API_LEVEL}-launch.txt"
  if grep -Eq 'Status: ok|Starting: Intent' "$LOG_DIR/api${API_LEVEL}-launch.txt" && ! grep -q '^Error:' "$LOG_DIR/api${API_LEVEL}-launch.txt"; then
    LAUNCH_OK=1
    break
  fi
  sleep 2
done

# Give Activity.onCreate and first render time to complete, then verify process.
sleep 8
PID=""
for attempt in $(seq 1 10); do
  PID="$(adb shell pidof "$PACKAGE" 2>/dev/null | tr -d '\r')"
  if [ -n "$PID" ]; then break; fi
  sleep 1
done

adb shell dumpsys package "$PACKAGE" > "$LOG_DIR/api${API_LEVEL}-package.txt" 2>&1 || true
adb shell dumpsys activity activities > "$LOG_DIR/api${API_LEVEL}-activities.txt" 2>&1 || true
adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
adb exec-out screencap -p > "$LOG_DIR/api${API_LEVEL}-screen.png" 2>/dev/null || true
printf '%s\n' "$PID" > "$LOG_DIR/api${API_LEVEL}-process.txt"

if [ "$LAUNCH_OK" -ne 1 ] || [ -z "$PID" ]; then
  echo "ERROR: MainActivity failed to launch or app process did not remain alive."
  echo "----- launch output -----"
  cat "$LOG_DIR/api${API_LEVEL}-launch.txt" || true
  echo "----- app crash lines -----"
  grep -E -i 'FATAL EXCEPTION|AndroidRuntime|Fatal signal|Process: com\.subarudrive\.os|com\.subarudrive\.os.*(Exception|Error)' "$LOG_DIR/api${API_LEVEL}-logcat.txt" | tail -n 120 || true
  exit 5
fi

echo "PASS: $ACTIVITY launched and process $PID remained alive on API $API_LEVEL."
