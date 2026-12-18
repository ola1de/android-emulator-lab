#!/usr/bin/env bash
set -u
APK="${1:-apks/NovaDesk-v0.4-debug.apk}"
PKG="${2:-com.novadesk.app}"
API="${3:-34}"
OUT="shots"
mkdir -p "$OUT"

adb wait-for-device
sleep 5
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true

echo "== install =="
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || true
cat "$OUT/install.txt"
INSTALLED=no
grep -q Success "$OUT/install.txt" && INSTALLED=yes

echo "== launch =="
adb logcat -c || true
adb shell am start -n "$PKG/.MainActivity" || adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 || true
sleep 6

shot() {
  local name="$1"
  adb exec-out screencap -p > "$OUT/$name" || adb shell screencap -p "/sdcard/$name" && adb pull "/sdcard/$name" "$OUT/$name" || true
  ls -lh "$OUT/$name" || true
}

shot 01-launch.png
sleep 1
adb shell input swipe 540 1800 540 700 400 || true
sleep 2
shot 02-after-scroll.png
adb shell input swipe 540 1800 540 700 400 || true
sleep 2
shot 03-after-scroll2.png
adb shell input keyevent 4 || true
sleep 2
shot 04-after-back.png

adb shell dumpsys activity activities > "$OUT/activity.txt" 2>&1 || true
adb shell uiautomator dump /sdcard/window_dump.xml >/dev/null 2>&1 || true
adb pull /sdcard/window_dump.xml "$OUT/window_dump.xml" >/dev/null 2>&1 || true
adb logcat -d > "$OUT/logcat.txt" 2>&1 || true

PID="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r' | awk '{print $1}')"
PID_ALIVE=no; [ -n "${PID:-}" ] && PID_ALIVE=yes
LAUNCHED=no; [ "$PID_ALIVE" = yes ] && LAUNCHED=yes
CRASH=no
if grep -E "FATAL EXCEPTION" -A 5 "$OUT/logcat.txt" 2>/dev/null | grep -q "$PKG"; then CRASH=yes; fi
if grep -q "Process $PKG.*has died" "$OUT/logcat.txt" 2>/dev/null; then CRASH=yes; fi

{
  echo "package: $PKG"
  echo "apk: $APK"
  echo "api_level_requested: $API"
  echo "installed: $INSTALLED"
  echo "launched: $LAUNCHED"
  echo "pid_alive: $PID_ALIVE"
  echo "pid: ${PID:-}"
  echo "crash_found: $CRASH"
  echo "device_sdk: $(adb shell getprop ro.build.version.sdk | tr -d '\r')"
  echo "device_release: $(adb shell getprop ro.build.version.release | tr -d '\r')"
  echo "device_model: $(adb shell getprop ro.product.model | tr -d '\r')"
  echo "device_fingerprint: $(adb shell getprop ro.build.fingerprint | tr -d '\r')"
} > "$OUT/summary.txt"
cat "$OUT/summary.txt"
ls -lh "$OUT"
