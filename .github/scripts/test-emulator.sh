#!/usr/bin/env bash
# Run as one Bash process from android-emulator-runner's script input.
set -uo pipefail

API_LEVEL="${1:-unknown}"
LOG_DIR="$GITHUB_WORKSPACE/emulator-logs"
mkdir -p "$LOG_DIR"

echo "===== Android emulator validation (API $API_LEVEL) ====="
adb wait-for-device
for attempt in $(seq 1 60); do
  BOOT_STATE="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
  if [ "$BOOT_STATE" = "1" ]; then
    break
  fi
  sleep 2
done
if [ "${BOOT_STATE:-}" != "1" ]; then
  echo "ERROR: Android emulator did not report boot_completed=1."
  adb devices -l > "$LOG_DIR/api${API_LEVEL}-devices.txt" 2>&1
  adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
  exit 1
fi

adb shell getprop > "$LOG_DIR/api${API_LEVEL}-getprop.txt" 2>&1
adb shell pm list packages > "$LOG_DIR/api${API_LEVEL}-packages-before.txt" 2>&1

APK="$(find "$GITHUB_WORKSPACE/extracted" -type f -name 'app-debug.apk' -print -quit)"
if [ -z "$APK" ] || [ ! -s "$APK" ]; then
  echo "ERROR: Debug APK not found under $GITHUB_WORKSPACE/extracted"
  find "$GITHUB_WORKSPACE/extracted" -type f -name '*.apk' -print > "$LOG_DIR/api${API_LEVEL}-apk-search.txt" 2>&1
  exit 2
fi

echo "Installing APK: $APK"
adb logcat -c
adb install -r "$APK" > "$LOG_DIR/api${API_LEVEL}-install.txt" 2>&1
INSTALL_STATUS=$?
cat "$LOG_DIR/api${API_LEVEL}-install.txt"
if [ "$INSTALL_STATUS" -ne 0 ]; then
  echo "ERROR: APK installation failed (exit $INSTALL_STATUS)."
  adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
  exit "$INSTALL_STATUS"
fi

adb shell am force-stop com.subarudrive.os >/dev/null 2>&1 || true
adb shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p com.subarudrive.os > "$LOG_DIR/api${API_LEVEL}-launch.txt" 2>&1
START_STATUS=$?
cat "$LOG_DIR/api${API_LEVEL}-launch.txt"
sleep 12

adb shell pidof com.subarudrive.os > "$LOG_DIR/api${API_LEVEL}-process.txt" 2>&1
PID_STATUS=$?
adb shell dumpsys activity activities > "$LOG_DIR/api${API_LEVEL}-activities.txt" 2>&1 || true
adb shell dumpsys package com.subarudrive.os > "$LOG_DIR/api${API_LEVEL}-package.txt" 2>&1 || true
adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
adb exec-out screencap -p > "$LOG_DIR/api${API_LEVEL}-screen.png" 2>/dev/null || true

if [ "$START_STATUS" -ne 0 ] || [ "$PID_STATUS" -ne 0 ] || [ ! -s "$LOG_DIR/api${API_LEVEL}-process.txt" ]; then
  echo "ERROR: App did not remain running after launch."
  echo "Install status: $INSTALL_STATUS; launch status: $START_STATUS; process status: $PID_STATUS"
  grep -E -i 'FATAL EXCEPTION|AndroidRuntime|Fatal signal|Process: com\.subarudrive\.os|Exception' "$LOG_DIR/api${API_LEVEL}-logcat.txt" | tail -n 100 || true
  exit 1
fi

echo "PASS: APK installed and com.subarudrive.os remained running on API $API_LEVEL."
cat "$LOG_DIR/api${API_LEVEL}-process.txt"
