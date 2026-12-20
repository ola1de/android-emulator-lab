#!/usr/bin/env bash
# Runner-side S26 component harvest: downloads S26 firmware (AP+USERDATA) via samloader,
# extracts EROFS trees, copies components into assets/ for build-laptop-image.sh.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$PWD
SAM=$ROOT/tools/samloader; chmod +x "$SAM"
mkdir -p fw assets/apks assets/fonts assets/media/wallpapers assets/media/audio assets/framework assets/permissions assets/bootanim

echo "== download firmware =="
"$SAM" download --model SM-X946B --region EUX --select ap --out-dir fw/ap 2>&1 | tail -2
# Tab EUX firmware ships no USERDATA component (bl/ap/cp/csc/home_csc only);
# core apps then come from AP preload discovery below. Non-fatal.
"$SAM" download --model SM-X946B --region EUX --select userdata --out-dir fw/userdata 2>&1 | tail -2 || echo "no USERDATA component (expected on Tab EUX)"
"$SAM" download --model SM-X946B --region EUX --select csc --out-dir fw/csc 2>&1 | tail -2 || echo "no CSC component"
ls -lh fw/ap fw/userdata fw/csc 2>/dev/null || true

echo "== extract AP super =="
mkdir -p fw/apx fw/lp
tar -xf fw/ap/AP_*.tar.md5 -C fw/apx super.img.lz4 2>/dev/null || tar -xf fw/ap/AP_*.tar.md5 -C fw/apx
lz4 -dc fw/apx/super.img.lz4 > fw/super.img
rm -rf fw/ap fw/apx
python3 build/lpunpack.py fw/super.img fw/lp
rm -f fw/super.img fw/lp/vendor*.img fw/lp/odm*.img fw/lp/*_b.img fw/lp/system_dlkm*.img
df -h . | tail -1
ls -lh fw/lp
mkdir -p fw/tree
for part in system product system_ext; do
  img=fw/lp/${part}_a.img; [ -f "$img" ] || img=fw/lp/${part}.img
  echo "extract $part from $img"
  fsck.erofs --extract=fw/tree/$part "$img" >/dev/null 2>&1 || fsck.erofs --extract=fw/tree/$part "$img"
  rm -f "$img"
done
df -h . | tail -1
SYS=fw/tree/system/system; PROD=fw/tree/product; SYSEXT=fw/tree/system_ext/system_ext

echo "== harvest APKs (system/product) =="
copy_apk() { # pkg relpath
  local pkg=$1 rel=$2 src=""
  for base in fw/tree/system fw/tree/product fw/tree/system_ext; do
    [ -f "$base/$rel" ] && src="$base/$rel" && break
  done
  if [ -n "$src" ]; then cp "$src" "assets/apks/$pkg.apk"; echo "$pkg <- $src"; else echo "MISSING $pkg ($rel)"; fi
}
while IFS='|' read -r pkg rel; do copy_apk "$pkg" "$rel"; done <<'LIST'
com.sec.android.app.launcher|system/priv-app/TouchWizHome_2017/TouchWizHome_2017.apk
com.sec.android.gallery3d|system/priv-app/SamsungGallery2018/SamsungGallery2018.apk
com.sec.android.app.myfiles|system/priv-app/SecMyFiles2020/SecMyFiles2020.apk
com.samsung.android.app.contacts|system/priv-app/SamsungContacts/SamsungContacts.apk
com.samsung.android.dialer|system/priv-app/SamsungDialer/SamsungDialer.apk
com.sec.android.daemonapp|system/app/SamsungWeather/SamsungWeather.apk
com.samsung.android.honeyboard|system/app/HoneyBoard/HoneyBoard.apk
com.samsung.android.app.sketchbook|system/app/SketchBook/SketchBook.apk
com.samsung.android.app.moments|system/priv-app/Moments/Moments.apk
com.samsung.android.app.soundpicker|system/app/SoundPicker_C/SoundPicker_C.apk
com.samsung.android.secsoundpicker|system/priv-app/SecSoundPicker/SecSoundPicker.apk
com.samsung.android.app.smartcapture|system/app/SmartCapture/SmartCapture.apk
com.samsung.android.smartmirroring|system/app/SmartMirroring/SmartMirroring.apk
com.samsung.android.visionintelligence|system/app/VisionIntelligence3.7/VisionIntelligence3.7.apk
com.samsung.android.video|system/priv-app/SamsungVideoPlayer/SamsungVideoPlayer.apk
com.sec.android.app.magnifier|system/priv-app/SamsungMagnifier3/SamsungMagnifier3.apk
com.samsung.android.themestore|system/priv-app/ThemeStore/ThemeStore.apk
com.sec.android.app.samsungapps|system/priv-app/GalaxyApps_OPEN/GalaxyApps_OPEN.apk
com.sec.android.app.camera|system/priv-app/SamsungCamera/SamsungCamera.apk
com.samsung.android.dynamiclock|system/priv-app/DynamicLockscreen/DynamicLockscreen.apk
com.samsung.android.wallpaper.live|system/priv-app/SpriteWallpaper/SpriteWallpaper.apk
com.google.android.apps.aiwallpapers|priv-app/AiWallpaper/AiWallpaper.apk
com.samsung.android.callassistant|system/priv-app/CallAssistant/CallAssistant.apk
com.samsung.android.app.interpreter|system/priv-app/BixbyInterpreter/BixbyInterpreter.apk
com.samsung.android.app.vex.scanner|system/priv-app/VexScanner/VexScanner.apk
com.samsung.videoscan|system/priv-app/VideoScan/VideoScan.apk
com.samsung.android.app.paynow|system/priv-app/PayNow/PayNow.apk
com.samsung.android.game.gametools|system/priv-app/GameTools_Dream/GameTools_Dream.apk
com.samsung.android.bixby.agent|system/priv-app/Bixby/Bixby.apk
com.samsung.android.singletake.service|system/priv-app/SingleTakeService/SingleTakeService.apk
com.samsung.android.intellivoiceservice|system/priv-app/SamsungIntelliVoiceServices/SamsungIntelliVoiceServices.apk
com.sec.android.app.soundalive|system/priv-app/SoundAlive_C/SoundAlive_C.apk
com.sec.hearingadjust|system/priv-app/AdaptSound_C/AdaptSound_C.apk
com.samsung.android.game.gos|system/priv-app/GameOptimizingService/GameOptimizingService.apk
com.samsung.android.app.clipboardedge|system/app/ClipboardEdge/ClipboardEdge.apk
com.samsung.android.app.taskedge|system/priv-app/TaskEdgePanel_v3.2/TaskEdgePanel_v3.2.apk
com.samsung.android.privacydashboard|system/priv-app/PrivacyDashboard/PrivacyDashboard.apk
com.google.android.callcore|priv-app/CallCore/CallCore.apk
com.samsung.android.hwresourceshare|system/priv-app/HWResourceShare/HWResourceShare.apk
com.samsung.android.app.telephonyui.esimclient|system/priv-app/EsimClient/EsimClient.apk
com.samsung.android.wallpaper.res|system/priv-app/wallpaper-res/wallpaper-res.apk
com.samsung.android.providers.contacts|system/priv-app/SamsungContactsProvider/SamsungContactsProvider.apk
com.android.providers.calendar|system/priv-app/SamsungCalendarProvider/SamsungCalendarProvider.apk
com.samsung.android.vexfwk.service|system/priv-app/vexfwk_service/vexfwk_service.apk
com.samsung.android.cameraxservice|system/priv-app/sec_camerax_service/sec_camerax_service.apk
com.samsung.android.smartcallprovider|system/priv-app/SmartCallProvider/SmartCallProvider.apk
com.samsung.android.desktopmode|system/priv-app/DesktopMode/DesktopMode.apk
com.sec.android.app.dexonpc|system/priv-app/DexOnPC/DexOnPC.apk
com.samsung.android.app.notes|system/priv-app/SamsungNotes/SamsungNotes.apk
com.samsung.android.spen.ime|system/app/SPenIME/SPenIME.apk
LIST
# Discovery fallback: Tab launcher dir name may differ from phone TouchWizHome_2017.
if [ ! -f assets/apks/com.sec.android.app.launcher.apk ]; then
  L=$(find fw/tree -iname "*TouchWizHome*.apk" -o -iname "*OneUIHome*.apk" | head -1)
  [ -n "$L" ] && cp "$L" assets/apks/com.sec.android.app.launcher.apk && echo "launcher fallback <- $L"
fi
echo "-- priv-app inventory (for Tab adaptation) --"
find fw/tree -path "*priv-app*" -name "*.apk" | sed 's|fw/tree/||' | sort | head -120

echo "== harvest USERDATA core apps =="
: > assets/core-packages.txt
if ls fw/userdata/USERDATA_*.tar.md5 >/dev/null 2>&1; then
mkdir -p fw/udx fw/udtree
tar -xf fw/userdata/USERDATA_*.tar.md5 -C fw/udx userdata.img.lz4 2>/dev/null || tar -xf fw/userdata/USERDATA_*.tar.md5 -C fw/udx
lz4 -dc fw/udx/userdata.img.lz4 > fw/userdata.img
rm -rf fw/userdata fw/udx
python3 sparse2img.py fw/userdata.img fw/userdata-raw.img || cp fw/userdata.img fw/userdata-raw.img
rm -f fw/userdata.img
mkdir -p fw/udmnt
sudo mount -o loop,ro fw/userdata-raw.img fw/udmnt
ls fw/udmnt | head
df -h . | tail -1
echo "-- userdata root --"; ls -la fw/udmnt || true
echo "-- apk_list_userdata.txt --"; cat fw/udmnt/apk_list_userdata.txt 2>/dev/null | head -80 || true
AAPT2=$(ls $ANDROID_HOME/build-tools/*/aapt2 2>/dev/null | tail -1)
: > assets/core-packages.txt
KEEP="ClockPackage SamsungCalendar SecCalculator_R Notes40_Removable SBrowser VoiceNote_5.0 SmartReminder SmartThings Tips"
echo "-- userdata tree (depth 3) --"; sudo find fw/udmnt -maxdepth 3 2>/dev/null | head -100 || true
echo "-- pdp_bkup listing --"; sudo ls -la fw/udmnt/pdp_bkup 2>/dev/null | head -50 || echo "pdp_bkup list failed"
echo "-- kpp listing --"; sudo ls -la fw/udmnt/kpp 2>/dev/null | head -50 || echo "kpp list failed"
# Core APKs are packed inside pdp_bkup/apps_apks.zip (run18 diagnostic:
# pdp_bkup contains only zips/tars, no loose APKs). Extract KEEP dirs.
mkdir -p /tmp/corezip
if sudo test -f fw/udmnt/pdp_bkup/apps_apks.zip; then
  sudo cp fw/udmnt/pdp_bkup/apps_apks.zip /tmp/apps_apks.zip
  echo "-- apps_apks.zip head --"; unzip -l /tmp/apps_apks.zip | head -30
  for d in $KEEP; do
    unzip -o -q /tmp/apps_apks.zip "*/$d/*.apk" "$d/*.apk" -d /tmp/corezip 2>/dev/null || true
  done
  find /tmp/corezip -name "*.apk" | head -40
fi
while IFS= read -r line; do
  line=${line%$'\r'}
  dir=$(basename "$(dirname "$line")")
  case " $KEEP " in *" $dir "*) ;; *) continue;; esac
  src=""
  for cand in "fw/udmnt/pdp_bkup$line" "fw/udmnt$line" "fw/udmnt/kpp$line"; do
    if sudo test -f "$cand"; then src="$cand"; break; fi
  done
  if [ -z "$src" ]; then
    src=$(find /tmp/corezip -path "*/$dir/*.apk" 2>/dev/null | head -1)
  fi
  if [ -z "$src" ]; then
    src=$(sudo find fw/udmnt -path "*/$dir/*.apk" 2>/dev/null | head -1)
  fi
  if [ -z "$src" ]; then echo "core MISSING $dir ($line)"; continue; fi
  sudo cp "$src" /tmp/core.apk
  pkg=$("$AAPT2" dump packagename /tmp/core.apk 2>/dev/null | head -1)
  if [ -z "$pkg" ]; then echo "core NOPKG $dir"; continue; fi
  mkdir -p "assets/apks/$pkg"
  sudo cp "$(dirname "$src")"/*.apk "assets/apks/$pkg/" 2>/dev/null || cp /tmp/core.apk "assets/apks/$pkg/"
  echo "$pkg" >> assets/core-packages.txt
  echo "core: $pkg <- $src"
done < fw/udmnt/apk_list_userdata.txt
sort -u assets/core-packages.txt -o assets/core-packages.txt
sudo umount fw/udmnt || true
rm -f fw/userdata-raw.img
fi
cat assets/core-packages.txt
# Core-app fallback without USERDATA: package-name scan of AP trees.
# Tab dir names differ (ClockPack_v80, GalaxyApps_Tablet, ...), so match by
# package, not directory. Also covers SBrowser/Notes/SmartThings preloads.
AAPT2=$(ls $ANDROID_HOME/build-tools/*/aapt2 2>/dev/null | tail -1)
WANT="com.sec.android.app.clockpackage com.samsung.android.app.clockpack com.samsung.android.calendar com.sec.android.app.popupcalculator com.samsung.android.app.notes com.sec.android.app.sbrowser com.sec.android.app.voicenote com.samsung.android.app.reminder com.samsung.android.app.tips com.samsung.android.oneconnect com.sec.android.app.samsungapps com.samsung.android.game.gametools com.samsung.android.themestore com.google.android.callcore com.samsung.android.app.paynow com.samsung.android.service.stplatform"
echo "-- package scan for core apps --"
find fw/tree -name "*.apk" | while IFS= read -r F; do
  PKG=$("$AAPT2" dump packagename "$F" 2>/dev/null | head -1) || true
  case " $WANT " in *" $PKG "*) ;; *) continue;; esac
  if [ ! -f "assets/apks/$PKG.apk" ] && [ ! -d "assets/apks/$PKG" ]; then
    mkdir -p "assets/apks/$PKG"; cp "$(dirname "$F")"/*.apk "assets/apks/$PKG/" 2>/dev/null || cp "$F" "assets/apks/$PKG/"
    echo "$PKG" >> assets/core-packages.txt
    echo "ap-core: $PKG <- $F"
  fi
done
sort -u assets/core-packages.txt -o assets/core-packages.txt
for p in $WANT; do grep -qx "$p" assets/core-packages.txt || echo "ap-core MISSING $p"; done
cat assets/core-packages.txt
# Harvest-all Samsung apps: Tab core apps (Clock/Calendar/Calculator/Notes/
# Browser/Voice/Reminder/Tips) live outside the curated paths and USERDATA.
# Scan every APK in the AP trees; take Samsung packages not already harvested,
# skipping Knox/payment/factory/hardware-bound components.
echo "-- harvest-all Samsung packages --"
SKIP="com.samsung.android.knox com.samsung.knox com.samsung.android.spay com.samsung.android.spayfw com.samsung.android.authfw com.samsung.android.fota com.samsung.android.diagmonagent com.sec.android.diagmonagent com.samsung.android.factory com.sec.factory com.samsung.android.kgclient com.samsung.android.knoxguard com.samsung.android.knoxanalytics com.samsung.android.essagent com.samsung.android.fmm com.samsung.android.mcfds com.samsung.android.cmh com.samsung.android.devicediagnostics com.samsung.android.devicequalityagent com.samsung.android.app.telephonyui.esimclient"
: > assets/samsung-packages.txt
find fw/tree -name "*.apk" | while IFS= read -r F; do
  PKG=$("$AAPT2" dump packagename "$F" 2>/dev/null | head -1) || true
  case "$PKG" in com.samsung.*|com.sec.*) ;; *) continue;; esac
  case " $SKIP " in *" $PKG "*) continue;; esac
  case "$PKG" in *knox*|*spay*|*factory*|*diagmon*) continue;; esac
  echo "$PKG" >> assets/samsung-packages.txt
  if [ ! -f "assets/apks/$PKG.apk" ] && [ ! -d "assets/apks/$PKG" ]; then
    mkdir -p "assets/apks/$PKG"; cp "$(dirname "$F")"/*.apk "assets/apks/$PKG/" 2>/dev/null || cp "$F" "assets/apks/$PKG/"
    echo "samsung-all: $PKG <- $F"
  fi
done
sort -u assets/samsung-packages.txt -o assets/samsung-packages.txt
wc -l assets/samsung-packages.txt; ls assets/apks | wc -l
# Samsung Settings: package is com.android.settings (not com.samsung.*), so
# the harvest-all scan above misses it. Harvest SecSettings explicitly; the
# build installs a sharedUserId-stripped patched variant (patched/) and
# removes stock SettingsGoogle so Samsung Settings is the live Settings.
echo "-- Samsung Settings (SecSettings) --"
find fw/tree -iname "*Settings*.apk" | grep -i "priv-app" | head -20 || true
# Exact filename + package verification: SecSettingsIntelligence.apk also
# matches SecSettings* and sorts first (run45 harvested the wrong APK).
SECSET=""
for cand in $(find fw/tree -name "SecSettings.apk" | head -5); do
  PKG=$("$AAPT2" dump packagename "$cand" 2>/dev/null | head -1)
  echo "SecSettings candidate: $cand pkg=$PKG"
  if [ "$PKG" = "com.android.settings" ]; then SECSET=$cand; break; fi
done
if [ -n "$SECSET" ]; then
  mkdir -p assets/apks/com.android.settings
  cp "$SECSET" assets/apks/com.android.settings/SecSettings.apk
  ls -lh assets/apks/com.android.settings/
else
  echo "SecSettings NOT FOUND in AP trees"
fi
# Settings search intelligence (com.android.settings.intelligence)
SSI=$(find fw/tree -name "SecSettingsIntelligence.apk" | head -1)
if [ -n "$SSI" ]; then
  mkdir -p assets/apks/com.android.settings.intelligence
  cp "$SSI" assets/apks/com.android.settings.intelligence/
  echo "SecSettingsIntelligence harvested"
fi
# CSC preload scan: Samsung core apps may ship in the CSC image preloads.
if ls fw/csc/CSC_*.tar.md5 >/dev/null 2>&1; then
  echo "-- CSC preload scan --"
  mkdir -p fw/cscx fw/csctree
  tar -xf fw/csc/CSC_*.tar.md5 -C fw/cscx 2>/dev/null || true
  ls fw/cscx
  for img in fw/cscx/*.img.lz4; do
    [ -f "$img" ] || continue
    base=$(basename "$img" .img.lz4)
    echo "csc image: $base"
    lz4 -dc "$img" > fw/csc.img 2>/dev/null || { echo "lz4 fail $base"; continue; }
    python3 sparse2img.py fw/csc.img fw/csc-raw.img 2>/dev/null || cp fw/csc.img fw/csc-raw.img
    rm -f fw/csc.img
    echo "csc-diag $base: $(file -b fw/csc-raw.img 2>/dev/null | cut -c1-100)"
    mkdir -p "fw/csctree/$base"
    if fsck.erofs --extract="fw/csctree/$base" fw/csc-raw.img > "fw/csc-$base.log" 2>&1; then
      echo "erofs ok $base: $(find fw/csctree/$base -name '*.apk' | wc -l) apks"
    else
      mkdir -p fw/cscmnt
      if sudo mount -o loop,ro fw/csc-raw.img fw/cscmnt 2>>"fw/csc-$base.log"; then
        sudo cp -r fw/cscmnt/. "fw/csctree/$base/" 2>/dev/null || true
        sudo umount fw/cscmnt || true
        sudo chmod -R a+rwX "fw/csctree/$base" 2>/dev/null || true
        echo "mount ok $base: $(find fw/csctree/$base -name '*.apk' | wc -l) apks"
      elif debugfs -R "rdump / fw/csctree/$base" fw/csc-raw.img >>"fw/csc-$base.log" 2>&1 && [ -n "$(find fw/csctree/$base -name '*.apk' | head -1)" ]; then
        echo "debugfs ok $base: $(find fw/csctree/$base -name '*.apk' | wc -l) apks"
      else
        echo "extract FAIL $base"; head -5 "fw/csc-$base.log" || true
      fi
    fi
    rm -f fw/csc-raw.img
  done
  echo "-- csc apk inventory --"; find fw/csctree -name "*.apk" 2>/dev/null | head -60 || true
  find fw/csctree -name "*.apk" 2>/dev/null | while IFS= read -r F; do
    PKG=$("$AAPT2" dump packagename "$F" 2>/dev/null | head -1) || true
    case " $WANT " in *" $PKG "*) ;; *) continue;; esac
    if [ ! -f "assets/apks/$PKG.apk" ] && [ ! -d "assets/apks/$PKG" ]; then
      mkdir -p "assets/apks/$PKG"; cp "$(dirname "$F")"/*.apk "assets/apks/$PKG/" 2>/dev/null || cp "$F" "assets/apks/$PKG/"
      echo "$PKG" >> assets/core-packages.txt
      echo "csc-core: $PKG <- $F"
    fi
  done
  sort -u assets/core-packages.txt -o assets/core-packages.txt
  for p in $WANT; do grep -qx "$p" assets/core-packages.txt || echo "core STILL MISSING $p"; done
  cat assets/core-packages.txt
  # CSC feature files (SemCscFeature: Camera and others read these)
  mkdir -p assets/csc-files
  find fw/csctree -name "*.xml" 2>/dev/null | while IFS= read -r F; do
    cp "$F" "assets/csc-files/$(basename "$F")" 2>/dev/null && echo "csc-file: $F"
  done
  echo "csc-files count: $(ls assets/csc-files/ | wc -l)"
  ls assets/csc-files/ | head -40
fi

# S26 USERDATA fallback: Tab EUX AP/CSC trees lack several core apps
# (Calendar/Calculator/VoiceNote/Reminder/Tips/ClockPackage). The same
# Samsung apps ship in the S26 phone USERDATA preload zip; harvest any
# still-missing WANT packages from there (labelled s26-fallback).
echo "-- S26 USERDATA fallback for missing core apps --"
MISSING=""
for p in $WANT; do
  if [ ! -f "assets/apks/$p.apk" ] && [ ! -d "assets/apks/$p" ]; then MISSING="$MISSING $p"; fi
done
echo "still missing before fallback:$MISSING"
if [ -n "$MISSING" ]; then
  "$SAM" download --model SM-S942B --region EUX --select userdata --out-dir fw/s26userdata 2>&1 | tail -2 || echo "S26 USERDATA download failed"
  if ls fw/s26userdata/USERDATA_*.tar.md5 >/dev/null 2>&1; then
    mkdir -p fw/s26udx
    tar -xf fw/s26userdata/USERDATA_*.tar.md5 -C fw/s26udx userdata.img.lz4 2>/dev/null || tar -xf fw/s26userdata/USERDATA_*.tar.md5 -C fw/s26udx
    lz4 -dc fw/s26udx/userdata.img.lz4 > fw/s26userdata.img
    rm -rf fw/s26userdata fw/s26udx
    python3 sparse2img.py fw/s26userdata.img fw/s26userdata-raw.img || cp fw/s26userdata.img fw/s26userdata-raw.img
    rm -f fw/s26userdata.img
    mkdir -p fw/s26udmnt
    sudo mount -o loop,ro fw/s26userdata-raw.img fw/s26udmnt
    mkdir -p /tmp/s26corezip
    if sudo test -f fw/s26udmnt/pdp_bkup/apps_apks.zip; then
      sudo cp fw/s26udmnt/pdp_bkup/apps_apks.zip /tmp/s26apps_apks.zip
      unzip -o -q /tmp/s26apps_apks.zip -d /tmp/s26corezip 2>/dev/null || true
      find /tmp/s26corezip -name "*.apk" | while IFS= read -r F; do
        PKG=$("$AAPT2" dump packagename "$F" 2>/dev/null | head -1) || true
        case " $MISSING " in *" $PKG "*) ;; *) continue;; esac
        if [ ! -f "assets/apks/$PKG.apk" ] && [ ! -d "assets/apks/$PKG" ]; then
          mkdir -p "assets/apks/$PKG"; cp "$(dirname "$F")"/*.apk "assets/apks/$PKG/" 2>/dev/null || cp "$F" "assets/apks/$PKG/"
          echo "$PKG" >> assets/core-packages.txt
          echo "s26-fallback: $PKG <- $F"
        fi
      done
    else
      echo "S26 pdp_bkup/apps_apks.zip not found"
    fi
    sudo umount fw/s26udmnt || true
    rm -f fw/s26userdata-raw.img
    sort -u assets/core-packages.txt -o assets/core-packages.txt
  fi
  for p in $WANT; do grep -qx "$p" assets/core-packages.txt || echo "core STILL MISSING after fallback $p"; done
  cat assets/core-packages.txt
fi

# S26 AP fallback: Notes/SBrowser/OneConnect/GameTools/ThemeStore/CallCore/
# PayNow ship in the S26 phone AP trees, not in Tab AP/CSC/USERDATA. Scan
# the S26 AP trees for any WANT packages still missing (labelled s26-ap).
echo "-- S26 AP fallback for missing core apps --"
MISSING2=""
for p in $WANT; do
  if [ ! -f "assets/apks/$p.apk" ] && [ ! -d "assets/apks/$p" ]; then MISSING2="$MISSING2 $p"; fi
done
echo "still missing before AP fallback:$MISSING2"
if [ -n "$MISSING2" ]; then
  "$SAM" download --model SM-S942B --region EUX --select ap --out-dir fw/s26ap 2>&1 | tail -2 || echo "S26 AP download failed"
  if ls fw/s26ap/AP_*.tar.md5 >/dev/null 2>&1; then
    mkdir -p fw/s26apx fw/s26lp
    tar -xf fw/s26ap/AP_*.tar.md5 -C fw/s26apx super.img.lz4 2>/dev/null || tar -xf fw/s26ap/AP_*.tar.md5 -C fw/s26apx
    lz4 -dc fw/s26apx/super.img.lz4 > fw/s26super.img
    rm -rf fw/s26ap fw/s26apx
    python3 build/lpunpack.py fw/s26super.img fw/s26lp
    rm -f fw/s26super.img fw/s26lp/vendor*.img fw/s26lp/odm*.img fw/s26lp/*_b.img fw/s26lp/system_dlkm*.img
    mkdir -p fw/s26tree
    for part in system product system_ext; do
      img=fw/s26lp/${part}_a.img; [ -f "$img" ] || img=fw/s26lp/${part}.img
      [ -f "$img" ] || continue
      fsck.erofs --extract=fw/s26tree/$part "$img" >/dev/null 2>&1 || fsck.erofs --extract=fw/s26tree/$part "$img" || echo "s26 extract FAIL $part"
      rm -f "$img"
    done
    find fw/s26tree -name "*.apk" | while IFS= read -r F; do
      PKG=$("$AAPT2" dump packagename "$F" 2>/dev/null | head -1) || true
      case " $MISSING2 " in *" $PKG "*) ;; *) continue;; esac
      if [ ! -f "assets/apks/$PKG.apk" ] && [ ! -d "assets/apks/$PKG" ]; then
        mkdir -p "assets/apks/$PKG"; cp "$(dirname "$F")"/*.apk "assets/apks/$PKG/" 2>/dev/null || cp "$F" "assets/apks/$PKG/"
        echo "$PKG" >> assets/core-packages.txt
        echo "s26-ap-fallback: $PKG <- $F"
      fi
    done
    rm -rf fw/s26tree fw/s26lp
    sort -u assets/core-packages.txt -o assets/core-packages.txt
  fi
  for p in $WANT; do grep -qx "$p" assets/core-packages.txt || echo "core STILL MISSING after AP fallback $p"; done
  cat assets/core-packages.txt
fi

echo "== fonts =="
cp $SYS/fonts/Samsung*.ttf assets/fonts/ 2>/dev/null || true
SO=$(find fw/tree -iname "SamsungOne.apk" | head -1)
if [ -n "$SO" ]; then unzip -o -q -j "$SO" "assets/*.ttf" -d assets/fonts/ 2>/dev/null || unzip -o -q -j "$SO" "*.ttf" -d assets/fonts/ || true; fi
ls assets/fonts/

echo "== media =="
cp -r $SYS/media/audio/* assets/media/audio/ 2>/dev/null || true
unzip -o -q -j assets/apks/com.samsung.android.wallpaper.res.apk "res/*wallpaper*.webp" "res/*dex_wallpaper*.webp" -d assets/media/wallpapers/ 2>/dev/null || true
ls assets/media/wallpapers/ | head -30
python3 gen_bootanim.py

echo "== framework + permissions + floating_feature =="
cp $SYS/framework/framework.jar assets/framework/samsung-framework.jar
for j in semcontextservice.jar semextendedformat.jar semmediatranscoder.jar semwifi-service.jar com.samsung.android.semtelephonesdk.framework-v1.jar com.samsung.android.ibs.framework-v1.jar com.samsung.bbc.jar samsungkeystoreutils.jar com.samsung.android.nfc.adapter.jar com.samsung.android.privacydashboard.framework-v1.jar com.samsung.android.psitrackersdk.framework-v1.jar com.samsung.device.jar service-samsung-blockchain.jar service-samsung-payment.jar; do
  f=$(find fw/tree -name "$j" | head -1); [ -n "$f" ] && cp "$f" assets/framework/ && echo "jar $j" || echo "jar MISSING $j"
done
cp $SYS/etc/permissions/com.samsung*.xml $SYS/etc/permissions/privapp-permissions-com.samsung*.xml $SYS/etc/permissions/com.sec*.xml assets/permissions/ 2>/dev/null || true
cp $SYS/etc/floating_feature.xml assets/floating_feature.xml
# Camera feature data (Samsung Camera FeatureLoader reads /system/cameradata)
if [ -d "$SYS/cameradata" ]; then
  mkdir -p assets/cameradata
  cp -r "$SYS/cameradata/." assets/cameradata/ 2>/dev/null || true
  echo "cameradata files: $(find assets/cameradata -type f | wc -l)"
  find assets/cameradata -type f | head -20
else
  echo "cameradata MISSING in Tab system tree"
fi
echo "-- build.prop model lines --"
grep -rh "model=" fw/tree --include=build.prop 2>/dev/null | sort -u | head -20 || true
: > assets/identity.txt
# fingerprint + build id from system build.prop
grep -hE "^(ro\.build\.fingerprint|ro\.build\.id|ro\.build\.version\.incremental)=" $SYS/build.prop >> assets/identity.txt 2>/dev/null || true
# One UI / SEP version props for Settings > About tablet (Software information)
grep -hE "^ro\.build\.version\.(oneui|sem)=" $SYS/build.prop >> assets/identity.txt 2>/dev/null || true
# model/device/name: prefer product partition keys, then any partition
for key in model device name; do
  V=$(grep -rh "^ro.product.product.$key=" fw/tree --include=build.prop 2>/dev/null | head -1 | cut -d= -f2) || true
  [ -z "$V" ] && V=$(grep -rh "^ro.product.$key=" fw/tree --include=build.prop 2>/dev/null | head -1 | cut -d= -f2) || true
  [ -z "$V" ] && V=$(grep -rh "^ro.product.system.$key=" fw/tree --include=build.prop 2>/dev/null | head -1 | cut -d= -f2) || true
  [ -n "$V" ] && echo "ro.product.$key=$V" >> assets/identity.txt
done
sort -u assets/identity.txt -o assets/identity.txt
cat assets/identity.txt
# Preload discovery: Tab Notes / SBrowser / SmartThings may ship as product
# preload apps rather than USERDATA core apps (Tab EUX has no USERDATA).
for pat in SamsungNotes Notes40 SBrowser SmartThings; do
  F=$(find fw/tree -iname "*$pat*.apk" | head -1)
  if [ -n "$F" ]; then
    PKG=$("$AAPT2" dump packagename "$F" 2>/dev/null | head -1)
    if [ -n "$PKG" ] && [ ! -f "assets/apks/$PKG.apk" ] && [ ! -d "assets/apks/$PKG" ]; then
      mkdir -p "assets/apks/$PKG"; cp "$(dirname "$F")"/*.apk "assets/apks/$PKG/" 2>/dev/null || cp "$F" "assets/apks/$PKG/"
      echo "$PKG" >> assets/core-packages.txt
      echo "preload core: $PKG <- $F"
    fi
  else
    echo "preload MISSING $pat"
  fi
done
sort -u assets/core-packages.txt -o assets/core-packages.txt
ls assets/apks/ | wc -l; ls assets/permissions/ | wc -l; du -sh assets
# Free runner disk for build + emulator userdata (run45: emulator FATAL
# "Not enough space to create userdata partition" after harvest left the
# firmware trees and preload zips on disk).
sudo rm -rf fw/tree fw/lp fw/csctree fw/cscx fw/s26tree fw/s26lp /tmp/s26corezip /tmp/s26apps_apks.zip /tmp/corezip /tmp/apps_apks.zip 2>/dev/null || rm -rf fw/tree fw/lp fw/csctree fw/cscx fw/s26tree fw/s26lp /tmp/s26corezip /tmp/s26apps_apks.zip /tmp/corezip /tmp/apps_apks.zip 2>/dev/null || true
df -h . | tail -1
echo HARVEST_DONE
