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
# SELinux: debugfs-written files have no security.selinux xattr -> "unlabeled".
# With SELinux enforcing, derive_classpath cannot read bootclasspath.pb and
# zygote dies (run15 avc denials). Stamp the stock context on every write.
WORKABS=$PWD/$WORK
mkdir -p "$WORK/ctx"
python3 - "$WORK/ctx" <<'PYEOF'
import sys, os
for name, ctx in [("system_file","u:object_r:system_file:s0"),("vendor_file","u:object_r:vendor_file:s0"),("vendor_configs_file","u:object_r:vendor_configs_file:s0")]:
    open(os.path.join(sys.argv[1], name), "wb").write(ctx.encode() + b"\x00")
PYEOF
verify_size() { # img src dest
  local want got
  want=$(stat -c%s "$2")
  got=$(debugfs -R "stat $3" "$1" 2>/dev/null | awk '/User:/{for(i=1;i<=NF;i++) if($i=="Size:") print $(i+1)}' | head -1)
  [ "$want" = "$got" ] || { echo "VERIFY FAIL $3 want=$want got=${got:-none}"; exit 1; }
}
verify_ctx() { # img dest
  debugfs -R "ea_list $2" "$1" 2>/dev/null | grep -q "security.selinux" || { echo "CTX FAIL $2"; exit 1; }
}
putS() { # src dest [ctx]
  local ctx=${3:-system_file}
  dbgS "rm $2"; dbgS "write $1 $2"; dbgS "sif $2 mode 0100644"; dbgS "sif $2 uid 0"; dbgS "sif $2 gid 0"
  dbgS "ea_set -f $WORKABS/ctx/$ctx $2 security.selinux"
  verify_size "$SYSIMG" "$1" "$2"
}
putP() { # src dest [ctx]
  local ctx=${3:-system_file}
  dbgP "rm $2"; dbgP "write $1 $2"; dbgP "sif $2 mode 0100644"; dbgP "sif $2 uid 0"; dbgP "sif $2 gid 0"
  dbgP "ea_set -f $WORKABS/ctx/$ctx $2 security.selinux"
  verify_size "$PRODIMG" "$1" "$2"
}
mkdirP() { dbgP "mkdir $1"; dbgP "sif $1 mode 040755"; dbgP "ea_set -f $WORKABS/ctx/system_file $1 security.selinux"; }

echo "== 3. S26 apps -> product/priv-app =="
for apk in assets/apks/*.apk; do
  name=$(basename "$apk" .apk)
  case "$name" in com.samsung.android.wallpaper.res) continue;; esac
  mkdirP "/priv-app/$name"
  putP "$apk" "/priv-app/$name/$name.apk"
done
for d in assets/apks/*/; do
  [ -d "$d" ] || continue
  name=$(basename "$d")
  mkdirP "/priv-app/$name"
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

echo "== 5. media: audio (product) + bootanimation =="
# Stock google_apis has no /system/media; audio lives in product /media/audio.
for f in assets/media/audio/ringtones/SoundTheme/Galaxy/*.ogg; do putP "$f" "/media/audio/ringtones/$(basename "$f")"; done
for f in assets/media/audio/notifications/SoundTheme/Galaxy/*.ogg; do putP "$f" "/media/audio/notifications/$(basename "$f")"; done
for f in assets/media/audio/ui/*.ogg; do putP "$f" "/media/audio/ui/$(basename "$f")"; done
dbgS "mkdir /system/media"; dbgS "sif /system/media mode 040755"; dbgS "ea_set -f $WORKABS/ctx/system_file /system/media security.selinux"
putS assets/bootanim/bootanimation.zip "/system/media/bootanimation.zip"
dbgP "mkdir /media"; dbgP "ea_set -f $WORKABS/ctx/system_file /media security.selinux"
putP assets/bootanim/bootanimation.zip "/media/bootanimation.zip"
putP assets/bootanim/bootanimation.zip "/media/bootanimation-dark.zip"
verify_ctx "$PRODIMG" "/media/bootanimation.zip"

echo "== 6. default wallpaper inside framework-res.apk =="
debugfs -R "dump /system/framework/framework-res.apk $WORK/framework-res.apk" "$SYSIMG" 2>/dev/null
python3 - "$WORK/framework-res.apk" <<'PY'
import zipfile, sys, io, os, struct
from PIL import Image
src=sys.argv[1]
img=Image.open('assets/media/wallpapers/wallpaper_001.webp').convert('RGB')
buf=io.BytesIO(); img.save(buf,'PNG'); jpg=buf.getvalue()
zin=zipfile.ZipFile(src); zout=zipfile.ZipFile(src+'.new','w',zipfile.ZIP_STORED)
replaced=0
for item in zin.infolist():
    data=zin.read(item.filename)
    if 'default_wallpaper' in item.filename and item.filename.endswith(('.jpg','.png','.webp')): data=jpg; replaced+=1
    zi=zipfile.ZipInfo(item.filename, date_time=item.date_time)
    zi.compress_type=zipfile.ZIP_STORED
    zi.external_attr=item.external_attr
    # Align stored entries: resources.arsc data offset %4==0, .so %4096==0
    # (PackageManager/AssetManager require arsc stored+aligned for targetSdk>=30).
    align=0
    if item.filename=='resources.arsc': align=4
    elif item.filename.endswith('.so'): align=4096
    if align:
        off=zout.fp.tell()
        base=off+30+len(item.filename.encode())
        pad=(-(base+4))%align
        zi.extra=b'\xd9\x35'+struct.pack('<H',pad)+b'\x00'*pad
    zout.writestr(zi, data)
zout.close(); zin.close(); os.replace(src+'.new', src)
# verify arsc alignment
z=zipfile.ZipFile(src)
for i in z.infolist():
    if i.filename=='resources.arsc':
        hdr=30+len(i.filename.encode())+len(i.extra)
        print("arsc data offset mod4:", (i.header_offset+hdr)%4, "compress_type:", i.compress_type)
print("wallpaper replaced:", replaced)
PY
# The zip rewrite strips the APK signing block; PackageManager refuses to
# scan an unsigned framework-res (run19: "No APK Signature Scheme v2
# signature" -> android package missing -> system_server NPE loop).
# google_apis images are AOSP-testkey platform-signed; re-sign with testkey
# after verifying the stock cert really is the testkey.
APKSIGNER=$(command -v apksigner || ls "${ANDROID_HOME:-$HOME/Android/Sdk}"/build-tools/*/apksigner 2>/dev/null | tail -1)
[ -n "$APKSIGNER" ] || { echo "apksigner not found (install Android build-tools)"; exit 1; }
debugfs -R "dump /system/framework/framework-res.apk $WORK/framework-res.stock.apk" "$SYSIMG" >/dev/null 2>&1
STOCKCERT=$("$APKSIGNER" verify --print-certs "$WORK/framework-res.stock.apk" 2>/dev/null | grep -i "SHA-256 digest" | head -1 | awk '{print $NF}')
echo "stock framework-res cert: $STOCKCERT"
[ "$STOCKCERT" = "a40da80a59d170caa950cf15c18c454d47a39b26989d8b640ecd745ba71bf5dc" ] || { echo "stock framework-res is NOT testkey-signed; refusing to re-sign"; exit 1; }
"$APKSIGNER" sign --key keys/testkey.pk8 --cert keys/testkey.x509.pem --v1-signing-enabled false --v2-signing-enabled true --v3-signing-enabled true --out "$WORK/framework-res.signed.apk" "$WORK/framework-res.apk"
"$APKSIGNER" verify --print-certs "$WORK/framework-res.signed.apk" | head -3
mv "$WORK/framework-res.signed.apk" "$WORK/framework-res.apk"
putS "$WORK/framework-res.apk" "/system/framework/framework-res.apk"

echo "== 7. Samsung framework graft (system) =="
# samsung-framework.jar must be the FILTERED build (Samsung-only classes;
# 36,448 stock-duplicate classes stripped). The unfiltered Samsung framework
# shadows stock framework classes via the odrefresh boot-image extension and
# breaks system_server (run18: APEX arsc parse crash loop). Filtered jar is
# derived from S942BXXS7BZL3 framework.jar by baksmali/smali surgery
# (dexwork record: keep 7,067 classes, zero stock overlap).
if [ -f filtered/samsung-framework.jar ]; then
  cp filtered/samsung-framework.jar assets/framework/samsung-framework.jar
  echo "using pre-filtered samsung-framework.jar: $(sha256sum assets/framework/samsung-framework.jar)"
fi
python3 - "$SYSIMG" "$WORK" <<'PYEOF'
import subprocess, zipfile, struct, sys, os
img, W = sys.argv[1], sys.argv[2]
def dex_classes(data):
    if data[:4] != b'dex\n': return set()
    def u32(o): return struct.unpack_from('<I', data, o)[0]
    so_off=u32(60); tsize,toff=u32(64),u32(68); csize,coff=u32(96),u32(100)
    def gs(idx):
        so=u32(so_off+idx*4); p=so; ln=0; sh=0
        while True:
            b=data[p]; p+=1; ln|=(b&0x7f)<<sh; sh+=7
            if not b&0x80: break
        return data[p:p+ln].decode('utf-8','replace')
    types=[gs(u32(toff+i*4)) for i in range(tsize)]
    return {types[u32(coff+i*32)] for i in range(csize)}
def jar_classes(path):
    out=set(); z=zipfile.ZipFile(path)
    for n in z.namelist():
        if n.startswith('classes') and n.endswith('.dex'): out|=dex_classes(z.read(n))
    return out
stock=set()
for j in ["framework.jar","framework-graphics.jar","framework-location.jar","ext.jar","telephony-common.jar","voip-common.jar","ims-common.jar","framework-ondeviceintelligence-platform.jar"]:
    dst=os.path.join(W,"stock-"+j)
    subprocess.run(["debugfs","-R",f"dump /system/framework/{j} {dst}",img],capture_output=True)
    if os.path.exists(dst): stock|=jar_classes(dst)
sam=jar_classes("assets/framework/samsung-framework.jar")
overlap=sam&stock
print(f"samsung-framework classes={len(sam)} stock-overlap={len(overlap)}")
if overlap:
    print("UNFILTERED samsung-framework.jar detected, sample:", sorted(overlap)[:5]); sys.exit(1)
PYEOF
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
# Samsung jars: BOOTCLASSPATH (1) only, NOT DEX2OAT_BOOTCLASSPATH (3) — keeping
# them out of boot-image generation avoids duplicate-class hazards vs stock
# framework.jar; zygote loads them from dex at runtime.
d=open(f'{W}/bcp.pb','rb').read(); open(f'{W}/bcp.pb','wb').write(d+b''.join(entry(f"/system/framework/{j}",1) for j in jars))
d=open(f'{W}/sscp.pb','rb').read(); open(f'{W}/sscp.pb','wb').write(d+b''.join(entry(f"/system/framework/{j}",2) for j in jars))
print("classpath protobufs patched")
PYEOF
putS "$WORK/bcp.pb" "/system/etc/classpaths/bootclasspath.pb"
putS "$WORK/sscp.pb" "/system/etc/classpaths/systemserverclasspath.pb"
dbgS "rm /system/etc/classpaths/bootclasspath.pb.fsv_meta"
dbgS "rm /system/etc/classpaths/systemserverclasspath.pb.fsv_meta"

patch_props() { # img remote_path ctx keyprefix...
  local img=$1 rp=$2 ctx=$3; shift 3
  local tmp=$WORK/props.tmp
  debugfs -R "dump $rp $tmp" "$img" 2>/dev/null || return 0
  python3 - "$tmp" "$@" <<'PY'
import sys,re
p=sys.argv[1]; prefixes=sys.argv[2:]; x=open(p).read()
vals={'brand':'samsung','manufacturer':'samsung','model':'SM-S942B','name':'m1sxxx','device':'m1s'}
for pre in prefixes:
    for k,v in vals.items():
        key=f'{pre}.{k}'
        if re.search(rf'^{re.escape(key)}=',x,re.M): x=re.sub(rf'^{re.escape(key)}=.*$',f'{key}={v}',x,flags=re.M)
        else: x+=f'\n{key}={v}\n'
open(p,'w').write(x)
PY
  debugfs -w -R "rm $rp" "$img" >/dev/null 2>&1 || true
  debugfs -w -R "write $tmp $rp" "$img" >/dev/null 2>&1 || true
  debugfs -w -R "sif $rp mode 0100644" "$img" >/dev/null 2>&1 || true
  debugfs -w -R "ea_set -f $WORKABS/ctx/$ctx $rp security.selinux" "$img" >/dev/null 2>&1 || true
  verify_size "$img" "$tmp" "$rp"
}
# Partition-appropriate identity props only (vendor_init is denied setting
# ro.product.product.* from vendor build.prop; init derives ro.product.*).
patch_props "$PRODIMG" /etc/build.prop system_file ro.product.product ro.product
patch_props "$VENDIMG" /build.prop vendor_file ro.product.vendor
# Strip AVB from fstab: fs_mgr rejects any vbmeta key it cannot chain to the
# stock RSA4096 key, so mount /system without AVB (emulator-local image).
debugfs -R "dump /etc/fstab.ranchu $WORK/fstab.ranchu" "$VENDIMG" 2>/dev/null
sed -i 's/avb=vbmeta,//g; s/,avb=vbmeta//g' "$WORK/fstab.ranchu"
debugfs -w -R "rm /etc/fstab.ranchu" "$VENDIMG" 2>/dev/null
debugfs -w -R "write $WORK/fstab.ranchu /etc/fstab.ranchu" "$VENDIMG" 2>/dev/null
debugfs -w -R "sif /etc/fstab.ranchu mode 0100644" "$VENDIMG" 2>/dev/null
debugfs -w -R "ea_set -f $WORKABS/ctx/vendor_configs_file /etc/fstab.ranchu security.selinux" "$VENDIMG" 2>/dev/null
verify_size "$VENDIMG" "$WORK/fstab.ranchu" /etc/fstab.ranchu
verify_ctx "$VENDIMG" /etc/fstab.ranchu
debugfs -R "cat /etc/fstab.ranchu" "$VENDIMG" 2>/dev/null | grep -c avb || echo "fstab avb stripped"
echo "== 8b. SELinux context verification (critical files) =="
for f in /system/etc/classpaths/bootclasspath.pb /system/etc/classpaths/systemserverclasspath.pb /system/framework/framework-res.apk /system/framework/samsung-framework.jar /system/etc/fonts.xml /system/build.prop /system/media/bootanimation.zip; do verify_ctx "$SYSIMG" "$f"; done
for f in /media/bootanimation.zip /etc/build.prop; do verify_ctx "$PRODIMG" "$f"; done
echo "all critical contexts present"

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
