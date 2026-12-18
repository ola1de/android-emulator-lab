#!/usr/bin/env bash
set -u
APK="${1:-apks/NovaDesk-v0.6.1-debug.apk}"
PKG="${2:-com.novadesk.app}"
API="${3:-34}"
OUT="shots"
mkdir -p "$OUT"
TAPS="$OUT/taps.txt"
: > "$TAPS"

adb wait-for-device
sleep 20
# Animations off for deterministic captures (entrance anims settle instantly); waits below still applied
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true

echo "== install =="
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || true
cat "$OUT/install.txt"
INSTALLED=no
grep -q Success "$OUT/install.txt" && INSTALLED=yes

adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell pm grant "$PKG" android.permission.ANSWER_PHONE_CALLS >/dev/null 2>&1 || true
adb shell pm grant "$PKG" android.permission.READ_PHONE_STATE >/dev/null 2>&1 || true

# Reset the wedged Pixel Launcher before it can ANR over the app
adb shell am force-stop com.google.android.apps.nexuslauncher >/dev/null 2>&1 || true
adb shell pm clear com.google.android.apps.nexuslauncher >/dev/null 2>&1 || true
adb shell am force-stop com.android.launcher3 >/dev/null 2>&1 || true
sleep 3

echo "== launch =="
adb logcat -c || true
adb shell am start -n "$PKG/.MainActivity" || adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 || true
sleep 6

shot() {
  local name="$1"
  adb exec-out screencap -p > "$OUT/$name" || { adb shell screencap -p "/sdcard/$name" && adb pull "/sdcard/$name" "$OUT/$name"; } || true
  ls -lh "$OUT/$name" || true
}

dump_ui() {
  local name="$1"
  adb shell uiautomator dump /sdcard/window_dump.xml >/dev/null 2>&1 || true
  adb pull /sdcard/window_dump.xml "$OUT/$name" >/dev/null 2>&1 || true
}

tap_text() {
  local needle="$1" label="$2"
  adb shell uiautomator dump /sdcard/window_dump.xml >/dev/null 2>&1 || true
  adb pull /sdcard/window_dump.xml /tmp/window_dump.xml >/dev/null 2>&1 || true
  local coords
  coords="$(python3 - "$needle" <<'PY'
import re, sys
needle = sys.argv[1].lower()
try:
    xml = open('/tmp/window_dump.xml', encoding='utf-8', errors='ignore').read()
except Exception:
    print(''); sys.exit(0)
nodes = [m.group(0) for m in re.finditer(r'<node[^>]*>', xml)]
def find(exact):
    for node in nodes:
        tm = re.search(r'text="([^"]*)"', node)
        text = tm.group(1) if tm else ''
        dm = re.search(r'content-desc="([^"]*)"', node)
        desc = dm.group(1) if dm else ''
        hit = (text.lower() == needle or desc.lower() == needle) if exact else (needle in text.lower() or needle in desc.lower())
        if hit:
            bm = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node)
            if bm:
                x1,y1,x2,y2 = map(int, bm.groups())
                return f"{(x1+x2)//2} {(y1+y2)//2}"
    return ''
print(find(True) or find(False))
PY
)"
  if [ -n "$coords" ]; then
    echo "$label: tapped '$needle' at $coords" >> "$TAPS"
    adb shell input tap $coords || true
    return 0
  fi
  echo "$label: NOT FOUND '$needle' in UI dump" >> "$TAPS"
  return 1
}

dump_has() {
  adb shell uiautomator dump /sdcard/window_dump.xml >/dev/null 2>&1 || true
  adb pull /sdcard/window_dump.xml /tmp/window_dump.xml >/dev/null 2>&1 || true
  grep -q "$1" /tmp/window_dump.xml 2>/dev/null
}

dismiss_anr() {
  local i
  for i in 1 2 3 4 5; do
    adb shell uiautomator dump /sdcard/window_dump.xml >/dev/null 2>&1 || true
    adb pull /sdcard/window_dump.xml /tmp/window_dump.xml >/dev/null 2>&1 || true
    if grep -q "isn't responding" /tmp/window_dump.xml 2>/dev/null; then
      echo "ANR dialog present (attempt $i), dismissing" >> "$TAPS"
      tap_text "Close app" "anr-close" || tap_text "Wait" "anr-wait" || true
      sleep 6
    else
      return 0
    fi
  done
  echo "ANR dialog still present after retries" >> "$TAPS"
}

dismiss_anr
sleep 2
shot 01-launch.png
dump_ui dump-control.xml
sleep 1
adb shell input swipe 540 1800 540 700 400 || true
sleep 2
shot 02-after-scroll.png
adb shell input swipe 540 1800 540 700 400 || true
sleep 2
shot 03-after-scroll2.png

# Back to top of control panel
adb shell input swipe 540 700 540 1800 400 || true
sleep 1
adb shell input swipe 540 700 540 1800 400 || true
sleep 2

dismiss_anr
# --- Desktop shell preview (v0.6.1 crash-fix check) ---
DESKTOP_OK=0
tap_text "Desktop" "desktop-tile" && DESKTOP_OK=1
if [ "$DESKTOP_OK" = 0 ]; then
  echo "desktop: tap route failed, trying direct activity start" >> "$TAPS"
  adb shell am start -n "$PKG/.DesktopShellActivity" >> "$TAPS" 2>&1 && DESKTOP_OK=1
fi
DESKTOP_VISIBLE=no
if [ "$DESKTOP_OK" = 1 ]; then
  sleep 4
  # Dismiss Android first-run immersive "Viewing full screen" cling if present
  if tap_text "Got it" "immersive-gotit"; then sleep 2; fi
  # Rotate to landscape now the shell is open: desktop is a 1920x1080 surface;
  # portrait squeezes Tile/Alerts/Session off the taskbar. Shell handles orientation configChanges.
  adb shell settings put system accelerometer_rotation 0 || true
  adb shell settings put system user_rotation 1 || true
  sleep 3
  echo "rotated: landscape after desktop open" >> "$TAPS"
  if tap_text "Got it" "immersive-gotit-landscape"; then sleep 2; fi
  sleep 1
  shot 05-desktop.png
  dump_ui dump-desktop.xml
  if dump_has 'text="Tile"'; then DESKTOP_VISIBLE=yes; fi
  echo "desktop_visible_tile_button: $DESKTOP_VISIBLE" >> "$TAPS"
  DPID="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r' | awk '{print $1}')"
  echo "desktop_pid_after_launch: ${DPID:-none}" >> "$TAPS"
  adb shell dumpsys activity top > "$OUT/top-desktop.txt" 2>&1 || true

  # Start panel: taskbar Start button is labelled NovaDesk
  if tap_text "NovaDesk" "start-panel" || tap_text "Start" "start-panel-fallback"; then
    sleep 2
    shot 06-start-panel.png
    dump_ui dump-start.xml
    # close Start panel by toggling the Start button (Back would exit the shell)
    tap_text "NovaDesk" "start-panel-close" || true
    sleep 2
  fi
  if tap_text "Tile" "tile-menu"; then
    sleep 2
    shot 06b-tile-menu.png
    dump_ui dump-tile.xml
    adb shell input keyevent 4 || true
    sleep 2
  fi
  # Files window from the desktop itself (Files desktop icon / pinned F)
  if tap_text "Files" "desktop-files"; then
    sleep 3
    shot 07-files.png
    dump_ui dump-files.xml
    echo "files_mini_pip_visible: $(dump_has 'Mini (PiP)' && echo yes || echo no)" >> "$TAPS"
    FILES_DONE=1
  fi
fi

dismiss_anr
# --- Files fallback via control panel if desktop route missed it ---
if [ "${FILES_DONE:-0}" != 1 ]; then
  adb shell am force-stop "$PKG" || true
  sleep 1
  adb shell am start -n "$PKG/.MainActivity" >> "$TAPS" 2>&1 || true
  sleep 4
  tap_text "Files" "files-tile" || true
  sleep 3
  shot 07-files.png
  dump_ui dump-files.xml
  echo "files_mini_pip_visible: $(dump_has 'Mini (PiP)' && echo yes || echo no)" >> "$TAPS"
fi

adb shell input keyevent 4 || true
sleep 2
shot 08-after-back.png
adb shell settings put system user_rotation 0 || true
adb shell settings put system accelerometer_rotation 1 || true

adb shell dumpsys activity activities > "$OUT/activity.txt" 2>&1 || true
dump_ui window_dump.xml
adb logcat -d > "$OUT/logcat.txt" 2>&1 || true

PID="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r' | awk '{print $1}')"
PID_ALIVE=no; [ -n "${PID:-}" ] && PID_ALIVE=yes
LAUNCHED=no; [ "$PID_ALIVE" = yes ] && LAUNCHED=yes
CRASH=no
if grep -E "FATAL EXCEPTION" -A 8 "$OUT/logcat.txt" 2>/dev/null | grep -q "$PKG"; then CRASH=yes; fi
if grep -q "Process $PKG.*has died" "$OUT/logcat.txt" 2>/dev/null; then CRASH=yes; fi
DESKTOP_CRASH=no
if grep -E "FATAL EXCEPTION" -A 12 "$OUT/logcat.txt" 2>/dev/null | grep -q "DesktopShellActivity"; then DESKTOP_CRASH=yes; fi

{
  echo "package: $PKG"
  echo "apk: $APK"
  echo "api_level_requested: $API"
  echo "installed: $INSTALLED"
  echo "launched: $LAUNCHED"
  echo "pid_alive: $PID_ALIVE"
  echo "pid: ${PID:-}"
  echo "crash_found: $CRASH"
  echo "desktop_crash_found: $DESKTOP_CRASH"
  echo "desktop_visible: $DESKTOP_VISIBLE"
  echo "device_sdk: $(adb shell getprop ro.build.version.sdk | tr -d '\r')"
  echo "device_release: $(adb shell getprop ro.build.version.release | tr -d '\r')"
  echo "device_model: $(adb shell getprop ro.product.model | tr -d '\r')"
  echo "device_fingerprint: $(adb shell getprop ro.build.fingerprint | tr -d '\r')"
} > "$OUT/summary.txt"
cat "$OUT/summary.txt"
cat "$TAPS"
ls -lh "$OUT"
