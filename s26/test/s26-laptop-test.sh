#!/usr/bin/env bash
# Runs on GitHub Actions runner after custom image is in place and AVD created.
set -u
SHOTS=$PWD/test-shots; mkdir -p "$SHOTS"
LOG=$SHOTS/verdict.txt; : > "$LOG"
export ANDROID_AVD_HOME=$HOME/.android/avd
EMU=$ANDROID_HOME/emulator/emulator
ADB=$ANDROID_HOME/platform-tools/adb

"$EMU" -avd s26 -no-window -no-audio -gpu swiftshader_indirect -no-snapshot -wipe-data -show-kernel -memory 4096 -cores 4 > "$SHOTS/emulator.log" 2>&1 &
EMU_PID=$!
timeout 180 "$ADB" wait-for-device || echo "wait-for-device TIMEOUT" >> "$LOG"
"$ADB" logcat -b main,system,crash -v threadtime > "$SHOTS/logcat-live.txt" 2>/dev/null &
LOGCAT_PID=$!
"$ADB" devices >> "$LOG" 2>&1 || true
tail -n 60 "$SHOTS/emulator.log" >> "$LOG" 2>/dev/null || true
for i in $(seq 1 60); do
  B=$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$B" = "1" ] && break; sleep 10
done
echo "boot_completed=$B after ~$((i*10))s" | tee -a "$LOG"
"$ADB" exec-out screencap -p > "$SHOTS/00-boot-attempt.png" 2>/dev/null || true
tail -n 80 "$SHOTS/emulator.log" >> "$LOG" 2>/dev/null || true
sleep 20
shot() { "$ADB" exec-out screencap -p > "$SHOTS/$1.png" 2>/dev/null; echo "shot $1" >> "$LOG"; }
shot 00-first-screen
if [ "$B" != "1" ]; then
  echo "BOOT FAILED - dumping diagnostics" >> "$LOG"
  "$ADB" shell getprop >> "$LOG" 2>&1 || true
  "$ADB" logcat -d -b main,system,crash -v threadtime > "$SHOTS/boot-logcat.txt" 2>/dev/null || true
  "$ADB" shell "ls /data/tombstones/ 2>/dev/null; cat /data/tombstones/tombstone_00 2>/dev/null | head -100" > "$SHOTS/tombstones.txt" 2>/dev/null || true
  kill $LOGCAT_PID 2>/dev/null || true
  "$ADB" shell dmesg > "$SHOTS/boot-dmesg.txt" 2>/dev/null || true
  tail -n 300 "$SHOTS/emulator.log" >> "$LOG" 2>/dev/null || true
  "$ADB" emu kill 2>/dev/null || kill $EMU_PID 2>/dev/null || true
  echo "TEST_DONE_BOOT_FAILED" >> "$LOG"
  cat "$LOG"; exit 0
fi
"$ADB" shell getenforce >> "$LOG" 2>&1 || true
"$ADB" shell "ls -Z /system/etc/classpaths/bootclasspath.pb /system/etc/classpaths/systemserverclasspath.pb /system/framework/samsung-framework.jar /product/media/bootanimation.zip" >> "$LOG" 2>&1 || true
"$ADB" shell "echo BOOTCLASSPATH=\$BOOTCLASSPATH" >> "$LOG" 2>&1 || true
"$ADB" shell settings put secure user_setup_complete 1
"$ADB" shell settings put global device_provisioned 1
"$ADB" shell settings put global enable_freeform_support 1
"$ADB" shell settings put global force_resizable_activities 1
"$ADB" shell cmd package set-home-activity com.sec.android.app.launcher/com.sec.android.app.launcher.activities.LauncherActivity 2>/dev/null || true
"$ADB" shell input keyevent 3; sleep 5; shot 01-home
"$ADB" shell input swipe 540 1800 540 600 300; sleep 3; shot 02-drawer
"$ADB" shell input keyevent 4
"$ADB" shell am start -a android.settings.DEVICE_INFO_SETTINGS >/dev/null 2>&1; sleep 4; shot 03-about
"$ADB" shell input keyevent 3

APPS="com.sec.android.gallery3d com.sec.android.app.myfiles com.samsung.android.app.contacts com.samsung.android.dialer com.sec.android.daemonapp com.samsung.android.app.sketchbook com.samsung.android.app.moments com.samsung.android.app.soundpicker com.samsung.android.app.smartcapture com.samsung.android.smartmirroring com.samsung.android.visionintelligence com.samsung.android.video com.sec.android.app.magnifier com.samsung.android.themestore com.sec.android.app.samsungapps com.sec.android.app.camera com.samsung.android.dynamiclock com.samsung.android.wallpaper.live com.google.android.apps.aiwallpapers com.samsung.android.callassistant com.samsung.android.app.interpreter com.samsung.android.app.vex.scanner com.samsung.videoscan com.samsung.android.app.paynow com.samsung.android.game.gametools com.samsung.android.bixby.agent com.sec.android.app.soundalive com.sec.hearingadjust com.samsung.android.app.clipboardedge com.samsung.android.privacydashboard"
if [ -f "$PWD/s26/assets/core-packages.txt" ]; then APPS="$APPS $(tr '\n' ' ' < "$PWD/s26/assets/core-packages.txt")"; fi
echo "APPS=$APPS" >> "$LOG"
n=10
for pkg in $APPS; do
  "$ADB" shell am force-stop "$pkg" 2>/dev/null
  "$ADB" logcat -c 2>/dev/null
  "$ADB" shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 6
  PID=$("$ADB" shell pidof "$pkg" 2>/dev/null | tr -d '\r')
  FATAL=$("$ADB" logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION" || true)
  shot "$(printf %02d $n)-$pkg"
  echo "APP $pkg pid=${PID:-none} fatal=$FATAL" >> "$LOG"
  "$ADB" logcat -d > "$SHOTS/$(printf %02d $n)-$pkg.logcat.txt" 2>/dev/null
  "$ADB" shell input keyevent 3; sleep 2
  n=$((n+1))
done

# Desktop windowing: launch two apps freeform
"$ADB" shell settings put global enable_freeform_support 1
"$ADB" shell am start --windowingMode 5 -n com.sec.android.gallery3d/com.sec.android.gallery3d.app.GalleryActivity >/dev/null 2>&1 || "$ADB" shell monkey -p com.sec.android.gallery3d -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 4
"$ADB" shell am start --windowingMode 5 -n com.sec.android.app.myfiles/com.sec.android.app.myfiles.common.ui.MainActivity >/dev/null 2>&1 || "$ADB" shell monkey -p com.sec.android.app.myfiles -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 4; shot 90-desktop-windows
# Takeover key verification: META_LEFT(117) drawer, APP_SWITCH(187) recents, HOME(3)
"$EMU" -help 2>&1 | grep -i "fullscreen" >> "$LOG" || echo "fullscreen flag NOT in emulator -help" >> "$LOG"
"$ADB" shell input keyevent 117; sleep 3; shot 91-key-meta-drawer
"$ADB" shell input keyevent 187; sleep 3; shot 92-key-recents
"$ADB" shell input keyevent 3; sleep 3; shot 93-key-home
"$ADB" shell getprop ro.product.model >> "$LOG"
"$ADB" shell getprop ro.build.fingerprint >> "$LOG"
"$ADB" emu kill 2>/dev/null || kill $EMU_PID 2>/dev/null || true
echo "TEST_DONE" >> "$LOG"
cat "$LOG"
