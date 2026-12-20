#!/usr/bin/env bash
# Tab S12 Ultra laptop test: boot desktop AVD (1920x1080), screenshot pass,
# then tablet AVD (2560x1600) home shot. Runs on GitHub Actions runner.
set -u
SHOTS=$PWD/test-shots; mkdir -p "$SHOTS"
LOG=$SHOTS/verdict.txt; : > "$LOG"
export ANDROID_AVD_HOME=$HOME/.android/avd
EMU=$ANDROID_HOME/emulator/emulator
ADB=$ANDROID_HOME/platform-tools/adb

boot_avd() { # avd logprefix
  "$EMU" -avd "$1" -no-window -no-audio -gpu swiftshader_indirect -no-snapshot -wipe-data -show-kernel -memory 4096 -cores 4 > "$SHOTS/$2-emulator.log" 2>&1 &
  EMU_PID=$!
  timeout 120 "$ADB" wait-for-device || echo "wait-for-device TIMEOUT ($1)" >> "$LOG"
  "$ADB" logcat -b main,system,crash -v threadtime > "$SHOTS/$2-logcat-live.txt" 2>/dev/null &
  LOGCAT_PID=$!
  B=""
  for i in $(seq 1 90); do
    if ! kill -0 $EMU_PID 2>/dev/null; then echo "emulator process died ($1)" >> "$LOG"; break; fi
    B=$(timeout 10 "$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    [ "$B" = "1" ] && break; sleep 10
  done
  echo "boot_completed=$B ($1) after ~$((i*10))s" | tee -a "$LOG"
}
shot() { "$ADB" exec-out screencap -p > "$SHOTS/$1.png" 2>/dev/null; echo "shot $1" >> "$LOG"; }
dismiss_anr() {
  # Tap "Wait" on ANR dialogs and "Close app" on crash dialogs via
  # uiautomator bounds; harmless if none. Crash dialogs otherwise pollute
  # every later screenshot (run49).
  "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || return 0
  for label in Wait "Close app"; do
    XY=$("$ADB" shell cat /sdcard/ui.xml 2>/dev/null | tr '>' '\n' | grep -i "text=\"$label\"" | grep -o 'bounds="\[[0-9]*,[0-9]*\]\[[0-9]*,[0-9]*\]"' | head -1 | grep -o '[0-9]*' | tr '\n' ' ')
    set -- $XY
    if [ $# -eq 4 ]; then
      "$ADB" shell input tap $(( ($1+$3)/2 )) $(( ($2+$4)/2 )) >/dev/null 2>&1
      echo "dialog '$label' tapped" >> "$LOG"; sleep 3
      "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || return 0
    fi
  done
}
tap_text() { # exact visible text; taps its centre; returns 0 if tapped
  local txt=$1
  "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || return 1
  XY=$("$ADB" shell cat /sdcard/ui.xml 2>/dev/null | tr '>' '\n' | grep -F "text=\"$txt\"" | grep -o 'bounds="\[[0-9]*,[0-9]*\]\[[0-9]*,[0-9]*\]"' | head -1 | grep -o '[0-9]*' | tr '\n' ' ')
  set -- $XY
  if [ $# -eq 4 ]; then
    "$ADB" shell input tap $(( ($1+$3)/2 )) $(( ($2+$4)/2 )) >/dev/null 2>&1
    echo "tap_text '$txt' ok" >> "$LOG"; return 0
  fi
  echo "tap_text '$txt' NOT FOUND" >> "$LOG"; return 1
}
seed_wallpaper() {
  "$ADB" push s26/assets/media/wallpapers/default_wallpaper.png /sdcard/default_wallpaper.png >/dev/null 2>&1 || "$ADB" push assets/media/wallpapers/default_wallpaper.png /sdcard/default_wallpaper.png >/dev/null 2>&1 || true
  "$ADB" root >/dev/null 2>&1; sleep 2
  "$ADB" shell "cp /sdcard/default_wallpaper.png /data/system/users/0/wallpaper && chmod 600 /data/system/users/0/wallpaper" >> "$LOG" 2>&1 || true
  "$ADB" shell stop; sleep 3; "$ADB" shell start; sleep 25
  echo "wallpaper seeded + framework restarted" >> "$LOG"
}
provision() {
  "$ADB" shell settings put secure user_setup_complete 1
  "$ADB" shell settings put global device_provisioned 1
  "$ADB" shell settings put global enable_freeform_support 1
  "$ADB" shell settings put global force_resizable_activities 1
  "$ADB" shell settings put system screen_off_timeout 1800000
  "$ADB" shell svc power stayon true 2>/dev/null || true
  "$ADB" shell settings put secure lockscreen.disabled 1 2>/dev/null || true
  "$ADB" shell cmd locksettings set-disabled true 2>/dev/null || true
  # Setup wizard grabs HOME on first boot and blocks the launcher (run51).
  "$ADB" shell pm disable com.sec.android.app.SecSetupWizard >/dev/null 2>&1 || true
  "$ADB" shell pm disable-user --user 0 com.google.android.apps.wellbeing >/dev/null 2>&1 || true
  "$ADB" shell pm disable com.google.android.apps.wellbeing >/dev/null 2>&1 || true
  for perm in android.permission.BLUETOOTH_CONNECT android.permission.BLUETOOTH_SCAN android.permission.ACCESS_FINE_LOCATION android.permission.ACCESS_COARSE_LOCATION android.permission.NEARBY_WIFI_DEVICES android.permission.POST_NOTIFICATIONS android.permission.READ_PHONE_STATE android.permission.CALL_PHONE android.permission.READ_CONTACTS android.permission.CAMERA android.permission.RECORD_AUDIO; do
    "$ADB" shell pm grant com.android.settings "$perm" >/dev/null 2>&1 || true
  done
  "$ADB" shell cmd package set-home-activity com.sec.android.app.launcher/com.sec.android.app.launcher.activities.LauncherActivity >> "$LOG" 2>&1 || true
  "$ADB" shell cmd role add-role-holder android.app.role.HOME com.sec.android.app.launcher 0 >> "$LOG" 2>&1 || true
  echo "HOME resolves to:" >> "$LOG"
  "$ADB" shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME >> "$LOG" 2>&1 || true
}
wake() {
  # Wake + dismiss keyguard. Run51 shots after 01-home were black: the
  # framework restart in seed_wallpaper left the display off and HOME
  # keyevents do not wake it. Run52 lockscreen survived one swipe.
  "$ADB" shell input keyevent 224 2>/dev/null || true
  sleep 1
  "$ADB" shell wm dismiss-keyguard 2>/dev/null || true
  "$ADB" shell input swipe 960 1050 960 150 250 2>/dev/null || true
  sleep 1
  "$ADB" shell input swipe 960 1050 960 150 250 2>/dev/null || true
  "$ADB" shell input keyevent 82 2>/dev/null || true
  sleep 2
}

boot_avd tab tab
"$ADB" exec-out screencap -p > "$SHOTS/00-boot-attempt.png" 2>/dev/null || true
sleep 20
shot 00-first-screen
if [ "$B" != "1" ]; then
  echo "BOOT FAILED - dumping diagnostics" >> "$LOG"
  timeout 15 "$ADB" shell getprop >> "$LOG" 2>&1 || true
  timeout 20 "$ADB" logcat -d -b main,system,crash -v threadtime > "$SHOTS/boot-logcat.txt" 2>/dev/null || true
  timeout 15 "$ADB" shell "ls /data/tombstones/ 2>/dev/null; cat /data/tombstones/tombstone_00 2>/dev/null | head -100" > "$SHOTS/tombstones.txt" 2>/dev/null || true
  kill $LOGCAT_PID 2>/dev/null || true
  timeout 10 "$ADB" emu kill 2>/dev/null || kill $EMU_PID 2>/dev/null || true
  echo "TEST_DONE_BOOT_FAILED" >> "$LOG"
  cat "$LOG"; exit 0
fi
"$ADB" shell getenforce >> "$LOG" 2>&1 || true
provision
wake
sleep 45
dismiss_anr
wake
"$ADB" shell input keyevent 3; sleep 5; shot 01-home
seed_wallpaper
provision
wake
sleep 30
dismiss_anr
wake
"$ADB" shell input keyevent 3; sleep 5; shot 01b-home-wallpaper
sleep 20
wake
"$ADB" shell input keyevent 3; sleep 8; shot 01c-home-late
echo "HOME top (late): $("$ADB" shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity)" >> "$LOG"
"$ADB" shell input swipe 960 900 960 200 300; sleep 3; shot 02-drawer
"$ADB" shell input keyevent 4
"$ADB" shell am start -a android.settings.DEVICE_INFO_SETTINGS >/dev/null 2>&1; sleep 4; shot 03-about
"$ADB" shell input keyevent 3

# --- Settings pass (user request 19 Dec 19:04 WAT): Settings main, About
# tablet, Software information. Label Samsung vs AOSP honestly by codePath.
SETPATH=$("$ADB" shell pm path com.android.settings 2>/dev/null | tr -d '\r' | head -1)
SETCODE=$("$ADB" shell dumpsys package com.android.settings 2>/dev/null | grep -m1 'codePath=' | tr -d '\r')
echo "SETTINGS pm_path=$SETPATH $SETCODE" >> "$LOG"
case "$SETCODE" in
  *SettingsGoogle*) echo "SETTINGS_FLAVOUR=AOSP-Google stock (Samsung SecSettings not live yet)" >> "$LOG";;
  *product*) echo "SETTINGS_FLAVOUR=SAMSUNG grafted SecSettings" >> "$LOG";;
  *) echo "SETTINGS_FLAVOUR=unknown" >> "$LOG";;
esac
for dpkg in com.sec.android.app.launcher com.android.settings com.sec.android.sdhms; do
  echo "PERMS $dpkg:" >> "$LOG"
  "$ADB" shell dumpsys package "$dpkg" 2>/dev/null | grep -E 'android.permission.(MANAGE_ROLE_HOLDERS|GET_ROLE_HOLDERS|INTERACT_ACROSS_USERS|ACCESS_KEYGUARD_SECURE_STORAGE)' >> "$LOG" || true
done
"$ADB" shell am force-stop com.android.settings 2>/dev/null
"$ADB" logcat -c 2>/dev/null
wake
"$ADB" shell am start -W -a android.settings.SETTINGS >> "$LOG" 2>&1; sleep 10
dismiss_anr
shot 04-settings
echo "SETTINGS top: $("$ADB" shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity)" >> "$LOG"
SPID=$("$ADB" shell pidof com.android.settings 2>/dev/null | tr -d '\r')
if [ -z "$SPID" ]; then
  "$ADB" shell am start -W -n com.android.settings/.homepage.SettingsHomepageActivity >> "$LOG" 2>&1; sleep 10
  dismiss_anr
  shot 04-settings
  echo "SETTINGS top (explicit): $("$ADB" shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity)" >> "$LOG"
  SPID=$("$ADB" shell pidof com.android.settings 2>/dev/null | tr -d '\r')
fi
SFATAL=$("$ADB" logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION" || true)
echo "SETTINGS pid=${SPID:-none} fatal=$SFATAL" >> "$LOG"
"$ADB" logcat -d > "$SHOTS/04-settings.logcat.txt" 2>/dev/null
ABOUT_OK=0
for i in 1 2 3 4 5 6; do
  dismiss_anr
  if tap_text "About tablet" || tap_text "About device" || tap_text "About phone"; then ABOUT_OK=1; break; fi
  "$ADB" shell input swipe 960 800 960 300 300; sleep 2
done
echo "ABOUT_TAP ok=$ABOUT_OK" >> "$LOG"
sleep 4; shot 05-about-tablet
if [ "$ABOUT_OK" = "0" ]; then
  "$ADB" shell am start -W -a android.settings.DEVICE_INFO_SETTINGS >> "$LOG" 2>&1; sleep 6
  dismiss_anr
  shot 05-about-tablet
fi
tap_text "Software information" || tap_text "Android version" || true
sleep 4; shot 06-software-info
"$ADB" shell input keyevent 3; sleep 2

APPS="com.sec.android.gallery3d com.sec.android.app.myfiles com.samsung.android.app.contacts com.samsung.android.dialer com.sec.android.daemonapp com.samsung.android.app.sketchbook com.samsung.android.app.moments com.samsung.android.app.soundpicker com.samsung.android.app.smartcapture com.samsung.android.smartmirroring com.samsung.android.visionintelligence com.samsung.android.video com.sec.android.app.magnifier com.samsung.android.themestore com.sec.android.app.samsungapps com.sec.android.app.camera com.samsung.android.dynamiclock com.samsung.android.wallpaper.live com.google.android.apps.aiwallpapers com.samsung.android.callassistant com.samsung.android.app.interpreter com.samsung.android.app.vex.scanner com.samsung.videoscan com.samsung.android.app.paynow com.samsung.android.game.gametools com.samsung.android.bixby.agent com.sec.android.app.soundalive com.sec.hearingadjust com.samsung.android.app.clipboardedge com.samsung.android.privacydashboard com.samsung.android.app.notes com.samsung.android.desktopmode"
if [ -f "$PWD/s26/assets/core-packages.txt" ]; then APPS="$APPS $(tr '\n' ' ' < "$PWD/s26/assets/core-packages.txt")"; fi
echo "APPS=$APPS" >> "$LOG"
n=10
for pkg in $APPS; do
  INST=$("$ADB" shell pm path "$pkg" 2>/dev/null | tr -d '\r')
  if [ -z "$INST" ]; then echo "APP $pkg NOT_INSTALLED" >> "$LOG"; continue; fi
  for perm in android.permission.POST_NOTIFICATIONS android.permission.CAMERA android.permission.RECORD_AUDIO android.permission.READ_MEDIA_IMAGES android.permission.READ_MEDIA_VIDEO android.permission.READ_MEDIA_AUDIO android.permission.READ_MEDIA_VISUAL_USER_SELECTED android.permission.READ_CONTACTS android.permission.WRITE_CONTACTS android.permission.CALL_PHONE android.permission.READ_CALL_LOG android.permission.WRITE_CALL_LOG android.permission.READ_SMS android.permission.SEND_SMS android.permission.ACCESS_FINE_LOCATION android.permission.ACCESS_COARSE_LOCATION android.permission.READ_EXTERNAL_STORAGE android.permission.WRITE_EXTERNAL_STORAGE android.permission.READ_PHONE_STATE android.permission.BODY_SENSORS android.permission.ACTIVITY_RECOGNITION android.permission.BLUETOOTH_CONNECT android.permission.NEARBY_WIFI_DEVICES android.permission.READ_CALENDAR android.permission.WRITE_CALENDAR; do
    "$ADB" shell pm grant "$pkg" "$perm" >/dev/null 2>&1 || true
  done
  "$ADB" shell appops set "$pkg" MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true
  "$ADB" shell appops set "$pkg" READ_MEDIA_VISUAL_USER_SELECTED allow >/dev/null 2>&1 || true
  "$ADB" shell am force-stop "$pkg" 2>/dev/null
  "$ADB" logcat -c 2>/dev/null
  wake
  MONKEY_OUT=$("$ADB" shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 2>&1)
  case "$MONKEY_OUT" in *"No activities found"*) echo "APP $pkg NO_LAUNCHER" >> "$LOG";; esac
  sleep 8
  dismiss_anr
  PID=$("$ADB" shell pidof "$pkg" 2>/dev/null | tr -d '\r')
  FATAL=$("$ADB" logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION" || true)
  FG=$("$ADB" shell dumpsys activity activities 2>/dev/null | grep -m1 -oE 'topResumedActivity=ActivityRecord\{[^}]*' | grep -oE '[a-zA-Z0-9_.]+/[a-zA-Z0-9_.$]+' | head -1)
  shot "$(printf %02d $n)-$pkg"
  echo "APP $pkg pid=${PID:-none} fatal=$FATAL fg=${FG:-unknown}" >> "$LOG"
  "$ADB" logcat -d > "$SHOTS/$(printf %02d $n)-$pkg.logcat.txt" 2>/dev/null
  "$ADB" shell am force-stop "$pkg" 2>/dev/null
  "$ADB" shell input keyevent 3; sleep 2
  n=$((n+1))
done

# Desktop windowing (DeX-style freeform): two apps windowed
wake
"$ADB" shell am start --windowingMode 5 -n com.sec.android.gallery3d/com.sec.android.gallery3d.app.GalleryActivity >/dev/null 2>&1 || "$ADB" shell monkey -p com.sec.android.gallery3d -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 4
"$ADB" shell am start --windowingMode 5 -n com.sec.android.app.myfiles/com.sec.android.app.myfiles.common.ui.MainActivity >/dev/null 2>&1 || "$ADB" shell monkey -p com.sec.android.app.myfiles -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 4; shot 90-desktop-windows
"$EMU" -help 2>&1 | grep -i "fullscreen" >> "$LOG" || echo "fullscreen flag NOT in emulator -help" >> "$LOG"
"$ADB" shell input keyevent 117; sleep 3; shot 91-key-meta-drawer
"$ADB" shell input keyevent 187; sleep 3; shot 92-key-recents
"$ADB" shell input keyevent 3; sleep 3; shot 93-key-home
"$ADB" shell getprop ro.product.model >> "$LOG"
"$ADB" shell getprop ro.build.fingerprint >> "$LOG"
kill $LOGCAT_PID 2>/dev/null || true
"$ADB" emu kill 2>/dev/null || kill $EMU_PID 2>/dev/null || true
sleep 5

# Tablet AVD home shot
boot_avd tabtablet tabtablet
if [ "$B" = "1" ]; then
  provision
  wake
  seed_wallpaper
  provision
  wake
  sleep 20
  dismiss_anr
  wake
  "$ADB" shell input keyevent 3; sleep 5; shot 95-tablet-home
  "$ADB" shell input swipe 1280 1400 1280 300 300; sleep 3; shot 96-tablet-drawer
fi
kill $LOGCAT_PID 2>/dev/null || true
"$ADB" emu kill 2>/dev/null || kill $EMU_PID 2>/dev/null || true
echo "TEST_DONE" >> "$LOG"
cat "$LOG"
