#!/usr/bin/env bash
# S26-on-laptop image builder v2 — reproducible pipeline.
# Base: Google google_apis API 37.0 x86_64 emulator image (GPT disk: vbmeta+super).
# Injects genuine S26 components (assets/) into system+product logical partitions,
# rebuilds super (build/lpmake.py), GPT disk (build/mkgpt.py), disabled-AVB vbmeta
# (avbtool flags=3 + matching VerifiedBootParams digest), patched ramdisk bootclasspath.
set -euo pipefail
cd "$(dirname "$0")"
BASE_ZIP=base/x86_64-37.0_r08.zip
WORK=build/work
OUT=build/out/system-images/android-37.0/google_apis/x86_64
mkdir -p "$WORK" "$OUT"
LP=~/workspace/s26-port/tools/lpunpack.py
[ -f "$LP" ] || LP=build/lpunpack.py

echo "== 1. unpack base, extract super, unpack logical partitions =="
rm -rf "$WORK/base" "$WORK/lp"; mkdir -p "$WORK/base" "$WORK/lp"
unzip -o -q "$BASE_ZIP" -d "$WORK/base"
BASEDIR="$WORK/base/x86_64"
dd if="$BASEDIR/system.img" of="$WORK/super-stock.img" bs=512 skip=4096 status=none
python3 "$LP" "$WORK/super-stock.img" "$WORK/lp" >/dev/null
ls -lh "$WORK/lp"

SYSIMG="$WORK/lp/system.img"; PRODIMG="$WORK/lp/product.img"; VENDIMG="$WORK/lp/vendor.img"
echo "== 2. grow system +600M, product +1600M =="
grow() { local img=$1 add=$2; e2fsck -fy "$img" >/dev/null 2>&1 || true; local cur=$(dumpe2fs -h "$img" 2>/dev/null | awk '/Block count/{print $3}'); resize2fs "$img" $((cur+add)); }
grow "$SYSIMG" 153600
grow "$PRODIMG" 409600

dbgS() { debugfs -w -R "$1" "$SYSIMG" >/dev/null 2>&1 || true; }
dbgP() { debugfs -w -R "$1" "$PRODIMG" >/dev/null 2>&1 || true; }
putS() { dbgS "rm $2"; dbgS "write $1 $2"; dbgS "sif $2 mode 0100644"; dbgS "sif $2 uid 0"; dbgS "sif $2 gid 0"; }
putP() { dbgP "rm $2"; dbgP "write $1 $2"; dbgP "sif $2 mode 0100644"; dbgP "sif $2 uid 0"; dbgP "sif $2 gid 0"; }

echo "== 3. S26 apps -> product/priv-app =="
for apk in assets/apks/*.apk; do
  name=$(basename "$apk" .apk)
  case "$name" in com.samsung.android.wallpaper.res) continue;; esac
  dbgP "mkdir /priv-app/$name"
  putP "$apk" "/priv-app/$name/$name.apk"
done
for d in assets/apks/*/; do
  [ -d "$d" ] || continue
  name=$(basename "$d")
  dbgP "mkdir /priv-app/$name"
  for apk in "$d"*.apk; do putP "$apk" "/priv-app/$name/$(basename "$apk")"; done
done

echo "== 4. fonts + fonts.xml (system) =="
for f in assets/fonts/*.ttf; do putS "$f" "/system/fonts/$(basename "$f")"; done
debugfs -R "dump /system/etc/fonts.xml $WORK/fonts.xml" "$SYSIMG" 2>/dev/null
python3 - "$WORK/fonts.xml" <<'PY'
import sys
p=sys.argv[1]; x=open(p).read()
inject='''<family name="sans-serif">
        <font weight="400" style="normal">SamsungOneUI-Regular.ttf</font>
        <font weight="700" style="normal">SamsungOneUI-Regular.ttf</font>
'''
assert '<family name="sans-serif">' in x
x=x.replace('<family name="sans-serif">', inject, 1)
open(p,'w').write(x)
PY
putS "$WORK/fonts.xml" "/system/etc/fonts.xml"

echo "== 5. media: audio + bootanimation (system) =="
for f in assets/media/audio/ringtones/SoundTheme/Galaxy/*.ogg; do putS "$f" "/system/media/audio/ringtones/$(basename "$f")"; done
for f in assets/media/audio/notifications/SoundTheme/Galaxy/*.ogg; do putS "$f" "/system/media/audio/notifications/$(basename "$f")"; done
for f in assets/media/audio/ui/*.ogg; do putS "$f" "/system/media/audio/ui/$(basename "$f")"; done
putS assets/bootanim/bootanimation.zip "/system/media/bootanimation.zip"
putP assets/bootanim/bootanimation.zip "/media/bootanimation.zip"
putP assets/bootanim/bootanimation.zip "/media/bootanimation-dark.zip"

echo "== 6. default wallpaper inside framework-res.apk =="
debugfs -R "dump /system/framework/framework-res.apk $WORK/framework-res.apk" "$SYSIMG" 2>/dev/null
python3 - "$WORK/framework-res.apk" <<'PY'
import zipfile, sys, io, os
from PIL import Image
src=sys.argv[1]
img=Image.open('assets/media/wallpapers/wallpaper_001.webp').convert('RGB')
buf=io.BytesIO(); img.save(buf,'PNG'); jpg=buf.getvalue()
zin=zipfile.ZipFile(src); zout=zipfile.ZipFile(src+'.new','w',zipfile.ZIP_STORED)
replaced=0
for item in zin.infolist():
    data=zin.read(item.filename)
    if 'default_wallpaper' in item.filename and item.filename.endswith(('.jpg','.png','.webp')): data=jpg; replaced+=1
    zout.writestr(item, data)
zout.close(); zin.close(); os.replace(src+'.new', src)
print("wallpaper replaced:", replaced)
PY
putS "$WORK/framework-res.apk" "/system/framework/framework-res.apk"

echo "== 7. Samsung framework graft (system) =="
for j in assets/framework/*.jar; do putS "$j" "/system/framework/$(basename "$j")"; done
for x in assets/permissions/*.xml; do putS "$x" "/system/etc/permissions/$(basename "$x")"; done
putS assets/floating_feature.xml "/system/etc/floating_feature.xml"

echo "== 8. identity props: system + product + vendor =="
debugfs -R "dump /system/build.prop $WORK/sys-build.prop" "$SYSIMG" 2>/dev/null
cat >> "$WORK/sys-build.prop" <<'EOF'
ro.product.system.brand=samsung
ro.product.system.manufacturer=samsung
ro.product.system.model=SM-S942B
ro.product.system.name=m1sxxx
ro.product.system.device=m1s
ro.build.version.oneui=90000
ro.build.version.sep=180000
ro.config.ringtone=ACH_Over_the_Horizon_2026.ogg
ro.config.notification_sound=ACH_Galaxy_Bells.ogg
ro.config.alarm_alert=ACH_Morning_Xylophone.ogg
persist.sys.s26_laptop=1
EOF
putS "$WORK/sys-build.prop" "/system/build.prop"
# Samsung jars into bootclasspath + systemserverclasspath protobufs (modern classpath mechanism)
debugfs -R "dump /system/etc/classpaths/bootclasspath.pb $WORK/bcp.pb" "$SYSIMG" 2>/dev/null
debugfs -R "dump /system/etc/classpaths/systemserverclasspath.pb $WORK/sscp.pb" "$SYSIMG" 2>/dev/null
python3 - "$WORK" <<'PYEOF'
import sys
W=sys.argv[1]
def ve(n):
    out=b''
    while True:
        b=n&0x7f; n>>=7
        if n: out+=bytes([b|0x80])
        else: out+=bytes([b]); break
    return out
def entry(path,typ):
    body=b'\x0a'+ve(len(path))+path.encode()+b'\x10'+ve(typ)
    return b'\x0a'+ve(len(body))+body
jars=["samsung-framework.jar","semcontextservice.jar","semextendedformat.jar","semmediatranscoder.jar","semwifi-service.jar","com.samsung.android.semtelephonesdk.framework-v1.jar","com.samsung.android.ibs.framework-v1.jar","com.samsung.bbc.jar","samsungkeystoreutils.jar"]
d=open(f'{W}/bcp.pb','rb').read(); open(f'{W}/bcp.pb','wb').write(d+b''.join(entry(f"/system/framework/{j}",t) for j in jars for t in (1,3)))
d=open(f'{W}/sscp.pb','rb').read(); open(f'{W}/sscp.pb','wb').write(d+b''.join(entry(f"/system/framework/{j}",2) for j in jars))
print("classpath protobufs patched")
PYEOF
putS "$WORK/bcp.pb" "/system/etc/classpaths/bootclasspath.pb"
putS "$WORK/sscp.pb" "/system/etc/classpaths/systemserverclasspath.pb"
dbgS "rm /system/etc/classpaths/bootclasspath.pb.fsv_meta"
dbgS "rm /system/etc/classpaths/systemserverclasspath.pb.fsv_meta"

patch_props() { # img remote_path
  local img=$1 rp=$2 tmp=$WORK/props.tmp
  debugfs -R "dump $rp $tmp" "$img" 2>/dev/null || return 0
  python3 - "$tmp" <<'PY'
import sys,re
p=sys.argv[1]; x=open(p).read()
subs={'ro.product.vendor.brand':'samsung','ro.product.vendor.manufacturer':'samsung','ro.product.vendor.model':'SM-S942B','ro.product.vendor.name':'m1sxxx','ro.product.vendor.device':'m1s','ro.product.product.brand':'samsung','ro.product.product.manufacturer':'samsung','ro.product.product.model':'SM-S942B','ro.product.product.name':'m1sxxx','ro.product.product.device':'m1s','ro.product.brand':'samsung','ro.product.manufacturer':'samsung','ro.product.model':'SM-S942B','ro.product.name':'m1sxxx','ro.product.device':'m1s'}
for k,v in subs.items():
    if re.search(rf'^{re.escape(k)}=',x,re.M): x=re.sub(rf'^{re.escape(k)}=.*$',f'{k}={v}',x,flags=re.M)
    else: x+=f'\n{k}={v}\n'
open(p,'w').write(x)
PY
  debugfs -w -R "rm $rp" "$img" >/dev/null 2>&1 || true
  debugfs -w -R "write $tmp $rp" "$img" >/dev/null 2>&1 || true
  debugfs -w -R "sif $rp mode 0100644" "$img" >/dev/null 2>&1 || true
}
patch_props "$PRODIMG" /etc/build.prop
patch_props "$VENDIMG" /build.prop
# Strip AVB from fstab: fs_mgr rejects any vbmeta key it cannot chain to the
# stock RSA4096 key, so mount /system without AVB (emulator-local image).
debugfs -R "dump /etc/fstab.ranchu $WORK/fstab.ranchu" "$VENDIMG" 2>/dev/null
sed -i 's/avb=vbmeta,//g; s/,avb=vbmeta//g' "$WORK/fstab.ranchu"
debugfs -w -R "rm /etc/fstab.ranchu" "$VENDIMG" 2>/dev/null
debugfs -w -R "write $WORK/fstab.ranchu /etc/fstab.ranchu" "$VENDIMG" 2>/dev/null
debugfs -w -R "sif /etc/fstab.ranchu mode 0100644" "$VENDIMG" 2>/dev/null
debugfs -R "cat /etc/fstab.ranchu" "$VENDIMG" 2>/dev/null | grep -c avb || echo "fstab avb stripped"

echo "== 9. vbmeta (testkey-signed, AVB flags 3) + VerifiedBootParams =="
# fs_mgr rejects unsigned (NONE) vbmeta, and libavb only verifies RSA keys
# with exponent 65537 (the AOSP testkey has e=3 and fails verification).
# Sign with a locally generated e=65537 RSA2048 key.
if [ ! -f build/s26_vbmeta_key.pk8 ]; then
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -outform DER -out build/s26_vbmeta_key.pk8 2>/dev/null
fi
python3 build/avbtool.py make_vbmeta_image --algorithm SHA256_RSA2048 --key build/s26_vbmeta_key.pk8 --flags 3 --padding_size 4096 --output "$WORK/vbmeta.img"
DIGEST=$(python3 build/avbtool.py calculate_vbmeta_digest --image "$WORK/vbmeta.img")
python3 build/avbtool.py extract_public_key --key build/s26_vbmeta_key.pk8 --output "$WORK/testkey.avbpubkey"
PKDIGEST=$(sha1sum "$WORK/testkey.avbpubkey" | cut -d' ' -f1)
SIZE=$(python3 - "$WORK/vbmeta.img" <<'PYEOF'
import struct, sys
d=open(sys.argv[1],'rb').read(256)
auth_size, aux_size = struct.unpack('>QQ', d[12:28])
print(256 + auth_size + aux_size)
PYEOF
)
cat > "$OUT/VerifiedBootParams.textproto" <<EOF
major_version: 2
param: "androidboot.vbmeta.size=$SIZE"
param: "androidboot.vbmeta.hash_alg=sha256"
param: "androidboot.vbmeta.digest=$DIGEST"
param: "androidboot.vbmeta.public_key_digest=$PKDIGEST"
EOF
echo "vbmeta digest $DIGEST size $SIZE pubkey_sha1 $PKDIGEST"

echo "== 10. rebuild super + GPT disk =="
python3 build/lpmake.py "$WORK/super-new.img" \
  system="$SYSIMG" system_dlkm="$WORK/lp/system_dlkm.img" system_ext="$WORK/lp/system_ext.img" \
  product="$PRODIMG" vendor="$VENDIMG"
python3 "$LP" --info "$WORK/super-new.img" | head -n 30
python3 build/mkgpt.py "$BASEDIR/system.img" "$WORK/vbmeta.img" "$WORK/super-new.img" "$OUT/system.img"
# standalone vendor.img: stock file is a GPT disk (vendor partition @LBA2048);
# the emulator reads fstab.ranchu from it for the DT fstab. Rebuild GPT-wrapped.
python3 - "$BASEDIR/vendor.img" "$VENDIMG" "$OUT/vendor.img" <<'PYEOF'
import sys
stock=open(sys.argv[1],'rb').read()
ext4=open(sys.argv[2],'rb').read()
total=len(stock); sec=512
out=bytearray(total)
out[0:34*sec]=stock[0:34*sec]                       # protective MBR + GPT header + entries
out[total-33*sec:total]=stock[total-33*sec:total]   # backup entries + header
out[2048*sec:2048*sec+len(ext4)]=ext4
open(sys.argv[3],'wb').write(out)
print("vendor.img GPT-wrapped:", total, "bytes, ext4", len(ext4))
PYEOF

echo "== 11. ramdisk bootclasspath graft =="
cp "$BASEDIR/ramdisk.img" "$OUT/ramdisk.img"  # stock ramdisk: classpath graft lives in system classpaths protobufs

echo "== 12. copy remaining base files =="
for f in "$BASEDIR"/*; do b=$(basename "$f"); [ -f "$OUT/$b" ] || cp -r "$f" "$OUT/$b"; done
find "$OUT" -maxdepth 1 -type f -exec sha256sum {} + | tee build/out/SHA256SUMS.txt
echo "BUILD_DONE"
