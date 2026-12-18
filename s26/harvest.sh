#!/usr/bin/env bash
# Runner-side S26 component harvest: downloads S26 firmware (AP+USERDATA) via samloader,
# extracts EROFS trees, copies components into assets/ for build-laptop-image.sh.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$PWD
SAM=$ROOT/tools/samloader; chmod +x "$SAM"
mkdir -p fw assets/apks assets/fonts assets/media/wallpapers assets/media/audio assets/framework assets/permissions assets/bootanim

echo "== download firmware =="
"$SAM" download --model SM-S942B --region ECT --select ap --out-dir fw/ap 2>&1 | tail -2
"$SAM" download --model SM-S942B --region ECT --select userdata --out-dir fw/userdata 2>&1 | tail -2
ls -lh fw/ap fw/userdata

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
LIST

echo "== harvest USERDATA core apps =="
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
echo "-- userdata root --"; ls -la fw/udmnt
echo "-- apk_list_userdata.txt --"; cat fw/udmnt/apk_list_userdata.txt 2>/dev/null | head -80
echo "-- all apks in userdata --"; find fw/udmnt -name "*.apk" 2>/dev/null | head -120
echo "-- pdp_bkup --"; find fw/udmnt/pdp_bkup -maxdepth 3 2>/dev/null | head -60
echo "-- kpp --"; find fw/udmnt/kpp -maxdepth 3 2>/dev/null | head -40
AAPT2=$(ls $ANDROID_HOME/build-tools/*/aapt2 2>/dev/null | tail -1)
: > assets/core-packages.txt
for pat in Calculator ClockPackage SecCalendar SamsungNotes SBrowser VoiceRecorder SecVoiceRecorder Messaging Messages SecEmail Email Reminder GalaxyStore SamsungMembers SmartThings; do
  while IFS= read -r apk; do
    pkg=$("$AAPT2" dump packagename "$apk" 2>/dev/null | head -1)
    [ -n "$pkg" ] || continue
    dir=$(dirname "$apk")
    mkdir -p "assets/apks/$pkg"
    cp "$dir"/*.apk "assets/apks/$pkg/" 2>/dev/null || cp "$apk" "assets/apks/$pkg/"
    echo "$pkg" >> assets/core-packages.txt
    echo "core: $pkg <- $apk"
  done < <(find fw/udmnt -iname "*$pat*.apk" 2>/dev/null | head -3)
# fallback: scan every apk in userdata, keep known core packages
while IFS= read -r apk; do
  pkg=$("$AAPT2" dump packagename "$apk" 2>/dev/null | head -1)
  case "$pkg" in
    com.sec.android.app.calculator|com.sec.android.app.clockpackage|com.samsung.android.calendar|com.samsung.android.app.notes|com.sec.android.app.sbrowser|com.sec.android.app.voicenote|com.samsung.android.messaging|com.samsung.android.email.provider|com.samsung.android.app.reminder|com.sec.android.app.myfiles)
      dir=$(dirname "$apk"); mkdir -p "assets/apks/$pkg"; cp "$dir"/*.apk "assets/apks/$pkg/" 2>/dev/null || cp "$apk" "assets/apks/$pkg/"
      echo "$pkg" >> assets/core-packages.txt; echo "core-fallback: $pkg <- $apk";;
  esac
done < <(find fw/udmnt -name "*.apk" 2>/dev/null)
done
sort -u assets/core-packages.txt -o assets/core-packages.txt
sudo umount fw/udmnt || true
rm -f fw/userdata-raw.img
cat assets/core-packages.txt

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
ls assets/apks/ | wc -l; ls assets/permissions/ | wc -l; du -sh assets
echo HARVEST_DONE
