#!/usr/bin/env bash
set -euo pipefail

APK="$(find "$GITHUB_WORKSPACE/extracted" -type f -path "*/app/build/outputs/apk/debug/app-debug.apk" -print -quit)"
if [[ -z "$APK" || ! -s "$APK" ]]; then
  echo "Built APK not found under $GITHUB_WORKSPACE/extracted"
  find "$GITHUB_WORKSPACE/extracted" -path "*/build/outputs/apk/*" -type f -print || true
  exit 1
fi

echo "Installing APK: $APK"
mkdir -p "$GITHUB_WORKSPACE/emulator-diagnostics"
trap 'adb logcat -d > "$GITHUB_WORKSPACE/emulator-diagnostics/logcat.txt" 2>/dev/null || true; adb shell dumpsys activity activities > "$GITHUB_WORKSPACE/emulator-diagnostics/activities.txt" 2>/dev/null || true; adb devices -l > "$GITHUB_WORKSPACE/emulator-diagnostics/devices.txt" 2>/dev/null || true' EXIT

timeout 180 adb wait-for-device
for attempt in $(seq 1 90); do
  boot="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
  if [[ "$boot" == "1" ]]; then break; fi
  sleep 2
done
[[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" == "1" ]] || { echo "Emulator did not finish booting"; exit 1; }

adb install -r "$APK"
adb logcat -c
adb shell monkey -p com.subarudrive.os 1
sleep 12
if ! adb shell pidof com.subarudrive.os; then
  echo "Launcher process is not running after startup."
  exit 1
fi
if adb logcat -d | grep -E 'FATAL EXCEPTION|Process: com\.subarudrive\.os'; then
  echo "Launcher crashed during startup."
  exit 1
fi
echo "Launcher remained running after startup."
