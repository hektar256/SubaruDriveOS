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

# Grant runtime permissions in the emulator so first-run system dialogs do not
# cover the dashboard and the GPS feature can actually be exercised.
for permission in \
  android.permission.ACCESS_FINE_LOCATION \
  android.permission.ACCESS_COARSE_LOCATION \
  android.permission.BLUETOOTH \
  android.permission.BLUETOOTH_ADMIN \
  android.permission.BLUETOOTH_SCAN \
  android.permission.BLUETOOTH_CONNECT \
  android.permission.BLUETOOTH_ADVERTISE; do
  adb shell pm grant "$PACKAGE" "$permission" >/dev/null 2>&1 || true
done
adb shell settings put secure location_mode 3 >/dev/null 2>&1 || true
adb shell settings put secure immersive_mode_confirmations confirmed >/dev/null 2>&1 || true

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

# Exercise GPS with two simulated fixes roughly 220 metres apart. This is
# a functional probe, not just an activity-start smoke test.
sleep 4
echo "Injecting first simulated GPS fix (Kampala)"
adb emu geo fix 32.5825 0.3476 0 8 0 > "$LOG_DIR/api${API_LEVEL}-gps-fix-1.txt" 2>&1 || true
sleep 4
echo "Injecting second simulated GPS fix (Kampala, approx. 220m away)"
adb emu geo fix 32.5845 0.3476 0 8 12 > "$LOG_DIR/api${API_LEVEL}-gps-fix-2.txt" 2>&1 || true
sleep 10

# Exercise the dark app drawer and clock-format selector.
SCREEN_SIZE="$(adb shell wm size 2>/dev/null | awk -F": " '/Physical size/ {print $2; exit}')"
SCREEN_W="${SCREEN_SIZE%x*}"
SCREEN_H="${SCREEN_SIZE#*x}"
if [[ "$SCREEN_W" =~ ^[0-9]+$ && "$SCREEN_H" =~ ^[0-9]+$ ]]; then
  # The app is forced to landscape. wm size can still report portrait-natural
  # dimensions, while screenshots/input coordinates use the rotated display.
  # Match the active landscape display before applying DashboardView's transform.
  if [ "$SCREEN_W" -lt "$SCREEN_H" ]; then
    SWAP="$SCREEN_W"; SCREEN_W="$SCREEN_H"; SCREEN_H="$SWAP"
  fi
  # Map taps through DashboardView's centered 1600x900 canvas transform.
  # Fixed percentages miss the controls on portrait emulators.
  read -r DRAWER_X TAP_Y CLOCK_X CLOCK_Y < <(python3 - "$SCREEN_W" "$SCREEN_H" <<'PY'
import sys
w, h = map(int, sys.argv[1:3])
scale = min(w / 1600.0, h / 900.0)
dx = (w - 1600.0 * scale) / 2.0
dy = (h - 900.0 * scale) / 2.0
print(round(dx + 713 * scale), round(dy + 832 * scale),
      round(dx + 220 * scale), round(dy + 190 * scale))
PY
)
  echo "Mapped app drawer tap: $DRAWER_X,$TAP_Y; clock tap: $CLOCK_X,$CLOCK_Y"
  adb shell input tap "$DRAWER_X" "$TAP_Y"
  sleep 2
  adb exec-out screencap -p > "$LOG_DIR/api${API_LEVEL}-drawer.png" 2>/dev/null || true
  if command -v tesseract >/dev/null 2>&1; then
    tesseract "$LOG_DIR/api${API_LEVEL}-drawer.png" "$LOG_DIR/api${API_LEVEL}-drawer-ocr" 2>/dev/null || true
    grep -Eiq 'ALL APPS' "$LOG_DIR/api${API_LEVEL}-drawer-ocr.txt" || { echo "ERROR: App drawer did not render on API $API_LEVEL"; exit 8; }
    grep -Eiq 'Search installed apps' "$LOG_DIR/api${API_LEVEL}-drawer-ocr.txt" || { echo "ERROR: App drawer search missing on API $API_LEVEL"; exit 8; }
  fi
  adb shell input keyevent 4
  sleep 1
  adb shell input tap "$CLOCK_X" "$CLOCK_Y"
  sleep 1
  adb exec-out screencap -p > "$LOG_DIR/api${API_LEVEL}-clock.png" 2>/dev/null || true
  # Validate the dialog through Android's accessibility hierarchy. OCR can
  # miss the centered dialog text on landscape screenshots even when visible.
  adb shell uiautomator dump /sdcard/clock-window.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/clock-window.xml > "$LOG_DIR/api${API_LEVEL}-clock-ui.xml" 2>&1 || true
  grep -Eiq 'Clock format' "$LOG_DIR/api${API_LEVEL}-clock-ui.xml" || { echo "ERROR: Clock dialog did not open on API $API_LEVEL"; exit 9; }
  grep -Eiq '12-hour' "$LOG_DIR/api${API_LEVEL}-clock-ui.xml" || { echo "ERROR: 12-hour option missing on API $API_LEVEL"; exit 9; }
  grep -Eiq '24-hour' "$LOG_DIR/api${API_LEVEL}-clock-ui.xml" || { echo "ERROR: 24-hour option missing on API $API_LEVEL"; exit 9; }
  adb shell input keyevent 4
  sleep 1
fi

# Save evidence for GPS, trip-meter and dashboard review.
adb shell dumpsys location > "$LOG_DIR/api${API_LEVEL}-location.txt" 2>&1 || true
if ! grep -Fq "$PACKAGE" "$LOG_DIR/api${API_LEVEL}-location.txt"; then
  echo "ERROR: App did not register a location listener on API $API_LEVEL."
  adb logcat -d -v threadtime | grep -F "MySubaruGPS" | tail -n 80 || true
  exit 10
fi
adb shell uiautomator dump /sdcard/window.xml >/dev/null 2>&1 || true
adb shell cat /sdcard/window.xml > "$LOG_DIR/api${API_LEVEL}-ui.xml" 2>&1 || true
adb exec-out screencap -p > "$LOG_DIR/api${API_LEVEL}-screen.png" 2>/dev/null || true
if command -v tesseract >/dev/null 2>&1; then
  tesseract "$LOG_DIR/api${API_LEVEL}-screen.png" "$LOG_DIR/api${API_LEVEL}-screen-ocr" 2>/dev/null || true
fi

# Give Activity.onCreate and first render time to complete, then verify process.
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

# Confirm the app can be force-stopped and launched again without crashing.
# Android versions differ in dumpsys activity's resumed-activity field name;
# never treat a missing legacy mResumedActivity label as an app crash.
adb wait-for-device
adb shell am force-stop "$PACKAGE" >/dev/null 2>&1 || true
sleep 2
RELAUNCH_OK=0
for attempt in $(seq 1 5); do
  adb wait-for-device
  adb shell am start -W -n "$ACTIVITY" > "$LOG_DIR/api${API_LEVEL}-relaunch.txt" 2>&1 || true
  cat "$LOG_DIR/api${API_LEVEL}-relaunch.txt"
  sleep 3
  RELAUNCH_PID="$(adb shell pidof "$PACKAGE" 2>/dev/null | tr -d '\r' || true)"
  ACTIVITY_DUMP="$(adb shell dumpsys activity activities 2>/dev/null || true)"
  WINDOW_DUMP="$(adb shell dumpsys window windows 2>/dev/null || true)"
  printf '%s\n' "$RELAUNCH_PID" > "$LOG_DIR/api${API_LEVEL}-relaunch-process.txt"
  printf '%s\n' "$ACTIVITY_DUMP" > "$LOG_DIR/api${API_LEVEL}-relaunch-activities.txt"
  printf '%s\n' "$WINDOW_DUMP" > "$LOG_DIR/api${API_LEVEL}-relaunch-windows.txt"
  if [ -n "$RELAUNCH_PID" ] && {
      echo "$ACTIVITY_DUMP" | grep -Fq "$PACKAGE" || echo "$WINDOW_DUMP" | grep -Fq "$PACKAGE";
    }; then
    RELAUNCH_OK=1
    break
  fi
  sleep 2
done
if [ "$RELAUNCH_OK" -ne 1 ]; then
  echo "ERROR: App process/activity was not confirmed after force-stop and relaunch on API $API_LEVEL."
  echo "Relaunch PID: ${RELAUNCH_PID:-<none>}"
  echo "Activity dump matches:"
  grep -F "$PACKAGE" "$LOG_DIR/api${API_LEVEL}-relaunch-activities.txt" | tail -n 10 || true
  echo "Window dump matches:"
  grep -F "$PACKAGE" "$LOG_DIR/api${API_LEVEL}-relaunch-windows.txt" | tail -n 10 || true
  adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
  exit 7
fi
adb logcat -d -v threadtime > "$LOG_DIR/api${API_LEVEL}-logcat.txt" 2>&1 || true
echo "PASS: App survived force-stop and relaunch on API $API_LEVEL."

if [ -s "$LOG_DIR/api${API_LEVEL}-screen-ocr.txt" ]; then
  echo "----- Dashboard OCR after simulated GPS movement -----"
  cat "$LOG_DIR/api${API_LEVEL}-screen-ocr.txt"
fi
