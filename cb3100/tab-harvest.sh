#!/usr/bin/env bash
# cb3100 Tab S12 Ultra harvest (runner-side): full APK inventory + scan for Dell stick Tab re-base.
# Mirrors s26/harvest.sh mechanics (samloader EUX) but harvests the FULL priv-app/app inventory.
set -euo pipefail
ROOT=$PWD
SAM=$ROOT/s26/tools/samloader; chmod +x "$SAM"
mkdir -p fw out/apks out/framework out/permissions out/media/wallpapers out/media/audio out/fonts
echo "== download firmware =="
"$SAM" download --model SM-X946B --region EUX --select ap --out-dir fw/ap 2>&1 | tail -2
# Tab firmware has no USERDATA component (bl/ap/cp/csc/home_csc) — core preload apps ride in CSC.
"$SAM" download --model SM-X946B --region EUX --select csc --out-dir fw/csc 2>&1 | tail -2 || echo "csc download failed (core apps may be absent)"
ls -lh fw/ap fw/csc 2>/dev/null || ls -lh fw/ap
echo "== extract AP super =="
mkdir -p fw/apx fw/lp
tar -xf fw/ap/AP_*.tar.md5 -C fw/apx super.img.lz4 2>/dev/null || tar -xf fw/ap/AP_*.tar.md5 -C fw/apx
lz4 -dc fw/apx/super.img.lz4 > fw/super.img
rm -rf fw/ap fw/apx
python3 s26/build/lpunpack.py fw/super.img fw/lp
rm -f fw/super.img fw/lp/vendor*.img fw/lp/odm*.img fw/lp/*_b.img fw/lp/system_dlkm*.img fw/lp/vendor_dlkm*.img
ls -lh fw/lp; df -h . | tail -1
mkdir -p fw/tree
for part in system product system_ext; do
  img=fw/lp/${part}_a.img; [ -f "$img" ] || img=fw/lp/${part}.img
  echo "extract $part from $img"
  fsck.erofs --extract=fw/tree/$part "$img" >/dev/null 2>&1 || fsck.erofs --extract=fw/tree/$part "$img"
  rm -f "$img"
done
SYS=fw/tree/system/system; PROD=fw/tree/product; SYSEXT=fw/tree/system_ext/system_ext
grep -E "^(ro\.build\.fingerprint|ro\.product\.model|ro\.product\.device|ro\.product\.name|ro\.build\.id|ro\.build\.version\.incremental|ro\.product\.brand|ro\.product\.manufacturer)=" $SYS/build.prop > out/identity.txt 2>/dev/null || true
cat out/identity.txt
echo "== inventory =="
find fw/tree -path "*priv-app*" -name "*.apk" | sed 's|fw/tree/||' | sort > out/priv-app-inventory.txt
find fw/tree -path "*system/app*" -name "*.apk" | sed 's|fw/tree/||' | sort > out/app-inventory.txt
wc -l out/priv-app-inventory.txt out/app-inventory.txt
echo "== copy candidate APKs (all priv-app + system/app + product app) =="
find fw/tree \( -path "*priv-app/*" -o -path "*system/app/*" -o -path "*product/app/*" -o -path "*system_ext/app/*" \) -name "*.apk" | while read -r apk; do
  base=$(basename "$apk")
  [ -f "out/apks/$base" ] || cp "$apk" "out/apks/$base"
done
ls out/apks | wc -l; du -sh out/apks
echo "== CSC core apps (Tab has no USERDATA) =="
mkdir -p fw/udx fw/udmnt
if ls fw/csc/CSC_*.tar.md5 >/dev/null 2>&1; then
  tar -tf fw/csc/CSC_*.tar.md5 | head -20
  tar -xf fw/csc/CSC_*.tar.md5 -C fw/udx 2>/dev/null || true
  ls -lh fw/udx | head
  # CSC carries cache.img (ext4) with omc/pdp content; mount it.
  for img in fw/udx/cache.img fw/udx/*.img; do
    [ -f "$img" ] || continue
    case "$img" in *.lz4) lz4 -dc "$img" > fw/cache-raw.img;; *) cp "$img" fw/cache-raw.img;; esac
    break
  done
  if [ -f fw/cache-raw.img ]; then
    sudo mount -o loop,ro fw/cache-raw.img fw/udmnt 2>/dev/null || echo "cache mount failed"
    sudo find fw/udmnt -maxdepth 3 2>/dev/null | head -60 || true
    sudo find fw/udmnt -name "apk_list*" 2>/dev/null | head
  fi
fi
APKLIST=$(sudo find fw/udmnt -name "apk_list_userdata.txt" 2>/dev/null | head -1)
[ -n "$APKLIST" ] && sudo cat "$APKLIST" | head -80 > out/userdata-apk-list.txt || echo "no apk_list in CSC" > out/userdata-apk-list.txt
cat out/userdata-apk-list.txt | head -20
AAPT2=$(ls $ANDROID_HOME/build-tools/*/aapt2 2>/dev/null | tail -1)
KEEP="ClockPackage SamsungCalendar SecCalculator_R Notes40_Removable SBrowser VoiceNote_5.0 SmartReminder SmartThings Tips SamsungNotes"
mkdir -p /tmp/corezip
APPSZIP=$(sudo find fw/udmnt -name "apps_apks.zip" 2>/dev/null | head -1)
if [ -n "$APPSZIP" ]; then
  sudo cp "$APPSZIP" /tmp/apps_apks.zip
  for d in $KEEP; do unzip -o -q /tmp/apps_apks.zip "*/$d/*.apk" "$d/*.apk" -d /tmp/corezip 2>/dev/null || true; done
fi
: > out/core-packages.txt
if [ -n "$APKLIST" ]; then
sudo cat "$APKLIST" > /tmp/apklist.txt
while IFS= read -r line; do
  line=${line%$'\r'}; dir=$(basename "$(dirname "$line")")
  case " $KEEP " in *" $dir "*) ;; *) continue;; esac
  src=""
  for cand in "fw/udmnt/pdp_bkup$line" "fw/udmnt$line" "fw/udmnt/kpp$line"; do sudo test -f "$cand" && src="$cand" && break; done
  [ -z "$src" ] && src=$(find /tmp/corezip -path "*/$dir/*.apk" 2>/dev/null | head -1)
  [ -z "$src" ] && src=$(sudo find fw/udmnt -path "*/$dir/*.apk" 2>/dev/null | head -1)
  [ -z "$src" ] && { echo "core MISSING $dir"; continue; }
  sudo cp "$src" /tmp/core.apk
  pkg=$("$AAPT2" dump packagename /tmp/core.apk 2>/dev/null | head -1)
  [ -z "$pkg" ] && { echo "core NOPKG $dir"; continue; }
  mkdir -p "out/apks-core/$pkg"
  sudo cp "$(dirname "$src")"/*.apk "out/apks-core/$pkg/" 2>/dev/null || cp /tmp/core.apk "out/apks-core/$pkg/"
  echo "$pkg" >> out/core-packages.txt; echo "core: $pkg <- $src"
done < /tmp/apklist.txt
else
  echo "no apk_list — searching CSC tree directly for KEEP dirs"
  for d in $KEEP; do sudo find fw/udmnt -path "*/$d/*.apk" 2>/dev/null | head -3; done
fi
sort -u out/core-packages.txt -o out/core-packages.txt
sudo umount fw/udmnt 2>/dev/null || true
rm -f fw/cache-raw.img
cat out/core-packages.txt
echo "== framework + permissions + media =="
ls $SYS/framework/*.jar 2>/dev/null | xargs -n1 basename | sort > out/framework-jars.txt || true
for j in saiv.jar samsungkeystoreutils.jar semcontextservice.jar semextendedformat.jar semmediatranscoder.jar com.samsung.device.jar; do
  f=$(find fw/tree -name "$j" | head -1); [ -n "$f" ] && cp "$f" out/framework/ && echo "jar $j" || echo "jar MISSING $j"
done
cp $SYS/etc/permissions/*.xml out/permissions/ 2>/dev/null || true
cp $SYS/etc/floating_feature.xml out/floating_feature.xml 2>/dev/null || true
cp $SYS/fonts/Samsung*.ttf out/fonts/ 2>/dev/null || true
cp -r $SYS/media/audio/* out/media/audio/ 2>/dev/null || true
WR=$(find fw/tree -iname "*wallpaper*res*.apk" | head -1)
[ -n "$WR" ] && unzip -o -q -j "$WR" "res/*wallpaper*.webp" "res/*dex_wallpaper*.webp" -d out/media/wallpapers/ 2>/dev/null || true
ls out/media/wallpapers/ | head -30; ls out/permissions | wc -l; du -sh out
echo "== scan APKs =="
mkdir -p scanin
cp out/apks/*.apk scanin/ 2>/dev/null || true
find out/apks-core -name "*.apk" -exec cp {} scanin/ \; 2>/dev/null || true
python3 cb3100/scan_apks.py scanin out/tab-scan.json || echo "SCAN FAILED"
ls -lh out/tab-scan.json 2>/dev/null || true
echo TAB_HARVEST_DONE
