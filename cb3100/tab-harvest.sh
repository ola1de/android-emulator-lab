#!/usr/bin/env bash
# cb3100 Tab S12 Ultra harvest (runner-side): full APK inventory + scan for Dell stick Tab re-base.
# Mirrors s26/harvest.sh mechanics (samloader EUX) but harvests the FULL priv-app/app inventory.
set -euo pipefail
ROOT=$PWD
SAM=$ROOT/s26/tools/samloader; chmod +x "$SAM"
mkdir -p fw out/apks out/framework out/permissions out/media/wallpapers out/media/audio out/fonts
echo "== download firmware =="
"$SAM" download --model SM-X946B --region EUX --select ap --out-dir fw/ap 2>&1 | tail -2
"$SAM" download --model SM-X946B --region EUX --select userdata --out-dir fw/userdata 2>&1 | tail -2
ls -lh fw/ap fw/userdata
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
echo "== userdata core apps =="
mkdir -p fw/udx
tar -xf fw/userdata/USERDATA_*.tar.md5 -C fw/udx userdata.img.lz4 2>/dev/null || tar -xf fw/userdata/USERDATA_*.tar.md5 -C fw/udx
lz4 -dc fw/udx/userdata.img.lz4 > fw/userdata.img
rm -rf fw/userdata fw/udx
python3 s26/test/sparse2img.py fw/userdata.img fw/userdata-raw.img || cp fw/userdata.img fw/userdata-raw.img
rm -f fw/userdata.img
mkdir -p fw/udmnt
sudo mount -o loop,ro fw/userdata-raw.img fw/udmnt
cat fw/udmnt/apk_list_userdata.txt 2>/dev/null | head -80 > out/userdata-apk-list.txt || true
AAPT2=$(ls $ANDROID_HOME/build-tools/*/aapt2 2>/dev/null | tail -1)
KEEP="ClockPackage SamsungCalendar SecCalculator_R Notes40_Removable SBrowser VoiceNote_5.0 SmartReminder SmartThings Tips SamsungNotes"
mkdir -p /tmp/corezip
if sudo test -f fw/udmnt/pdp_bkup/apps_apks.zip; then
  sudo cp fw/udmnt/pdp_bkup/apps_apks.zip /tmp/apps_apks.zip
  for d in $KEEP; do unzip -o -q /tmp/apps_apks.zip "*/$d/*.apk" "$d/*.apk" -d /tmp/corezip 2>/dev/null || true; done
fi
: > out/core-packages.txt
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
done < fw/udmnt/apk_list_userdata.txt
sort -u out/core-packages.txt -o out/core-packages.txt
sudo umount fw/udmnt || true
rm -f fw/userdata-raw.img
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
