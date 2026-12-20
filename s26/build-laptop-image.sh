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
echo "== 2. grow system +1200M, product +3200M =="
# Product additions (52 Samsung apps ~1.6GB + media) overflowed the old
# +1600M grow: debugfs write then creates size-only hollow files
# (Blockcount 0, reads as zeros) — run29/31 privapp XML parse failure.
grow() { local img=$1 add=$2; e2fsck -fy "$img" >/dev/null 2>&1 || true; local cur=$(dumpe2fs -h "$img" 2>/dev/null | awk '/Block count/{print $3}'); resize2fs "$img" $((cur+add)); }
grow "$SYSIMG" 307200
# Tab harvest-all Samsung apps: product needs room for ~4-5G of APKs + media
# (run31 lesson: debugfs write on a full fs makes hollow files silently).
grow "$PRODIMG" 1638400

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
  local want got blocks
  want=$(stat -c%s "$2")
  got=$(debugfs -R "stat $3" "$1" 2>/dev/null | awk '/User:/{for(i=1;i<=NF;i++) if($i=="Size:") print $(i+1)}' | head -1)
  [ "$want" = "$got" ] || { echo "VERIFY FAIL $3 want=$want got=${got:-none}"; exit 1; }
  # debugfs write on a full filesystem creates a hollow file (size set,
  # zero blocks, reads as NULs) without failing — check blocks + content.
  blocks=$(debugfs -R "stat $3" "$1" 2>/dev/null | awk '/Blockcount:/{print $2}' | head -1)
  if [ "$want" -gt 0 ] && [ "${blocks:-0}" = "0" ]; then echo "VERIFY FAIL $3 hollow file (size $want, 0 blocks) — filesystem full?"; exit 1; fi
  if [ "$want" -lt 8388608 ]; then
    debugfs -R "dump $3 /tmp/vfy-back" "$1" >/dev/null 2>&1
    cmp -s "$2" /tmp/vfy-back || { echo "VERIFY FAIL $3 content mismatch"; exit 1; }
  fi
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
mkdirS() { dbgS "mkdir $1"; dbgS "sif $1 mode 040755"; dbgS "ea_set -f $WORKABS/ctx/system_file $1 security.selinux"; }

echo "== 3. Tab apps -> product/priv-app =="
# Auto-patch: any harvested APK declaring a stock platform sharedUserId
# (android.uid.*) would be skipped by the guard below; generate a
# sharedUserId-stripped testkey variant in-build (SecSettings is 113MB -
# too large to commit; ClockPack android.uid.systemui, run49 NOT_INSTALLED).
mkdir -p patched
BT=$(ls -d ${ANDROID_HOME:-$HOME/Android/Sdk}/build-tools/*/ 2>/dev/null | tail -1)
if [ -n "$BT" ] && [ -f tools/patch_apk.py ]; then
  python3 - <<'PY' > /tmp/needs-patch.txt
import zipfile, glob, struct, os
def axml_strings(data):
    out=[]
    if len(data)<8: return out
    try:
        ctype, hsize, size = struct.unpack_from('<HHI', data, 8)
        if ctype != 0x0001: return out
        scount, stylecount, flags, sstart, styles = struct.unpack_from('<IIIII', data, 16)
        utf8 = bool(flags & 0x100)
        offs = [struct.unpack_from('<I', data, 36+i*4)[0] for i in range(scount)]
        base = 8 + sstart
        for o in offs:
            p = base + o
            if utf8:
                def rd(p):
                    b=data[p]
                    return (((b&0x7f)<<8)|data[p+1], p+2) if b & 0x80 else (b, p+1)
                _, p = rd(p); ln, p = rd(p)
                out.append(data[p:p+ln].decode('utf-8','replace'))
            else:
                ln = struct.unpack_from('<H', data, p)[0]; p+=2
                if ln & 0x8000:
                    ln = ((ln&0x7fff)<<16)|struct.unpack_from('<H', data, p)[0]; p+=2
                out.append(data[p:p+ln*2].decode('utf-16-le','replace'))
    except Exception:
        pass
    return out
def shared_user(apk):
    try:
        z=zipfile.ZipFile(apk); data=z.read('AndroidManifest.xml')
    except Exception:
        return None
    strs=axml_strings(data)
    if 'sharedUserId' not in strs: return None
    idx=strs.index('sharedUserId')
    off=8
    while off+8 <= len(data):
        ctype, hsize, csize = struct.unpack_from('<HHI', data, off)
        if csize<=0: break
        if ctype==0x0102:
            attrstart, attrsize, attrcount = struct.unpack_from('<HHH', data, off+24)
            aoff = off + 16 + attrstart
            for i in range(attrcount):
                ns, name, raw, tsize, res0, dtype, val = struct.unpack_from('<IIiHBBI', data, aoff+i*attrsize)
                if name==idx:
                    if raw!=-1: return strs[raw]
                    if dtype==0x03: return strs[val]
                    return '(typed)'
        off += csize
    return None
SAFE = {'android.uid.bixby.client','android.uid.honeyboard'}
# Packages needing extra privileged permissions inserted (privapp allowlist
# then grants them). RoleManager.getRoleHoldersAsUser SecurityException
# killed Settings + launcher (runs 49/51); RoleManager lives in an APEX jar
# and cannot be patched, so grant GET_ROLE_HOLDERS instead.
PERMS_MAP = {
 'com.android.settings': 'android.permission.INTERACT_ACROSS_USERS,android.permission.INTERACT_ACROSS_USERS_FULL,android.permission.ACCESS_KEYGUARD_SECURE_STORAGE,android.permission.GET_ROLE_HOLDERS,android.permission.MANAGE_ROLE_HOLDERS,android.permission.USE_BIOMETRIC_INTERNAL',
 'com.sec.android.app.launcher': 'android.permission.GET_ROLE_HOLDERS,android.permission.MANAGE_ROLE_HOLDERS,android.permission.MANAGE_ACTIVITY_TASKS,android.permission.READ_FRAME_BUFFER',
 'com.sec.android.sdhms': 'android.permission.INTERACT_ACROSS_USERS,android.permission.INTERACT_ACROSS_USERS_FULL',
}
# Components whose android:permission must be stripped so other grafted
# apps can bind them (MDEService's signature permission denied the
# testkey-signed Settings in run52).
SVC_MAP = {
 'com.samsung.android.smartsuggestions': 'MDEService',
}
def samsung_ns(su):
    return su.startswith('com.samsung.') or su.startswith('com.sec.') or su in SAFE
for apk in sorted(glob.glob('assets/apks/*.apk') + glob.glob('assets/apks/*/*.apk')):
    base = os.path.basename(apk)[:-4]
    pkgname = os.path.basename(os.path.dirname(apk)) if os.path.dirname(apk) != 'assets/apks' else base
    if os.path.exists(f'patched/{pkgname}.apk'): continue
    su = shared_user(apk)
    if (su and not samsung_ns(su)) or pkgname in PERMS_MAP or pkgname in SVC_MAP:
        print(f'{pkgname}|{apk}|{su or "-"}|{PERMS_MAP.get(pkgname, "")}|{SVC_MAP.get(pkgname, "")}')
PY
  while IFS='|' read -r pkg apk su perms svc; do
    [ -n "$pkg" ] || continue
    echo "auto-patch: $pkg ($su) <- $apk"
    EXTRA=""
    if [ -n "$perms" ]; then EXTRA="--add-perms $perms"; fi
    if [ -n "$svc" ]; then EXTRA="$EXTRA --strip-service-permission $svc"; fi
    PATCH_ZIPALIGN=$BT/zipalign PATCH_APKSIGNER=$BT/apksigner python3 tools/patch_apk.py "$apk" "patched/$pkg.apk" $EXTRA || echo "auto-patch FAILED: $pkg"
  done < /tmp/needs-patch.txt
else
  echo "auto-patch skipped: build-tools or tools/patch_apk.py missing"
fi
# sharedUserId guard: Samsung packages declaring stock platform shared users
# (android.uid.system/shared/calendar/...) with Samsung certs fatal at boot
# (run23: shared-user signature mismatch). Skip them unless a patched/
# sharedUserId-stripped variant exists. Samsung-only shared users are safe.
python3 - <<'PY'
import zipfile, glob, struct, os
def axml_strings(data):
    out=[]
    if len(data)<8: return out
    try:
        ctype, hsize, size = struct.unpack_from('<HHI', data, 8)
        if ctype != 0x0001: return out
        scount, stylecount, flags, sstart, styles = struct.unpack_from('<IIIII', data, 16)
        utf8 = bool(flags & 0x100)
        offs = [struct.unpack_from('<I', data, 36+i*4)[0] for i in range(scount)]
        base = 8 + sstart
        for o in offs:
            p = base + o
            if utf8:
                def rd(p):
                    b=data[p]
                    return (((b&0x7f)<<8)|data[p+1], p+2) if b & 0x80 else (b, p+1)
                _, p = rd(p); ln, p = rd(p)
                out.append(data[p:p+ln].decode('utf-8','replace'))
            else:
                ln = struct.unpack_from('<H', data, p)[0]; p+=2
                if ln & 0x8000:
                    ln = ((ln&0x7fff)<<16)|struct.unpack_from('<H', data, p)[0]; p+=2
                out.append(data[p:p+ln*2].decode('utf-16-le','replace'))
    except Exception:
        pass
    return out
def shared_user(apk):
    try:
        z=zipfile.ZipFile(apk); data=z.read('AndroidManifest.xml')
    except Exception:
        return None
    strs=axml_strings(data)
    if 'sharedUserId' not in strs: return None
    idx=strs.index('sharedUserId')
    off=8
    while off+8 <= len(data):
        ctype, hsize, csize = struct.unpack_from('<HHI', data, off)
        if csize<=0: break
        if ctype==0x0102:
            attrstart, attrsize, attrcount = struct.unpack_from('<HHH', data, off+24)
            aoff = off + 16 + attrstart
            for i in range(attrcount):
                ns, name, raw, tsize, res0, dtype, val = struct.unpack_from('<IIiHBBI', data, aoff+i*attrsize)
                if name==idx:
                    if raw!=-1: return strs[raw]
                    if dtype==0x03: return strs[val]
                    return '(typed)'
        off += csize
    return None
SAFE = {'android.uid.bixby.client','android.uid.honeyboard'}
def samsung_ns(su):
    return su.startswith('com.samsung.') or su.startswith('com.sec.') or su in SAFE
skip = []
for apk in sorted(glob.glob('assets/apks/*.apk') + glob.glob('assets/apks/*/*.apk')):
    base = os.path.basename(apk)[:-4]
    pkgname = os.path.basename(os.path.dirname(apk)) if os.path.dirname(apk) != 'assets/apks' else base
    su = shared_user(apk)
    # Any non-Samsung shared user (android.uid.*, android.media, ...) already
    # exists on stock with Google's cert -> signature mismatch fatal (run40 mtp).
    if su and not samsung_ns(su):
        if os.path.exists(f'patched/{pkgname}.apk'):
            print(f'sharedUser guard: {pkgname} uses patched variant ({su})')
        else:
            skip.append(pkgname)
            print(f'sharedUser guard: SKIP {pkgname} ({su})')
    if pkgname.startswith('com.android.providers.') and pkgname != 'com.android.providers.calendar':
        pass
open('/tmp/shareduser-skip.txt','w').write('\n'.join(sorted(set(skip))) + '\n')
print('sharedUser skip list:', sorted(set(skip)))
PY
SKIP_PKGS=$(cat /tmp/shareduser-skip.txt 2>/dev/null | tr '\n' ' ')
# Excluded entirely: setup wizard grabs HOME and crash-loops (runs 51/52);
# imsservice NCDFEs on the absent RCS HistoryLog jar; sve service create
# fails. All three only pollute frames and burn CPU on the emulator.
EXCLUDE_PKGS="com.sec.android.app.SecSetupWizard com.sec.imsservice com.sec.sve com.sec.android.sdhms com.sec.android.app.bluetoothagent"
for apk in assets/apks/*.apk; do
  name=$(basename "$apk" .apk)
  # com.android.providers.calendar: Samsung build duplicates the stock
  # package name with a different cert + android.uid.calendar shared user
  # (run23-class fatal: shared-user signature mismatch). Stock provider stays.
  case "$name" in com.samsung.android.wallpaper.res|com.android.providers.calendar) continue;; esac
  case " $EXCLUDE_PKGS " in *" $name "*) echo "excluded: $name"; continue;; esac
  case " $SKIP_PKGS " in *" $name "*) echo "skip sharedUser: $name"; continue;; esac
  # patched/<pkg>.apk: sharedUserId stripped + testkey re-signed variants for
  # Samsung packages whose shared user collides with stock platform-signed
  # shared users (android.uid.system / android.uid.shared).
  if [ -f "patched/$name.apk" ]; then apk="patched/$name.apk"; echo "patched: $name"; fi
  mkdirP "/priv-app/$name"
  putP "$apk" "/priv-app/$name/$name.apk"
done
for d in assets/apks/*/; do
  [ -d "$d" ] || continue
  name=$(basename "$d")
  case " $EXCLUDE_PKGS " in *" $name "*) echo "excluded: $name"; continue;; esac
  case " $SKIP_PKGS " in *" $name "*) echo "skip sharedUser: $name"; continue;; esac
  mkdirP "/priv-app/$name"
  if [ -f "patched/$name.apk" ]; then putP "patched/$name.apk" "/priv-app/$name/$name.apk"; echo "patched: $name"; continue; fi
  for apk in "$d"*.apk; do putP "$apk" "/priv-app/$name/$(basename "$apk")"; done
done

echo "== 3b. Samsung Settings replaces stock SettingsGoogle =="
# Stock com.android.settings = /system_ext/priv-app/SettingsGoogle. When the
# patched (sharedUserId-stripped, testkey) SecSettings is installed into
# product priv-app above, remove the stock copy so Samsung Settings is the
# only com.android.settings. debugfs rm of absent paths is harmless.
if [ -f patched/com.android.settings.apk ]; then
  SYSEXTIMG="$WORK/lp/system_ext.img"
  if [ -f "$SYSEXTIMG" ]; then
    debugfs -w -R "rm /priv-app/SettingsGoogle/SettingsGoogle.apk" "$SYSEXTIMG" >/dev/null 2>&1 || true
    debugfs -w -R "rm /system_ext/priv-app/SettingsGoogle/SettingsGoogle.apk" "$SYSEXTIMG" >/dev/null 2>&1 || true
    echo "stock SettingsGoogle removal attempted (system_ext)"
# Google Digital Wellbeing crash-loops on the graft and its dialog pollutes
# every frame; Samsung devices use Samsung's own wellbeing surfaces.
debugfs -w -R "rm /priv-app/WellbeingPrebuilt/WellbeingPrebuilt.apk" "$PRODIMG" >/dev/null 2>&1 || true
debugfs -w -R "rm /priv-app/Wellbeing/Wellbeing.apk" "$PRODIMG" >/dev/null 2>&1 || true
debugfs -w -R "rm /app/Wellbeing/Wellbeing.apk" "$PRODIMG" >/dev/null 2>&1 || true
echo "Wellbeing removal attempted (product)"
  fi
  dbgS "rm /system/priv-app/Settings/Settings.apk"
  dbgS "rm /system/priv-app/SettingsGoogle/SettingsGoogle.apk"
  dbgP "rm /priv-app/Settings/Settings.apk"
  dbgP "rm /priv-app/SettingsGoogle/SettingsGoogle.apk"
else
  echo "no patched SecSettings yet - stock SettingsGoogle stays (AOSP Settings)"
fi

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

echo "== 6. default wallpaper (framework-res left stock) =="
# framework-res.apk must stay byte-identical stock: any rewrite strips its
# v2 signing block and PackageManager refuses to scan it (run19: "No APK
# Signature Scheme v2 signature" -> android package missing -> system_server
# NPE loop). The stock platform cert (301aa3cb...) is Google's emulator key,
# not the AOSP testkey, so re-signing is not an option either. The S26
# wallpaper is applied at first boot instead (1-SETUP.bat / test script:
# cmd wallpaper set, falling back to seeding /data wallpaper files).
python3 - <<'PY'
from PIL import Image
import os
img=Image.open('assets/media/wallpapers/wallpaper_001.webp').convert('RGB')
img.save('assets/media/wallpapers/default_wallpaper.png','PNG')
print("default_wallpaper.png written", img.size)
if os.path.exists('assets/media/wallpapers/dex_wallpaper_001.webp'):
    img=Image.open('assets/media/wallpapers/dex_wallpaper_001.webp').convert('RGB')
    img.save('assets/media/wallpapers/dex_wallpaper.png','PNG')
    print("dex_wallpaper.png written", img.size)
PY
# (PNG ships in the pack / test assets and is pushed via adb at setup;
#  no product copy needed.)

echo "== 7. Samsung framework graft (system) =="
# samsung-framework.jar must be the FILTERED build (Samsung-only classes;
# stock-duplicate classes stripped). The unfiltered Samsung framework
# shadows stock framework classes via the odrefresh boot-image extension and
# breaks system_server (run18: APEX arsc parse crash loop). Filtered jar is
# derived from X946BXXS3AZL3 framework.jar by baksmali/smali surgery
# (dexwork filter_framework.py; zero stock overlap asserted below).
if [ -f filtered/samsung-framework.jar ]; then
  cp filtered/samsung-framework.jar assets/framework/samsung-framework.jar
  echo "using pre-filtered samsung-framework.jar: $(sha256sum assets/framework/samsung-framework.jar)"
fi
# Hiddenapi: Samsung apps run in the app domain here, so blacklist/
# greylist-max framework members fail linking (run49: DeviceStateManager
# <init> killed One UI Home). Flip every Samsung jar's hiddenapi modifiers
# to whitelist via baksmali/smali (byte-level flag rewriting corrupted the
# section header — run50). samsung-framework.jar is pre-flipped locally.
if [ -f tools/unhide_jar.py ] && [ -d tools/smali3 ]; then
  JAVA_BIN=$(command -v java || echo "$ANDROID_HOME/../jre/bin/java")
  for j in assets/framework/*.jar; do
    [ "$(basename "$j")" = "samsung-framework.jar" ] && continue
    python3 tools/unhide_jar.py "$j" "$JAVA_BIN" tools/smali3 || echo "unhide FAILED for $j (continuing)"
  done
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
# Stub-patched stock jars: Samsung apps reference Samsung-added members on
# stock classes (e.g. Configuration.semDisplayDeviceType) that the filtered
# Samsung jar cannot provide (duplicate classes stripped). patched-framework/
# holds stock jars with stub fields/methods for every missing member
# (stubwork analysis; run32 launcher NoSuchFieldError root cause). Framework
# jars are not APK-signed; odrefresh recompiles the boot image on first boot.
if [ -d patched-framework ]; then
  for j in patched-framework/*.jar; do
    putS "$j" "/system/framework/$(basename "$j")"
    echo "stub-patched stock jar: $(basename "$j")"
  done
fi
for x in assets/permissions/*.xml; do putS "$x" "/system/etc/permissions/$(basename "$x")"; done
# Priv-app allowlists are partition-scoped: product priv-apps need their
# allowlist entries in /product/etc/permissions (run24 fatal: 385 missing
# pairs at onSystemReady). Ship Samsung's privapp XMLs + the generated
# s26 allowlist (from run24's authoritative missing-pairs list) there too.
# Product image has only ~123 free inodes (912 total), so the privapp
# allowlist ships as ONE merged file. It is generated from the APK manifests
# themselves (every uses-permission of every grafted priv-app), which is
# complete by construction — extracting pairs from the run24 fatal log missed
# entries where logcat wrapped lines (run28 still fataled).
python3 - <<'PY'
import glob, re, zipfile, struct
from collections import defaultdict
perms = defaultdict(set)
def harvest_xml(path):
    x = open(path, encoding='utf-8', errors='replace').read()
    for m in re.finditer(r'<privapp-permissions package="([^"]+)">(.*?)</privapp-permissions>', x, re.S):
        for p in re.findall(r'<permission name="([^"]+)"', m.group(2)):
            perms[m.group(1)].add(p)
for f in sorted(glob.glob('assets/permissions/privapp-permissions*.xml')): harvest_xml(f)
def manifest_perms(data):
    def u16(o): return struct.unpack_from('<H', data, o)[0]
    def u32(o): return struct.unpack_from('<I', data, o)[0]
    sp = u32(12); sc, fl, so = u32(16), u32(24), u32(28); utf8 = bool(fl & 0x100)
    offs = [u32(36+i*4) for i in range(sc)]; base = 8+so
    def gs(i):
        if i < 0 or i >= sc: return None
        p = base+offs[i]
        if utf8:
            ln = data[p]; p += 1
            if ln & 0x80: p += 1
            l2 = data[p]; p += 1
            if l2 & 0x80: l2 = ((l2 & 0x7f) << 8) | data[p]; p += 1
            return data[p:p+l2].decode('utf-8', 'replace')
        ln = u16(p); p += 2
        if ln & 0x8000: ln = ((ln & 0x7fff) << 16) | u16(p); p += 2
        return data[p:p+ln*2].decode('utf-16-le', 'replace')
    pkg = None; out = set(); pos = 8+sp
    while pos+8 <= len(data):
        t, sz = u16(pos), u32(pos+4)
        if sz <= 0: break
        if t == 0x0102:
            el = gs(u32(pos+20))
            a_s, a_sz, a_c = u16(pos+24), u16(pos+26), u16(pos+28)
            attrs = {}
            for i in range(a_c):
                a = pos+16+a_s+i*a_sz
                attrs[gs(u32(a+4))] = gs(u32(a+8)) if u32(a+8) != 0xFFFFFFFF else None
            if el == 'manifest': pkg = attrs.get('package')
            elif el in ('uses-permission', 'uses-permission-sdk-23', 'uses-permission-sdk-m'):
                if attrs.get('name'): out.add(attrs['name'])
        pos += sz
    return pkg, out
for apk in sorted(glob.glob('assets/apks/*.apk') + glob.glob('assets/apks/*/*.apk') + glob.glob('patched/*.apk')):
    try:
        z = zipfile.ZipFile(apk)
        pkg, ps = manifest_perms(z.read('AndroidManifest.xml'))
        if pkg: perms[pkg] |= ps
    except Exception as e:
        print('manifest parse skip', apk, e)
pkgs = sorted(perms)
CHUNK = 17
n = 0
for i in range(0, len(pkgs), CHUNK):
    n += 1
    lines = ['<?xml version="1.0" encoding="utf-8"?>', '<permissions>']
    for pkg in pkgs[i:i+CHUNK]:
        lines.append(f'    <privapp-permissions package="{pkg}">')
        for p in sorted(perms[pkg]): lines.append(f'        <permission name="{p}"/>')
        lines.append('    </privapp-permissions>')
    lines.append('</permissions>')
    open(f'/tmp/privapp-permissions-s26-{n:02d}.xml', 'w').write('\n'.join(lines) + '\n')
print('merged privapp allowlist:', len(perms), 'packages,', sum(len(v) for v in perms.values()), 'permissions,', n, 'chunk files')
PY
# Run29: the single 460KB product copy failed XML parse on-device ("No start
# tag found") while the identical system copy parsed. Ship small chunks and
# verify every product copy by dumping it back and hash-comparing.
for f in /tmp/privapp-permissions-s26-*.xml; do
  putP "$f" "/etc/permissions/$(basename "$f")"
  putS "$f" "/system/etc/permissions/$(basename "$f")"
  debugfs -R "dump /etc/permissions/$(basename "$f") /tmp/back-$(basename "$f")" "$PRODIMG" 2>&1 | tail -2
  if ! cmp -s "$f" "/tmp/back-$(basename "$f")"; then
    echo "PRIVAPP VERIFY FAIL $(basename "$f")"
    ls -l "$f" "/tmp/back-$(basename "$f")" 2>&1
    sha256sum "$f" "/tmp/back-$(basename "$f")" 2>&1
    head -c 200 "/tmp/back-$(basename "$f")" 2>&1; echo
    debugfs -R "stat /etc/permissions/$(basename "$f")" "$PRODIMG" 2>&1 | head -12
    debugfs -R "ea_list /etc/permissions/$(basename "$f")" "$PRODIMG" 2>&1 | head -5
    exit 1
  fi
done
python3 -c "
import glob, xml.dom.minidom
for f in sorted(glob.glob('/tmp/back-privapp-permissions-s26-*.xml')): xml.dom.minidom.parse(f)
print('privapp chunks verified: content + XML parse OK')"
putS assets/floating_feature.xml "/system/etc/floating_feature.xml"
# Camera feature data for Samsung Camera FeatureLoader (/system/cameradata)
if [ -d assets/cameradata ]; then
  mkdirS "/system/cameradata"
  find assets/cameradata -type d | awk '{print length, $0}' | sort -n | cut -d' ' -f2- | while IFS= read -r d; do
    [ "$d" = "assets/cameradata" ] || mkdirS "/system/cameradata/${d#assets/cameradata/}"
  done
  find assets/cameradata -type f | while IFS= read -r f; do
    putS "$f" "/system/cameradata/${f#assets/cameradata/}"
  done
fi
# CSC feature files for SemCscFeature consumers (Camera etc.)
if [ -d assets/csc-files ]; then
  mkdirS "/system/etc/csc"
  mkdirP "/etc/csc"
  for f in assets/csc-files/*.xml; do
    [ -f "$f" ] || continue
    putS "$f" "/system/etc/csc/$(basename "$f")"
    putP "$f" "/etc/csc/$(basename "$f")"
  done
fi

echo "== 8. identity props: system + product + vendor =="
# Identity from harvested Tab firmware (assets/identity.txt), Tab S12 Ultra defaults.
ID_MODEL=SM-X946B; ID_DEVICE=gts12ultra; ID_NAME=gts12ultraxxx; ID_ONEUI=90000; ID_INCREMENTAL=X946BXXS3AZL3
if [ -f assets/identity.txt ]; then
  v=$(grep -m1 '^ro.product.model=' assets/identity.txt | cut -d= -f2) || true; [ -n "$v" ] && ID_MODEL=$v
  v=$(grep -m1 '^ro.product.device=' assets/identity.txt | cut -d= -f2) || true; [ -n "$v" ] && ID_DEVICE=$v
  v=$(grep -m1 '^ro.product.name=' assets/identity.txt | cut -d= -f2) || true; [ -n "$v" ] && ID_NAME=$v
  v=$(grep -m1 '^ro.build.version.oneui=' assets/identity.txt | cut -d= -f2) || true; [ -n "$v" ] && ID_ONEUI=$v
  v=$(grep -m1 '^ro.build.version.incremental=' assets/identity.txt | cut -d= -f2) || true; [ -n "$v" ] && ID_INCREMENTAL=$v
fi
echo "identity: model=$ID_MODEL device=$ID_DEVICE name=$ID_NAME oneui=$ID_ONEUI incremental=$ID_INCREMENTAL"
export ID_MODEL ID_DEVICE ID_NAME
debugfs -R "dump /system/build.prop $WORK/sys-build.prop" "$SYSIMG" 2>/dev/null
sed -i "s|^ro.build.display.id=.*|ro.build.display.id=$ID_INCREMENTAL|; s|^ro.build.version.incremental=.*|ro.build.version.incremental=$ID_INCREMENTAL|" "$WORK/sys-build.prop"
cat >> "$WORK/sys-build.prop" <<EOF
ro.product.system.brand=samsung
ro.product.system.manufacturer=samsung
ro.product.system.model=$ID_MODEL
ro.product.system.name=$ID_NAME
ro.product.system.device=$ID_DEVICE
ro.build.version.oneui=$ID_ONEUI
ro.build.version.sem=3701
ro.build.version.sep=170000
ro.build.version.sep=180000
ro.config.ringtone=ACH_Over_the_Horizon_2026.ogg
ro.config.notification_sound=ACH_Galaxy_Bells.ogg
ro.config.alarm_alert=ACH_Morning_Xylophone.ogg
persist.sys.s26_laptop=1
persist.sys.tab_laptop=1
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
import os
vals={'brand':'samsung','manufacturer':'samsung','model':os.environ.get('ID_MODEL','SM-X946B'),'name':os.environ.get('ID_NAME','gts12ultraxxx'),'device':os.environ.get('ID_DEVICE','gts12ultra')}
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
