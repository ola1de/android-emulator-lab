#!/usr/bin/env bash
# cb3100 lab test driver v2 — runs INSIDE the GitHub Actions runner.
#
# Boots the S26 live image in QEMU/KVM as a UNIVERSAL USB stick would boot:
# USB mass-storage boot device, squashfs live system + persistence overlay,
# LUKS-encrypted persistence (user decision 19 Dec 2026: encrypted default),
# per-PC profiles, and dual-OS coexistence checks against a fake Windows
# internal disk. Captures Linux-side frames via QEMU monitor screendump and
# Android-side frames via adb screencap, then records per-app verdicts.
#
# Profiles (same stick image + persistence moved between "PCs"):
#   A   Fleex-class: Dell Chromebook 3100 DMI, 4 GB, 2 vCPU, virtio-gpu
#       1366x768. Full app sweep. LUKS boot (GRUB entry 1).
#   B   Second-PC simulation: generic HP DMI, 8 GB, 4 vCPU (qemu64),
#       std VGA 1920x1080, different MAC. Same persistence: markers from A
#       must be present; per-PC profile must differ. LAB SIMULATION ONLY —
#       the real second-PC test is the user's ProBook.
#   A2  Reboot on A hardware: WRONG passphrase first (retry prompt must
#       appear, no brick), then correct passphrase; markers must survive.
#   NP  No-persistence GRUB entry (4): must boot WITHOUT unlocking LUKS,
#       fresh state, persistence stays locked/unmounted.
#   A3  Persistence entry again: markers intact after NP (NP touched nothing).
#   S   Safe-graphics GRUB entry (2) on B hardware with plain persistence:
#       software-rendering path must still reach S26 home.
#   FT  Fallthrough: USB absent, internal disk only — firmware must fall
#       through to the internal disk's boot stub (OVMF simulation; real
#       MrChromebox NVRAM behaviour is the user's Dell test).
#
# Smoke mode: stock Debian live ISO on profile A hardware via USB boot;
# proves harness plumbing (QEMU/KVM/screendump/GRUB driving/frame
# progression). Smoke pass requires the frame to PROGRESS past GRUB —
# a non-blank GRUB menu is not a boot proof (v1 false-pass, run 50455145535).
#
# Failure policy: `set -uo pipefail`, deliberately NO `set -e`. Per-app and
# per-profile failures never kill the run; evidence is always produced.
# Exit 1 only for harness-fatal conditions (no image, QEMU cannot start).
#
# Base-image contract (LAB_MODE build; coordinator patches base):
#   - GRUB entries: 0 Universal kiosk, 1 LUKS persistence, 2 Safe graphics,
#     3 Fallback desktop, 4 No-persistence. console=tty0 + ttyS0,115200.
#   - LAB_MODE adds: sshd, lab-only account lab/lab (passwordless sudo),
#     CB3100_READY serial marker when kiosk is up, adb forward guest
#     5555 -> Waydroid container, s26-mount-windows-ro helper (NTFS RO).
#   - Per-PC probe writes /home/s26/.local/share/s26/pc-profile.json
#     (hardware, display, rtc_mode, stick speed tier).
#   - Live system: squashfs + overlay; persistence partition labelled
#     "persistence" (plain ext4, or LUKS2 wrapping ext4 with that label).
# The harness creates its OWN lab persistence disks (plain + LUKS2,
# argon2id, ephemeral lab passphrase) so unlock evidence does not depend on
# base-side provisioning. Lab passphrase is never a user secret.
#
# Environment (set by workflow):
#   MODE smoke|full, IMAGE_PATH, PROFILE_MATRIX a-only|a-b|full,
#   BOOT_VIA usb|virtio, APP_LIST, APK_DIR, LUKS_LAB_PASSPHRASE,
#   WAYDROID_OTA_SYSTEM/VENDOR, SYSTEM_TYPE, OUT_DIR

set -uo pipefail

MODE="${MODE:-smoke}"
IMAGE_PATH="${IMAGE_PATH:-}"
PROFILE_MATRIX="${PROFILE_MATRIX:-full}"
BOOT_VIA="${BOOT_VIA:-usb}"
APP_LIST="${APP_LIST:-default}"
APK_DIR="${APK_DIR:-cb3100/apks}"
LUKS_PASS="${LUKS_LAB_PASSPHRASE:-cb3100-lab-pass}"
OUT_DIR="${OUT_DIR:-cb3100-out}"
SHOTS="$OUT_DIR/shots"; LOGS="$OUT_DIR/logs"
mkdir -p "$SHOTS" "$LOGS"
VERDICTS="$OUT_DIR/verdicts.json"
MAIN_LOG="$LOGS/lab-test.log"
SSH_PORT=2222; ADB_PORT=5555
MARKER_TOKEN="CB3100-PRIVATE-$(date +%s)-${GITHUB_RUN_ID:-local}"
OPEN_TOKEN="CB3100-OPEN-$(date +%s)-${GITHUB_RUN_ID:-local}"
WRONG_PASS="wrong-pass-000"

log() { echo "[$(date -u +%H:%M:%S)] $*" | tee -a "$MAIN_LOG"; }
now_s() { date +%s; }
elapsed() { echo $(( $(now_s) - $1 )); }

# --- verdicts.json via python (bash never hand-writes JSON) ----------------
python3 - "$VERDICTS" <<'PYEOF'
import json, sys
json.dump({"run": {}, "profiles": {}, "encryption": {}, "coexistence": {},
           "persistence": {}, "isolation": {}, "two_version": {}, "apps": []}, open(sys.argv[1], "w"), indent=2)
PYEOF
jset() { # section key value(string)
  python3 - "$VERDICTS" "$1" "$2" "$3" <<'PYEOF'
import json, sys
p, sec, k, v = sys.argv[1:5]
d = json.load(open(p)); d.setdefault(sec, {})[k] = v
json.dump(d, open(p, "w"), indent=2)
PYEOF
}
jsetp() { # profile key value(string)
  python3 - "$VERDICTS" "$1" "$2" "$3" <<'PYEOF'
import json, sys
p, prof, k, v = sys.argv[1:5]
d = json.load(open(p)); d["profiles"].setdefault(prof, {})[k] = v
json.dump(d, open(p, "w"), indent=2)
PYEOF
}
jsetn() { # section key numeric-value
  python3 - "$VERDICTS" "$1" "$2" "$3" <<'PYEOF'
import json, sys
p, sec, k = sys.argv[1:4]
try: v = float(sys.argv[4]); v = int(v) if v == int(v) else v
except Exception: v = sys.argv[4]
d = json.load(open(p)); d.setdefault(sec, {})[k] = v
json.dump(d, open(p, "w"), indent=2)
PYEOF
}
jsetpn() { # profile key numeric-value
  python3 - "$VERDICTS" "$1" "$2" "$3" <<'PYEOF'
import json, sys
p, prof, k = sys.argv[1:4]
try: v = float(sys.argv[4]); v = int(v) if v == int(v) else v
except Exception: v = sys.argv[4]
d = json.load(open(p)); d["profiles"].setdefault(prof, {})[k] = v
json.dump(d, open(p, "w"), indent=2)
PYEOF
}
jset run mode "$MODE"; jset run image_path "$IMAGE_PATH"
jset run profile_matrix "$PROFILE_MATRIX"; jset run boot_via "$BOOT_VIA"
jset run waydroid_ota_system "${WAYDROID_OTA_SYSTEM:-}"
jset run waydroid_ota_vendor "${WAYDROID_OTA_VENDOR:-}"
jset run system_type "${SYSTEM_TYPE:-}"
jset run marker_token "$MARKER_TOKEN"
jset run open_token "$OPEN_TOKEN"
jset isolation design "Two personas on one stick (user decision 19 Dec 07:39-07:40 WAT): S26 Private = LUKS persistence (GRUB entry 1), S26 Open = plain persistence (GRUB entry 0), separate apps/accounts/files; exFAT shared is the ONLY bridge and is unencrypted/not-private. Lab disks are small (6G/6G/1G) — isolation mechanics proven, capacity split (Private 28G/Open 20G/Shared 8G default, pending) not proven by lab sizes."
jset run started_utc "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
jset run tiers_note "Lab profiles simulate Tier 1/2 x86_64 UEFI PCs only. Tier 3 (ARM, 32-bit, USB-boot-locked) cannot boot and is not lab-provable. Lab timings use software rendering (llvmpipe/swiftshader) and runner CPUs — not Fleex GPU numbers. Never read a lab pass as 'works on any PC'."
jset run luks_note "Lab LUKS volume uses a documented ephemeral lab passphrase (harness-created). The user's real passphrase is set by him at stick setup and never enters the lab."

DEFAULT_APPS="com.sec.android.app.launcher,com.sec.android.gallery3d,com.sec.android.app.myfiles,com.samsung.android.app.contacts,com.samsung.android.dialer,com.sec.android.daemonapp,com.samsung.android.honeyboard,com.samsung.android.app.sketchbook,com.samsung.android.app.moments,com.samsung.android.app.soundpicker,com.samsung.android.app.smartcapture,com.samsung.android.smartmirroring,com.samsung.android.visionintelligence,com.samsung.android.video,com.sec.android.app.magnifier,com.samsung.android.themestore,com.sec.android.app.samsungapps,com.sec.android.app.camera,com.samsung.android.dynamiclock,com.samsung.android.app.clipboardedge,com.samsung.android.privacydashboard,com.sec.android.app.soundalive,com.sec.hearingadjust,com.samsung.android.bixby.agent"
[ "$APP_LIST" = "default" ] || [ -z "$APP_LIST" ] && APP_LIST="$DEFAULT_APPS"
jset run app_list "$APP_LIST"

if [ -z "$IMAGE_PATH" ] || [ ! -f "$IMAGE_PATH" ]; then
  log "FATAL: IMAGE_PATH '$IMAGE_PATH' missing"
  jset run harness fatal-no-image; exit 1
fi
case "${IMAGE_KIND:-}" in iso|disk) ;; *) case "$IMAGE_PATH" in *.iso) IMAGE_KIND=iso ;; *) IMAGE_KIND=disk ;; esac ;; esac
jset run image_kind "$IMAGE_KIND"
log "mode=$MODE image=$IMAGE_PATH kind=$IMAGE_KIND matrix=$PROFILE_MATRIX boot_via=$BOOT_VIA"
ls -lh "$IMAGE_PATH" | tee -a "$MAIN_LOG"
qemu-system-x86_64 --version | head -1 | tee -a "$MAIN_LOG"

OVMF_CODE=""; OVMF_VARS_SRC=""
for c in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd; do [ -f "$c" ] && OVMF_CODE="$c" && break; done
for v in /usr/share/OVMF/OVMF_VARS_4M.fd /usr/share/OVMF/OVMF_VARS.fd; do [ -f "$v" ] && OVMF_VARS_SRC="$v" && break; done
jset run ovmf_code "${OVMF_CODE:-none-bios-fallback}"
log "OVMF: ${OVMF_CODE:-none}"

# ===========================================================================
# Lab disks: persistence (plain + LUKS), Windows-like internal, exFAT shared
# ===========================================================================
PERSIST_PLAIN="$OUT_DIR/persistence-plain.img"
PERSIST_LUKS="$OUT_DIR/persistence-luks.img"
INTERNAL_IMG="$OUT_DIR/internal-windows.img"
SHARED_IMG="$OUT_DIR/shared-exfat.img"
INTERNAL_HASH_BEFORE=""

make_plain_persistence() {
  [ -f "$PERSIST_PLAIN" ] && return 0
  log "creating S26 Open persistence disk (ext4, label s26open)"
  truncate -s 6G "$PERSIST_PLAIN"
  mkfs.ext4 -q -L s26open "$PERSIST_PLAIN" >>"$MAIN_LOG" 2>&1 || return 1
  jset two_version open_label "s26open"
  printf '/ union\n' > /tmp/persistence.conf
  debugfs -w -R "write /tmp/persistence.conf persistence.conf" "$PERSIST_PLAIN" >>"$MAIN_LOG" 2>&1 || return 1
  debugfs -R "cat persistence.conf" "$PERSIST_PLAIN" 2>/dev/null | tee -a "$MAIN_LOG"
}

make_luks_persistence() {
  [ -f "$PERSIST_LUKS" ] && return 0
  log "creating LUKS2 persistence disk (argon2id, iter-time 2000ms target)"
  truncate -s 6G "$PERSIST_LUKS"
  printf '%s' "$LUKS_PASS" | cryptsetup luksFormat --batch-mode --type luks2 \
    --pbkdf argon2id --iter-time 2000 --key-file - "$PERSIST_LUKS" >>"$MAIN_LOG" 2>&1 || return 1
  printf '%s' "$LUKS_PASS" | sudo cryptsetup open --key-file - "$PERSIST_LUKS" cb3100persist >>"$MAIN_LOG" 2>&1 || return 1
  sudo mkfs.ext4 -q -L s26priv /dev/mapper/cb3100persist >>"$MAIN_LOG" 2>&1
  jset two_version private_label "s26priv (LUKS2 inner ext4)"
  printf '/ union\n' > /tmp/persistence.conf
  sudo debugfs -w -R "write /tmp/persistence.conf persistence.conf" /dev/mapper/cb3100persist >>"$MAIN_LOG" 2>&1
  sudo cryptsetup close cb3100persist >>"$MAIN_LOG" 2>&1
  cryptsetup luksDump "$PERSIST_LUKS" > "$LOGS/luks-header.txt" 2>&1 || true
  grep -iE "PBKDF|Time cost|Memory|Threads" "$LOGS/luks-header.txt" | tee -a "$MAIN_LOG" || true
  jset encryption luks_pbkdf "argon2id iter-time=2000ms (harness-created lab volume)"
}

make_internal_disk() {
  [ -f "$INTERNAL_IMG" ] && return 0
  log "creating Windows-like internal disk (GPT: ESP stub + NTFS WINDOWS)"
  truncate -s 2G "$INTERNAL_IMG"
  if command -v sgdisk >/dev/null 2>&1; then
    sgdisk -Z "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1
    sgdisk -n 1:2048:+64M -t 1:EF00 -c 1:"EFI System" "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1
    sgdisk -n 2:0:0 -t 2:0700 -c 2:"WINDOWS" "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1
    # ESP: FAT32 with a GRUB stub that announces itself (fallthrough proof)
    local esp="$OUT_DIR/esp.img"; truncate -s 64M "$esp"; mkfs.vfat -n ESP "$esp" >>"$MAIN_LOG" 2>&1
    local grubefi=""
    for g in /usr/lib/grub/x86_64-efi/monolithic/grubx64.efi /usr/lib/grub/x86_64-efi/grubx64.efi; do [ -f "$g" ] && grubefi="$g" && break; done
    if [ -n "$grubefi" ] && command -v mcopy >/dev/null 2>&1; then
      mmd -i "$esp" ::EFI ::EFI/BOOT >>"$MAIN_LOG" 2>&1 || true
      mcopy -i "$esp" "$grubefi" ::EFI/BOOT/BOOTX64.EFI >>"$MAIN_LOG" 2>&1 || true
      printf 'set timeout=30\nmenuentry "INTERNAL-DISK-STUB" { echo INTERNAL_DISK_STUB_REACHED; sleep 30 }\n' > /tmp/grub-stub.cfg
      mmd -i "$esp" ::boot ::boot/grub >>"$MAIN_LOG" 2>&1 || true
      mcopy -i "$esp" /tmp/grub-stub.cfg ::boot/grub/grub.cfg >>"$MAIN_LOG" 2>&1 || true
      jset coexistence internal_stub "ESP BOOTX64.EFI GRUB stub (INTERNAL-DISK-STUB)"
    else
      jset coexistence internal_stub "none (grub efi/mtools unavailable; fallthrough evidence limited to OVMF serial)"
    fi
    dd if="$esp" of="$INTERNAL_IMG" bs=512 seek=2048 conv=notrunc >>"$MAIN_LOG" 2>&1
    # NTFS partition via loop device
    local loop; loop=$(sudo losetup -f --show -P "$INTERNAL_IMG" 2>>"$MAIN_LOG") || loop=""
    if [ -n "$loop" ]; then
      sudo mkntfs -F -L WINDOWS "${loop}p2" >>"$MAIN_LOG" 2>&1 || sudo mkfs.ntfs -F -L WINDOWS "${loop}p2" >>"$MAIN_LOG" 2>&1 || true
      sudo mkdir -p /mnt/cb3100-internal
      if sudo mount -t ntfs3 "${loop}p2" /mnt/cb3100-internal 2>>"$MAIN_LOG" || sudo mount "${loop}p2" /mnt/cb3100-internal 2>>"$MAIN_LOG"; then
        echo "WINDOWS-INTERNAL-MARKER $MARKER_TOKEN" | sudo tee /mnt/cb3100-internal/windows-marker.txt >/dev/null
        sudo mkdir -p /mnt/cb3100-internal/Users/Test/Documents
        echo "user document that S26 must never modify" | sudo tee /mnt/cb3100-internal/Users/Test/Documents/keep.txt >/dev/null
        sudo umount /mnt/cb3100-internal
        jset coexistence internal_fs "NTFS (real, mkntfs)"
      else
        jset coexistence internal_fs "NTFS format attempted; marker write via mount failed (see log)"
      fi
      sudo losetup -d "$loop" >>"$MAIN_LOG" 2>&1 || true
    fi
  else
    # Fallback: whole-image NTFS, no ESP stub
    mkntfs -F -L WINDOWS "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1 || mkfs.ntfs -F -L WINDOWS "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1 || true
    jset coexistence internal_fs "NTFS whole-image fallback (no GPT/ESP)"
  fi
  INTERNAL_HASH_BEFORE=$(sha256sum "$INTERNAL_IMG" | awk '{print $1}')
  jset coexistence internal_hash_before "$INTERNAL_HASH_BEFORE"
  log "internal disk sha256 (before): $INTERNAL_HASH_BEFORE"
}

make_shared_disk() {
  [ -f "$SHARED_IMG" ] && return 0
  log "creating exFAT shared disk (label S26SHARED)"
  truncate -s 1G "$SHARED_IMG"
  if mkfs.exfat -n S26SHARED "$SHARED_IMG" >>"$MAIN_LOG" 2>&1; then
    jset coexistence shared_fs "exFAT (real)"
  else
    mkfs.vfat -n S26SHARED "$SHARED_IMG" >>"$MAIN_LOG" 2>&1
    jset coexistence shared_fs "FAT fallback (exfatprogs unavailable — exFAT specifics unproven)"
  fi
}

# ===========================================================================
# QEMU per-profile boot machinery
# ===========================================================================
QEMU_PID=""; MON_SOCK=""; SER_SOCK=""; SERIAL_LOG=""; QEMU_LOG=""
SSH_USER_USED=""; SSH_PASS_USED=""; ADB_TARGET=""
T0=0; T_READY=0; T_ANDROID=0

monitor_cmd() { printf '%s\n' "$1" | socat - "UNIX-CONNECT:$MON_SOCK" >/dev/null 2>&1 || printf '%s\n' "$1" | nc -U "$MON_SOCK" >/dev/null 2>&1 || true; }
sendkey() { monitor_cmd "sendkey $1"; sleep 0.25; }
type_text() { # type [a-z0-9-] + ret via monitor sendkey (graphical prompt path)
  local s="$1" i c k
  for ((i=0; i<${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in
      [a-z0-9]) k="$c" ;;
      -) k="minus" ;;
      _) k="shift-minus" ;;
      .) k="dot" ;;
      *) k="" ;;
    esac
    [ -n "$k" ] && sendkey "$k"
  done
  sendkey ret
}
serial_send() { printf '%s\n' "$1" | socat - "UNIX-CONNECT:$SER_SOCK" >/dev/null 2>&1 || true; }

qemu_screendump() { # $1 name
  local ppm="$SHOTS/$1.ppm" png="$SHOTS/$1.png"
  monitor_cmd "screendump $ppm"; sleep 2
  if [ -s "$ppm" ]; then
    python3 - "$ppm" "$png" <<'PYEOF' 2>>"$MAIN_LOG"
import sys
from PIL import Image
Image.open(sys.argv[1]).save(sys.argv[2])
PYEOF
    [ -s "$png" ] && rm -f "$ppm" && log "qemu shot $1.png ($(stat -c%s "$png")B)" || log "qemu shot $1: PPM kept"
  else log "qemu shot $1: nothing (display down?)"; fi
}
shot_hash() { md5sum "$1" 2>/dev/null | awk '{print $1}'; }
shot_variance() {
  python3 - "$1" <<'PYEOF' 2>/dev/null
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("L").resize((64, 36))
px = list(im.getdata()); m = sum(px)/len(px)
print(f"{sum((p-m)**2 for p in px)/len(px):.1f}")
PYEOF
}
serial_has() { grep -qiE "$1" "$SERIAL_LOG" 2>/dev/null; }

ssh_try() { # user pass cmd...
  local u="$1" p="$2"; shift 2
  sshpass -p "$p" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o ConnectTimeout=8 -p "$SSH_PORT" "$u@127.0.0.1" "$@" 2>/dev/null
}
ssh_guest() {
  if [ -n "$SSH_USER_USED" ]; then ssh_try "$SSH_USER_USED" "$SSH_PASS_USED" "$@"; return $?; fi
  local pair u p
  for pair in "lab lab" "s26 live" "s26 s26"; do
    u=${pair%% *}; p=${pair##* }
    if ssh_try "$u" "$p" true; then SSH_USER_USED="$u"; SSH_PASS_USED="$p"; log "ssh creds: $u (lab-only)"; ssh_try "$u" "$p" "$@"; return $?; fi
  done
  return 1
}
ssh_up() { ssh_guest true; }
ssh_sudo() { ssh_guest "sudo -n $1" || ssh_guest "echo $SSH_PASS_USED | sudo -S $1"; }
adb_shell() { adb -s "$ADB_TARGET" shell "$@" 2>/dev/null; }
adb_screencap() {
  adb -s "$ADB_TARGET" exec-out screencap -p > "$SHOTS/$1.png" 2>/dev/null || true
  if [ -s "$SHOTS/$1.png" ]; then log "adb shot $1.png"; return 0; fi
  log "adb shot $1 failed; QEMU fallback"; qemu_screendump "$1-qemu-fallback"; return 1
}

# start_qemu PROFILE RAM SMP CPU GPU XRES YRES MAC DMI_MFR DMI_PRODUCT PERSIST(none|plain|luks) WITH_INTERNAL(0/1) WITH_USB(0/1)
start_qemu() {
  local prof="$1" ram="$2" smp="$3" cpu="$4" gpu="$5" xres="$6" yres="$7" mac="$8" mfr="$9" prod="${10}" persist="${11}" withinternal="${12}" withusb="${13}"
  MON_SOCK="$OUT_DIR/mon-$prof.sock"; SER_SOCK="$OUT_DIR/ser-$prof.sock"
  SERIAL_LOG="$LOGS/serial-$prof.log"; QEMU_LOG="$LOGS/qemu-$prof.log"
  rm -f "$MON_SOCK" "$SER_SOCK"; : > "$SERIAL_LOG"
  local -a args=(
    -machine q35,accel=kvm -cpu "$cpu" -m "$ram" -smp "$smp"
    -display none
    -monitor "unix:$MON_SOCK,server,nowait"
    -chardev "socket,id=ser0,path=$SER_SOCK,server=on,wait=off,logfile=$SERIAL_LOG,logappend=on"
    -serial chardev:ser0
    -smbios "type=1,manufacturer=$mfr,product=$prod,version=cb3100-lab"
    -smbios "type=2,manufacturer=$mfr,product=$prod"
    -netdev "user,id=net0,hostfwd=tcp::$SSH_PORT-:22,hostfwd=tcp::$ADB_PORT-:5555"
    -device "virtio-net-pci,netdev=net0,mac=$mac"
    -device virtio-rng-pci -no-reboot
  )
  case "$gpu" in
    virtio-gpu-pci) args+=(-device "virtio-gpu-pci,xres=$xres,yres=$yres") ;;
    std) args+=(-device "VGA,vgamem_mb=64") ;;
    *) args+=(-device "$gpu") ;;
  esac
  if [ -n "$OVMF_CODE" ] && [ -n "$OVMF_VARS_SRC" ]; then
    cp "$OVMF_VARS_SRC" "$OUT_DIR/OVMF_VARS-$prof.fd"
    args+=(-drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE" -drive "if=pflash,format=raw,file=$OUT_DIR/OVMF_VARS-$prof.fd")
  fi
  if [ "$withusb" = "1" ]; then
    args+=(-device qemu-xhci,id=xhci)
    if [ "$BOOT_VIA" = "usb" ]; then
      local imgfmt=raw; case "$IMAGE_PATH" in *.qcow2) imgfmt=qcow2 ;; esac
      args+=(-drive "file=$IMAGE_PATH,format=$imgfmt,if=none,id=stick,readonly=on" -device "usb-storage,drive=stick,bootindex=0,removable=true")
      jsetp "$prof" boot_device "usb-storage (xHCI)"
    elif [ "$IMAGE_KIND" = "iso" ]; then
      args+=(-cdrom "$IMAGE_PATH" -boot order=d); jsetp "$prof" boot_device "cdrom"
    else
      args+=(-drive "file=$IMAGE_PATH,format=qcow2,if=virtio,snapshot=on,bootindex=0"); jsetp "$prof" boot_device "virtio snapshot"
    fi
    # Both persistence volumes ride along on every boot, as both partitions
    # sit on the real stick: GRUB entry decides which one live-boot uses.
    # Open session must leave the LUKS volume sealed; Private session must
    # not mount Open's volume as its persistence.
    if [ "$persist" != "none" ]; then
      [ -f "$PERSIST_PLAIN" ] && args+=(-drive "file=$PERSIST_PLAIN,format=raw,if=none,id=persistplain" -device "usb-storage,drive=persistplain,removable=true")
      [ -f "$PERSIST_LUKS" ] && args+=(-drive "file=$PERSIST_LUKS,format=raw,if=none,id=persistluks" -device "usb-storage,drive=persistluks,removable=true")
    fi
    [ -f "$SHARED_IMG" ] && args+=(-drive "file=$SHARED_IMG,format=raw,if=none,id=shared" -device "usb-storage,drive=shared,removable=true")
  fi
  if [ "$withinternal" = "1" ]; then
    args+=(-drive "file=$INTERNAL_IMG,format=raw,if=virtio,bootindex=1")
  fi
  log "[$prof] QEMU ram=$ram smp=$smp cpu=$cpu gpu=$gpu ${xres}x${yres} mac=$mac dmi='$mfr/$prod' persist=$persist usb=$withusb internal=$withinternal"
  jsetp "$prof" hw "ram=${ram}MB smp=$smp cpu=$cpu gpu=$gpu display=${xres}x${yres} mac=$mac dmi=$mfr/$prod persist=$persist"
  T0=$(now_s)
  qemu-system-x86_64 "${args[@]}" >"$QEMU_LOG" 2>&1 &
  QEMU_PID=$!
  sleep 5
  if kill -0 "$QEMU_PID" 2>/dev/null; then log "[$prof] QEMU pid=$QEMU_PID"; return 0; fi
  log "[$prof] QEMU failed:"; tail -n 30 "$QEMU_LOG" | tee -a "$MAIN_LOG"; return 1
}

stop_qemu() { # clean shutdown: ssh poweroff -> ACPI -> quit -> kill
  local prof="$1"
  ssh_sudo "poweroff" >/dev/null 2>&1 || ssh_guest "poweroff" >/dev/null 2>&1 || true
  for i in $(seq 1 12); do kill -0 "$QEMU_PID" 2>/dev/null || break; sleep 5; done
  if kill -0 "$QEMU_PID" 2>/dev/null; then
    monitor_cmd "system_powerdown"
    for i in $(seq 1 12); do kill -0 "$QEMU_PID" 2>/dev/null || break; sleep 5; done
  fi
  if kill -0 "$QEMU_PID" 2>/dev/null; then monitor_cmd "quit"; sleep 3; fi
  kill -9 "$QEMU_PID" 2>/dev/null || true
  log "[$prof] QEMU stopped"
  SSH_USER_USED=""; SSH_PASS_USED=""; ADB_TARGET=""
  adb disconnect >/dev/null 2>&1 || true
}

grub_select() { # $1 profile $2 entry-index
  # Base GRUB timeout is 5s from menu display, and OVMF needs ~3-5s to reach
  # the menu: send keys early (before screendumping), then capture frames.
  # Selection is verified afterwards from /proc/cmdline (grub_entry_verified).
  local prof="$1" entry="$2"
  sleep 4
  qemu_screendump "$prof-00-grub"
  local i
  for ((i=0; i<entry; i++)); do sendkey down; done
  sendkey ret
  log "[$prof] GRUB entry $entry selected via sendkey"
  jsetp "$prof" grub_entry_requested "$entry"
  sleep 3; qemu_screendump "$prof-00b-after-grub"
}

# wait_linux PROFILE: sets T_READY; evidence: serial marker > ssh > frame progression
wait_linux() {
  local prof="$1" grub_hash="" last_hash="" stable=0
  [ -f "$SHOTS/$prof-00-grub.png" ] && grub_hash=$(shot_hash "$SHOTS/$prof-00-grub.png")
  for i in $(seq 1 72); do
    kill -0 "$QEMU_PID" 2>/dev/null || { jsetp "$prof" boot_evidence "qemu-died"; return 1; }
    if serial_has "CB3100_READY"; then T_READY=$(now_s); jsetp "$prof" boot_evidence "serial:CB3100_READY"; break; fi
    if ssh_up; then T_READY=$(now_s); jsetp "$prof" boot_evidence "ssh-up"; break; fi
    if [ $((i % 3)) -eq 0 ]; then
      qemu_screendump "$prof-00c-wait-$i"
      local h=""; [ -f "$SHOTS/$prof-00c-wait-$i.png" ] && h=$(shot_hash "$SHOTS/$prof-00c-wait-$i.png")
      if [ -n "$h" ] && [ "$h" != "$grub_hash" ]; then
        if [ "$h" = "$last_hash" ]; then stable=$((stable+1)); else stable=0; fi
        last_hash="$h"
        if [ "$stable" -ge 1 ]; then T_READY=$(now_s); jsetp "$prof" boot_evidence "frame-progression-settled"; break; fi
      fi
    fi
    sleep 10
  done
  if [ "$T_READY" = "0" ] || [ -z "$T_READY" ]; then jsetp "$prof" boot_ok "0"; return 1; fi
  jsetp "$prof" boot_ok "1"; jsetpn "$prof" boot_to_ready_s "$(elapsed "$T0")"
  log "[$prof] Linux ready in $(elapsed "$T0")s"
  qemu_screendump "$prof-01-kiosk"
  return 0
}

# luks_unlock PROFILE WRONG_FIRST(0/1): drive initramfs passphrase prompt.
# Prompt may be on serial (/dev/console=ttyS0) and/or graphical console.
# Strategy: watch serial for prompt; send via serial; if no progress in 20s,
# screendump + sendkey typing. Records unlock_seconds + method.
luks_unlock() {
  local prof="$1" wrong_first="$2"
  local submit_t=0 method=""
  log "[$prof] waiting for LUKS prompt (wrong_first=$wrong_first)"
  for i in $(seq 1 30); do
    if serial_has "Enter passphrase|Please unlock|passphrase for|Unlocking|Cryptsetup|cryptsetup"; then method="serial-prompt-seen"; break; fi
    if serial_has "CB3100_READY"; then log "[$prof] ready without prompt?!"; jsetp "$prof" luks_prompt "absent-ready"; return 0; fi
    sleep 4
  done
  qemu_screendump "$prof-00l-luks-prompt"
  submit_pass() { # $1 pass $2 label
    log "[$prof] submitting passphrase ($2) via serial + sendkey fallback watch"
    serial_send "$1"
    sleep 20
    if serial_has "No key available|incorrect|Failed to unlock|try again|Enter passphrase"; then
      : # prompt may be graphical; also type it
    fi
    # If serial path did not advance boot (no kernel progress lines), type graphically.
    if ! serial_has "persistence|Mounted|overlay|CB3100_READY|Reached target|Started"; then
      log "[$prof] serial submit inconclusive; typing via sendkey"
      type_text "$1"; method="${method}+sendkey"
    else method="${method}+serial"; fi
  }
  if [ "$wrong_first" = "1" ]; then
    submit_pass "$WRONG_PASS" "wrong"
    sleep 10; qemu_screendump "$prof-00l-wrong-pass"
    if serial_has "No key available|incorrect|Failed|Enter passphrase|try again"; then
      jset encryption wrong_pass_retry_evidence "serial retry prompt after wrong passphrase"
    else
      jset encryption wrong_pass_retry_evidence "frame evidence $prof-00l-wrong-pass.png (inspect manually)"
    fi
    # No-fallback proof: after a wrong passphrase the system must still be
    # locked at the prompt — no CB3100_READY, no ssh, no Open session.
    if serial_has "CB3100_READY" || ssh_up; then
      jsetp "$prof" wrong_pass_still_locked "0-BOOTED-DESPITE-WRONG-PASS"
    else
      jsetp "$prof" wrong_pass_still_locked "1"
    fi
    log "[$prof] after wrong pass: still_locked=$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('$prof',{}).get('wrong_pass_still_locked','?'))")"
  fi
  submit_t=$(now_s)
  submit_pass "$LUKS_PASS" "correct"
  # Wait for persistence mounted: serial lines or ssh mount check
  local mounted=0
  for i in $(seq 1 36); do
    if serial_has "persistence.*mount|Mounted.*persistence|overlay.*persistence"; then mounted=1; break; fi
    if ssh_up && ssh_guest "mount | grep -qi persistence"; then mounted=1; break; fi
    if serial_has "CB3100_READY"; then mounted=1; break; fi
    sleep 5
  done
  local unlock_s=$(( $(now_s) - submit_t ))
  jsetp "$prof" luks_unlock_method "$method"
  jsetpn "$prof" unlock_seconds "$unlock_s"
  if [ "$mounted" = "1" ]; then
    jsetp "$prof" luks_unlock_ok "1"; log "[$prof] LUKS unlocked, persistence mounted (${unlock_s}s submit->mounted)"
    return 0
  fi
  jsetp "$prof" luks_unlock_ok "0"; log "[$prof] LUKS unlock NOT confirmed"
  qemu_screendump "$prof-00l-unlock-failed"
  tail -n 80 "$SERIAL_LOG" > "$LOGS/luks-fail-$prof.txt" 2>/dev/null || true
  return 1
}

collect_linux() { # $1 profile — inventory, live-mode evidence, pc-profile, RTC, benchmark
  local prof="$1"
  if ! ssh_up; then
    jsetp "$prof" ssh_ok "0"; log "[$prof] ssh unavailable; Linux evidence degraded to serial/frames"
    return 1
  fi
  jsetp "$prof" ssh_ok "1"; jsetp "$prof" ssh_user "$SSH_USER_USED"
  {
    echo "== uname =="; ssh_guest uname -a
    echo "== cmdline =="; ssh_guest cat /proc/cmdline
    echo "== mounts =="; ssh_guest mount
    echo "== lsblk =="; ssh_guest lsblk -f
    echo "== waydroid status =="; ssh_guest waydroid status
    echo "== waydroid version =="; ssh_guest waydroid --version
    echo "== binder =="; ssh_guest 'ls -l /dev/binder /dev/binderfs 2>&1'
    echo "== timedatectl =="; ssh_guest timedatectl
    echo "== session ps =="; ssh_guest 'ps aux | grep -iE "waydroid|cage|labwc|greetd|s26" | grep -v grep'
    echo "== dmi =="; ssh_guest 'cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_name 2>/dev/null'
    echo "== mem =="; ssh_guest 'free -m; nproc'
  } > "$LOGS/linux-$prof.txt" 2>&1 || true
  local cmdline; cmdline=$(ssh_guest cat /proc/cmdline | tr -d '\r')
  jsetp "$prof" kernel_cmdline "$cmdline"
  # GRUB entry verification from cmdline
  case "$cmdline" in
    *persistence-encryption=luks*) jsetp "$prof" grub_entry_verified "1-luks" ;;
    *s26.graphics=safe*) jsetp "$prof" grub_entry_verified "2-safe-graphics" ;;
    *s26.session=desktop*) jsetp "$prof" grub_entry_verified "3-fallback-desktop" ;;
    *persistence*) jsetp "$prof" grub_entry_verified "0-universal-persistence" ;;
    *) jsetp "$prof" grub_entry_verified "4-no-persistence-or-unknown" ;;
  esac
  # Live-mode evidence
  local mounts; mounts=$(ssh_guest mount)
  printf '%s' "$mounts" | grep -qi squashfs && jsetp "$prof" live_squashfs "1" || jsetp "$prof" live_squashfs "0"
  printf '%s' "$mounts" | grep -qi overlay && jsetp "$prof" live_overlay "1" || jsetp "$prof" live_overlay "0"
  if printf '%s' "$mounts" | grep -qi persistence; then
    jsetp "$prof" persistence_mounted "1"
    jsetp "$prof" persistence_mount_line "$(printf '%s' "$mounts" | grep -i persistence | head -1)"
  else jsetp "$prof" persistence_mounted "0"; fi
  # --- persistence-label mechanism evidence (two-version selection proof) ---
  # Expected: Private entry cmdline carries persistence-label=s26priv +
  # persistence-encryption=luks; Open entry carries persistence-label=s26open.
  # Mounted persistence source must resolve to the expected label every boot.
  local exp_label="${EXPECTED_LABEL:-}"
  jsetp "$prof" expected_persistence_label "$exp_label"
  local cmd_label; cmd_label=$(printf '%s' "$cmdline" | tr ' ' '\n' | grep -i '^persistence-label=' | head -1 | cut -d= -f2)
  jsetp "$prof" cmdline_persistence_label "${cmd_label:-absent}"
  local psrc plabel
  psrc=$(printf '%s' "$mounts" | grep -i persistence | head -1 | awk '{print $1}')
  jsetp "$prof" mounted_persistence_source "${psrc:-none}"
  plabel=""
  [ -n "$psrc" ] && plabel=$(ssh_sudo "blkid -s LABEL -o value $psrc" 2>/dev/null | tr -d '\r' | head -1)
  jsetp "$prof" mounted_persistence_label "${plabel:-unknown}"
  if [ -n "$exp_label" ] && [ "$exp_label" != "none" ]; then
    if [ "$plabel" = "$exp_label" ]; then jsetp "$prof" label_selection_ok "1"; else jsetp "$prof" label_selection_ok "0"; fi
  else jsetp "$prof" label_selection_ok "na"; fi
  {
    echo "profile=$prof expected_label=$exp_label cmdline_label=${cmd_label:-absent}"
    echo "cmdline: $cmdline"
    echo "mounted_source=${psrc:-none} mounted_label=${plabel:-unknown}"
    echo "== lsblk -f =="; ssh_guest lsblk -f
    echo "== blkid =="; ssh_sudo blkid
    echo "== mounts (persistence/overlay/squashfs) =="; printf '%s\n' "$mounts" | grep -iE "persistence|overlay|squashfs"
  } > "$LOGS/label-evidence-$prof.txt" 2>&1 || true
  log "[$prof] label evidence: expected=$exp_label cmdline=${cmd_label:-absent} mounted=${plabel:-unknown}"
  # RTC
  local rtc; rtc=$(ssh_guest timedatectl | grep -i "RTC in local" | tr -d '\r')
  jsetp "$prof" rtc_line "$rtc"
  case "$rtc" in *no*|*No*) jset coexistence rtc_utc_ok "1" ;; *) [ -n "$rtc" ] && jset coexistence rtc_utc_ok "0" ;; esac
  # pc-profile
  local pcp=""
  for cand in /home/s26/.local/share/s26/pc-profile.json '$HOME/.local/share/s26/pc-profile.json'; do
    pcp=$(ssh_guest "cat $cand 2>/dev/null")
    [ -n "$pcp" ] && break
  done
  if [ -n "$pcp" ]; then
    printf '%s' "$pcp" > "$LOGS/pc-profile-$prof.json"
    jsetp "$prof" pc_profile_present "1"; jsetp "$prof" pc_profile_file "logs/pc-profile-$prof.json"
    local tier; tier=$(printf '%s' "$pcp" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('speed_tier') or d.get('stick_speed_tier') or d.get('rtc_mode') or '')" 2>/dev/null)
    [ -n "$tier" ] && jsetp "$prof" pc_profile_speed_or_rtc "$tier"
  else
    jsetp "$prof" pc_profile_present "0 (s26-probe/pc-profile not in image yet — base gap)"
  fi
  # Stick benchmark if present
  local bench=""
  for b in /usr/local/bin/s26-stick-benchmark /usr/local/bin/s26-benchmark /usr/local/bin/s26-speed; do
    bench=$(ssh_guest "test -x $b && timeout 120 $b 2>&1 | head -40")
    [ -n "$bench" ] && { printf '%s' "$bench" > "$LOGS/benchmark-$prof.txt"; jsetp "$prof" benchmark_file "logs/benchmark-$prof.txt"; break; }
  done
  [ -z "$bench" ] && jsetp "$prof" benchmark "absent (no benchmark binary in image; speed tier unmeasured in lab)"
  # Waydroid container failure evidence (captured always; decisive if start failed)
  {
    echo "== waydroid-container journal =="; ssh_sudo "journalctl -u waydroid-container --no-pager -n 80"
    echo "== waydroid log =="; ssh_guest 'cat /var/lib/waydroid/waydroid.log 2>/dev/null | tail -80; ls /var/log/waydroid* 2>/dev/null'
  } > "$LOGS/waydroid-container-$prof.txt" 2>&1 || true
  return 0
}

wait_android() { # $1 profile
  local prof="$1"
  for i in $(seq 1 60); do
    adb connect "127.0.0.1:$ADB_PORT" >>"$MAIN_LOG" 2>&1 || true
    if adb -s "127.0.0.1:$ADB_PORT" shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then
      ADB_TARGET="127.0.0.1:$ADB_PORT"; break
    fi
    if ssh_up; then
      local wip; wip=$(ssh_guest 'waydroid status 2>/dev/null | grep -i "IP address" | awk "{print \$NF}"' | tr -d '\r')
      if [ -n "${wip:-}" ]; then
        sshpass -p "$SSH_PASS_USED" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -fN -L "5556:$wip:5555" -p "$SSH_PORT" "$SSH_USER_USED@127.0.0.1" 2>/dev/null || true
        sleep 2; adb connect "127.0.0.1:5556" >>"$MAIN_LOG" 2>&1 || true
        if adb -s "127.0.0.1:5556" shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then ADB_TARGET="127.0.0.1:5556"; break; fi
      fi
    fi
    sleep 10
  done
  if [ -z "$ADB_TARGET" ]; then
    jsetp "$prof" waydroid_ok "0"; jsetp "$prof" live_container_started "0"
    log "[$prof] Waydroid adb never up — container failure evidence in logs/waydroid-container-$prof.txt"
    qemu_screendump "$prof-02-waydroid-failed"; return 1
  fi
  T_ANDROID=$(now_s)
  jsetp "$prof" waydroid_ok "1"; jsetp "$prof" live_container_started "1"
  jsetp "$prof" adb_target "$ADB_TARGET"; jsetpn "$prof" boot_to_android_home_s "$(elapsed "$T0")"
  {
    for p in ro.build.version.release ro.build.version.sdk ro.build.fingerprint ro.product.model ro.product.cpu.abilist ro.dalvik.vm.native.bridge ro.hardware.egl ro.opengles.version; do
      echo "$p=$(adb_shell getprop $p | tr -d '\r')"
    done
    echo "== SurfaceFlinger GLES =="; adb_shell dumpsys SurfaceFlinger 2>/dev/null | grep -iE "GLES|OpenGL|renderer" | head -5
  } > "$LOGS/android-$prof.txt" 2>&1 || true
  jsetp "$prof" native_bridge "$(adb_shell getprop ro.dalvik.vm.native.bridge | tr -d '\r')"
  jsetp "$prof" abilist "$(adb_shell getprop ro.product.cpu.abilist | tr -d '\r')"
  adb_shell settings put secure user_setup_complete 1 >/dev/null 2>&1 || true
  adb_shell settings put global device_provisioned 1 >/dev/null 2>&1 || true
  adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 5
  adb_screencap "$prof-02-waydroid-home" || true
  qemu_screendump "$prof-02b-kiosk"
  log "[$prof] Android home in $(elapsed "$T0")s"
  return 0
}

write_markers() { # $1 profile
  local prof="$1"
  ssh_guest "echo $MARKER_TOKEN > ~/cb3100-marker.txt" || true
  ssh_sudo "sh -c 'echo $MARKER_TOKEN > /home/s26/cb3100-marker.txt'" >/dev/null 2>&1 || true
  ssh_sudo "sh -c 'printf \"[connection]\\nid=cb3100-dummy\\ntype=wifi\\n\" > /etc/NetworkManager/system-connections/cb3100-dummy.nmconnection && chmod 600 /etc/NetworkManager/system-connections/cb3100-dummy.nmconnection'" >/dev/null 2>&1 || true
  adb_shell "echo $MARKER_TOKEN > /sdcard/cb3100-marker.txt" >/dev/null 2>&1 || true
  adb_shell "echo $MARKER_TOKEN > /data/local/tmp/cb3100-marker.txt" >/dev/null 2>&1 || true
  # exFAT shared exchange file (S26 side writes; must survive reboot)
  ssh_guest 'ls /mnt/s26-shared 2>/dev/null' >/dev/null 2>&1 || ssh_sudo "sh -c 'mkdir -p /mnt/s26-shared && mount -L S26SHARED /mnt/s26-shared'" >/dev/null 2>&1 || true
  ssh_sudo "sh -c 'echo $MARKER_TOKEN > /mnt/s26-shared/from-s26.txt'" >/dev/null 2>&1 || ssh_guest "echo $MARKER_TOKEN > /mnt/s26-shared/from-s26.txt" || true
  log "[$prof] markers written (linux home, wifi dummy, android /sdcard + /data/local/tmp, exFAT shared)"
  jsetp "$prof" markers_written "1"
}

check_markers() { # $1 profile $2 expect(present|absent) $3 verdict-section-key-prefix
  local prof="$1" expect="$2"
  local linux_m="" android_m="" wifi_m="" shared_m=""
  linux_m=$(ssh_guest 'cat ~/cb3100-marker.txt 2>/dev/null; cat /home/s26/cb3100-marker.txt 2>/dev/null' | head -1 | tr -d '\r')
  wifi_m=$(ssh_sudo "cat /etc/NetworkManager/system-connections/cb3100-dummy.nmconnection" 2>/dev/null | head -1)
  [ -n "$ADB_TARGET" ] && android_m=$(adb_shell 'cat /sdcard/cb3100-marker.txt 2>/dev/null' | tr -d '\r')
  shared_m=$(ssh_guest 'cat /mnt/s26-shared/from-s26.txt 2>/dev/null' | tr -d '\r')
  local present=0
  [ "$linux_m" = "$MARKER_TOKEN" ] && present=$((present+1))
  [ "$android_m" = "$MARKER_TOKEN" ] && present=$((present+1))
  [ -n "$wifi_m" ] && present=$((present+1))
  jsetp "$prof" marker_linux "${linux_m:-absent}"; jsetp "$prof" marker_android "${android_m:-absent}"
  jsetp "$prof" marker_wifi_dummy "$([ -n "$wifi_m" ] && echo present || echo absent)"
  jsetp "$prof" marker_shared "${shared_m:-absent}"
  if [ "$expect" = "present" ]; then
    [ "$present" -ge 2 ] && jsetp "$prof" markers_ok "1" || jsetp "$prof" markers_ok "0"
    [ "$shared_m" = "$MARKER_TOKEN" ] && jset coexistence exfat_shared_ok "1" || jset coexistence exfat_shared_ok "0"
  else
    [ "$present" -eq 0 ] && jsetp "$prof" markers_ok "1-fresh-as-expected" || jsetp "$prof" markers_ok "0-markers-leaked-into-nopersist"
  fi
  log "[$prof] markers expect=$expect present_count=$present shared=${shared_m:-absent}"
}

write_open_markers() { # $1 profile — S26 Open persona markers (distinct token)
  local prof="$1"
  ssh_guest "echo $OPEN_TOKEN > ~/cb3100-marker.txt" || true
  ssh_sudo "sh -c 'echo $OPEN_TOKEN > /home/s26/cb3100-marker.txt'" >/dev/null 2>&1 || true
  adb_shell "echo $OPEN_TOKEN > /sdcard/cb3100-marker.txt" >/dev/null 2>&1 || true
  adb_shell "echo $OPEN_TOKEN > /data/local/tmp/cb3100-marker.txt" >/dev/null 2>&1 || true
  ssh_sudo "sh -c 'echo $OPEN_TOKEN > /mnt/s26-shared/from-open.txt'" >/dev/null 2>&1 || ssh_guest "echo $OPEN_TOKEN > /mnt/s26-shared/from-open.txt" || true
  log "[$prof] OPEN markers written"
  jsetp "$prof" open_markers_written "1"
}

# check_isolation PROFILE SESSION(private|open):
# The other persona's token must be absent from Linux home + Android data;
# in Open session the LUKS volume must stay locked (no mapper, unlock with
# wrong passphrase fails); exFAT shared bridge files are the ONLY expected
# cross-visibility and are checked separately.
check_isolation() {
  local prof="$1" session="$2"
  local own="" other=""
  if [ "$session" = "private" ]; then own="$MARKER_TOKEN"; other="$OPEN_TOKEN"; else own="$OPEN_TOKEN"; other="$MARKER_TOKEN"; fi
  local linux_m android_m tmp_m
  linux_m=$(ssh_guest 'cat ~/cb3100-marker.txt 2>/dev/null; cat /home/s26/cb3100-marker.txt 2>/dev/null' | head -1 | tr -d '\r')
  android_m=""; tmp_m=""
  if [ -n "$ADB_TARGET" ]; then
    android_m=$(adb_shell 'cat /sdcard/cb3100-marker.txt 2>/dev/null' | tr -d '\r')
    tmp_m=$(adb_shell 'cat /data/local/tmp/cb3100-marker.txt 2>/dev/null' | tr -d '\r')
  fi
  local leak=0
  [ "$linux_m" = "$other" ] && leak=1
  [ "$android_m" = "$other" ] && leak=1
  [ "$tmp_m" = "$other" ] && leak=1
  local own_ok=0
  [ "$linux_m" = "$own" ] && own_ok=1
  jsetp "$prof" isolation_session "$session"
  jsetp "$prof" isolation_own_marker "$own_ok"
  jsetp "$prof" isolation_other_leak "$leak"
  if [ "$session" = "open" ]; then
    [ "$leak" = "0" ] && jset isolation private_not_visible_in_open "1" || jset isolation private_not_visible_in_open "0-LEAK"
    # LUKS must be locked in Open: no persistence mapper device; wrong-pass open fails
    local mapper lsblk_out
    mapper=$(ssh_guest 'ls /dev/mapper/ 2>/dev/null | grep -vi control' | tr -d '\r')
    lsblk_out=$(ssh_guest 'lsblk -f 2>/dev/null; blkid 2>/dev/null | grep -i luks' | tr -d '\r')
    printf '%s\n%s\n' "$mapper" "$lsblk_out" > "$LOGS/isolation-luks-$prof.txt"
    local locked=1
    printf '%s' "$mapper" | grep -qi "persist\|luks\|crypt" && locked=0
    # Active unlock attempt with wrong passphrase must fail (device stays sealed)
    local luksdev; luksdev=$(ssh_guest 'blkid -t TYPE=crypto_LUKS -o device 2>/dev/null | head -1' | tr -d '\r')
    if [ -n "$luksdev" ]; then
      local open_out; open_out=$(ssh_sudo "sh -c 'printf %s $WRONG_PASS | cryptsetup open --key-file - $luksdev cb3100probe 2>&1; echo rc=\$?'" 2>&1)
      printf '%s' "$open_out" >> "$LOGS/isolation-luks-$prof.txt"
      printf '%s' "$open_out" | grep -q "rc=0" && locked=0
      ssh_sudo "cryptsetup close cb3100probe" >/dev/null 2>&1 || true
      jset isolation luks_device_in_open "$luksdev"
    else
      jset isolation luks_device_in_open "not-found (LUKS disk not visible in Open session — check attachment)"
    fi
    jset isolation luks_locked_in_open "$locked"
    # Shared bridge: Private's shared file IS expected visible in Open (by design)
    local bridge; bridge=$(ssh_guest 'cat /mnt/s26-shared/from-s26.txt 2>/dev/null' | tr -d '\r')
    [ "$bridge" = "$MARKER_TOKEN" ] && jset isolation shared_bridge_ok "1 (Private->shared->Open readable, by design; shared area is not private)" || jset isolation shared_bridge_ok "0"
  else
    [ "$leak" = "0" ] && jset isolation open_not_visible_in_private "1" || jset isolation open_not_visible_in_private "0-LEAK"
    local pmap; pmap=$(ssh_guest 'mount | grep -i persistence' | tr -d '\r')
    printf '%s' "$pmap" | grep -qi "mapper\|crypt" && jsetp "$prof" persistence_via_mapper "1" || jsetp "$prof" persistence_via_mapper "0-check-mount-line"
    local bridge2; bridge2=$(ssh_guest 'cat /mnt/s26-shared/from-open.txt 2>/dev/null' | tr -d '\r')
    [ -n "$bridge2" ] && jsetp "$prof" shared_from_open "$bridge2"
  fi
  # Android isolation: other persona's /data marker absent (covered by leak);
  # record explicitly
  if [ "$leak" = "0" ]; then jset isolation android_isolated "1 (checked in $prof $session session)"; fi
  log "[$prof] isolation session=$session own_ok=$own_ok leak=$leak"
}

coexistence_checks() { # $1 profile (run on A; NTFS RO mount + write-blocked)
  local prof="$1"
  local helper_out="" mount_ok=0
  if ssh_guest 'command -v s26-mount-windows-ro' | grep -q s26-mount; then
    helper_out=$(ssh_sudo "s26-mount-windows-ro" 2>&1); jset coexistence ntfs_mount_method "s26-mount-windows-ro helper"
  else
    helper_out=$(ssh_sudo "sh -c 'mkdir -p /mnt/windows-ro && mount -o ro -L WINDOWS /mnt/windows-ro'" 2>&1)
    jset coexistence ntfs_mount_method "manual mount -o ro -L WINDOWS (helper absent in image)"
  fi
  printf '%s' "$helper_out" > "$LOGS/ntfs-mount-$prof.txt"
  local marker_read=""
  marker_read=$(ssh_guest 'cat /mnt/windows-ro/windows-marker.txt 2>/dev/null; ls /mnt/windows-ro 2>/dev/null | head' | tr -d '\r')
  printf '%s' "$marker_read" | grep -q "WINDOWS-INTERNAL-MARKER" && mount_ok=1
  jset coexistence ntfs_ro_mount_ok "$mount_ok"
  jset coexistence ntfs_marker_read "$(printf '%s' "$marker_read" | head -1)"
  # Write attempt must fail
  local wout; wout=$(ssh_sudo "sh -c 'echo x > /mnt/windows-ro/should-fail.txt'" 2>&1)
  if ssh_guest 'test -f /mnt/windows-ro/should-fail.txt && echo EXISTS' | grep -q EXISTS; then
    jset coexistence ntfs_write_blocked "0-WRITE-SUCCEEDED-BUG"
  else
    jset coexistence ntfs_write_blocked "1"
  fi
  printf '%s' "$wout" >> "$LOGS/ntfs-mount-$prof.txt"
  qemu_screendump "$prof-03-coexistence"
  # exFAT shared visibility
  local shared_ls; shared_ls=$(ssh_guest 'mount | grep -i s26-shared; ls -la /mnt/s26-shared 2>/dev/null | head' | tr -d '\r')
  printf '%s' "$shared_ls" > "$LOGS/shared-$prof.txt"
  printf '%s' "$shared_ls" | grep -qi "s26-shared" && jset coexistence exfat_mounted "1" || jset coexistence exfat_mounted "0 (manual mount attempted in write_markers)"
  log "[$prof] coexistence: ntfs_ro=$mount_ok write_blocked recorded"
}

# --- per-app verdicts (profile A full sweep; B spot-check) ------------------
NATIVE_RE='UnsatisfiedLinkError|libhoudini|libndk|native.bridge|NativeBridge|houdini|ndk_translation|dlopen failed|not a 64-bit|wrong ELF class|library.*not found'
install_app() { # pkg apk -> echoes method
  local pkg="$1" apk="$2"
  if ssh_up; then
    if sshpass -p "$SSH_PASS_USED" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -P "$SSH_PORT" "$apk" "$SSH_USER_USED@127.0.0.1:/tmp/$pkg.apk" >>"$MAIN_LOG" 2>&1; then
      if timeout 180 sshpass -p "$SSH_PASS_USED" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p "$SSH_PORT" "$SSH_USER_USED@127.0.0.1" "waydroid app install /tmp/$pkg.apk" >>"$MAIN_LOG" 2>&1; then
        adb_shell pm path "$pkg" | grep -q package: && { echo "waydroid-app-install"; return 0; }
      fi
      log "  waydroid app install did not land $pkg; adb fallback"
    fi
  fi
  timeout 300 adb -s "$ADB_TARGET" install -r -g "$apk" >>"$MAIN_LOG" 2>&1 && { echo "adb-install"; return 0; }
  return 1
}

# placement.json (asset bundle) maps packages to APK files/placements;
# build a pkg<TAB>path map so APK lookup does not depend on file naming.
APK_MAP="$OUT_DIR/.apkmap.tsv"; : > "$APK_MAP"
build_apk_map() {
  local placement; placement=$(find "$APK_DIR" -name placement.json 2>/dev/null | head -1)
  [ -z "$placement" ] && { log "no placement.json under $APK_DIR; APK lookup by <package>.apk name"; return 0; }
  local base; base=$(dirname "$placement")
  python3 - "$placement" "$base" "$APK_DIR" > "$APK_MAP" <<'PYEOF' 2>>"$MAIN_LOG"
import json, os, sys
placement, base, apkdir = sys.argv[1:4]
d = json.load(open(placement))
pairs = []
def walk(x):
    if isinstance(x, dict):
        pkg = next((x[k] for k in ("package", "pkg", "id") if isinstance(x.get(k), str)), None)
        f = next((x[k] for k in ("apk", "file", "path", "filename") if isinstance(x.get(k), str)), None)
        if pkg and f:
            pairs.append((pkg, f))
        for v in x.values(): walk(v)
    elif isinstance(x, list):
        for i in x: walk(i)
walk(d)
for pkg, f in pairs:
    for cand in (os.path.join(base, f), os.path.join(apkdir, f), f):
        if os.path.isfile(cand):
            print(f"{pkg}\t{cand}"); break
PYEOF
  log "apk map: $(wc -l < "$APK_MAP") entries from $placement"
  jset run placement_json "$placement"
}
apk_for_pkg() { # $1 pkg -> path or empty
  local p; p=$(awk -F'\t' -v k="$1" '$1==k {print $2; exit}' "$APK_MAP" 2>/dev/null)
  [ -n "$p" ] && [ -f "$p" ] && { echo "$p"; return 0; }
  for cand in "$APK_DIR/$1.apk" "$APK_DIR/$1/$1.apk" "cb3100/apks/$1.apk"; do
    [ -f "$cand" ] && { echo "$cand"; return 0; }
  done
  find "$APK_DIR" -maxdepth 4 -name "$1.apk" 2>/dev/null | head -1
}

run_apps() { # $1 profile $2 mode(full|spot)
  local prof="$1" amode="$2" list="$APP_LIST"
  [ "$amode" = "spot" ] && list="com.sec.android.app.launcher,com.sec.android.gallery3d,com.sec.android.app.myfiles"
  local idx=10
  IFS=',' read -ra PKGS <<< "$list"
  for pkg in "${PKGS[@]}"; do
    pkg=$(printf '%s' "$pkg" | tr -d ' \r'); [ -z "$pkg" ] && continue
    local num; num=$(printf %02d "$idx"); idx=$((idx+1))
    log "[$prof] APP $pkg"
    local verdict="" method="none" detail="" launch_s=""
    local pre=0; adb_shell pm path "$pkg" | grep -q package: && pre=1
    local apk=""; apk=$(apk_for_pkg "$pkg")
    if [ "$pre" = "1" ]; then method="preinstalled-or-persisted"
    elif [ -n "$apk" ]; then
      if M=$(install_app "$pkg" "$apk"); then method="$M"; else verdict="install-fail"; detail=$(grep -iE "Failure|INSTALL_FAILED" "$MAIN_LOG" | tail -2 | tr '\n' ' '); fi
    else verdict="apk-missing"; fi
    if [ -z "$verdict" ]; then
      local launch; launch=$(adb_shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$pkg" | tail -1 | tr -d '\r')
      adb_shell am force-stop "$pkg" >/dev/null 2>&1 || true
      adb -s "$ADB_TARGET" logcat -c >/dev/null 2>&1 || true
      local lt0; lt0=$(now_s)
      if printf '%s' "$launch" | grep -q '/'; then adb_shell am start -n "$launch" >>"$MAIN_LOG" 2>&1 || true
      else adb_shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >>"$MAIN_LOG" 2>&1 || true; fi
      # launch-to-first-frame: poll pid 1s; first frame = screencap with pid alive
      local pid=""
      for w in $(seq 1 30); do
        pid=$(adb_shell pidof "$pkg" | tr -d '\r')
        [ -n "$pid" ] && break; sleep 1
      done
      sleep 3
      adb_screencap "$prof-$num-$pkg" || true
      launch_s=$(( $(now_s) - lt0 ))
      pid=$(adb_shell pidof "$pkg" | tr -d '\r')
      adb -s "$ADB_TARGET" logcat -d > "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null || true
      local fatal native
      fatal=$(grep -c "FATAL EXCEPTION" "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null || true)
      native=$(grep -ciE "$NATIVE_RE" "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null || true)
      if [ -n "${pid:-}" ] && [ "${fatal:-0}" = "0" ]; then verdict="runs"; detail="pid=$pid"
      elif [ -n "${pid:-}" ]; then verdict="crash-other"; detail="pid=$pid fatal=$fatal"
      elif [ "${native:-0}" != "0" ]; then verdict="crash-native"; detail=$(grep -iE "$NATIVE_RE" "$LOGS/$prof-$num-$pkg.logcat.txt" | head -2 | tr '\n' ' ' | cut -c1-300)
      elif [ "${fatal:-0}" != "0" ]; then verdict="crash-other"; detail=$(grep -A2 "FATAL EXCEPTION" "$LOGS/$prof-$num-$pkg.logcat.txt" | head -3 | tr '\n' ' ' | cut -c1-300)
      elif ! printf '%s' "$launch" | grep -q '/'; then verdict="no-launcher"; detail="pid=none"
      else verdict="launch-timeout"; detail="pid=none fatal=0 native=0"; fi
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 2
    fi
    log "[$prof]   $pkg verdict=$verdict method=$method launch_s=${launch_s:-na} $detail"
    python3 - "$VERDICTS" "$prof" "$pkg" "$verdict" "$method" "${launch_s:-}" "$prof-$num-$pkg.png" "$detail" <<'PYEOF'
import json, sys
p, prof, pkg, verdict, method, launch_s, shot, detail = sys.argv[1:9]
d = json.load(open(p))
d["apps"].append({"profile": prof, "package": pkg, "verdict": verdict,
                  "install_method": method,
                  "launch_to_first_frame_s": int(launch_s) if launch_s.isdigit() else None,
                  "screenshot": shot, "detail": detail})
json.dump(d, open(p, "w"), indent=2)
PYEOF
  done
}

# ===========================================================================
# Profile runners
# ===========================================================================
boot_profile() { # prof ram smp cpu gpu xres yres mac mfr prod entry persist wrong_first
  local prof="$1" ram="$2" smp="$3" cpu="$4" gpu="$5" xres="$6" yres="$7" mac="$8" mfr="$9" prod="${10}" entry="${11}" persist="${12}" wrong="${13}"
  T_READY=0; T_ANDROID=0
  case "$persist" in luks) EXPECTED_LABEL="s26priv" ;; plain) EXPECTED_LABEL="s26open" ;; *) EXPECTED_LABEL="none" ;; esac
  export EXPECTED_LABEL
  start_qemu "$prof" "$ram" "$smp" "$cpu" "$gpu" "$xres" "$yres" "$mac" "$mfr" "$prod" "$persist" 1 1 || { jsetp "$prof" harness "qemu-start-failed"; return 1; }
  grub_select "$prof" "$entry"
  if [ "$persist" = "luks" ]; then
    # LUKS prompt comes from initramfs before Linux ready; drive it first.
    luks_unlock "$prof" "$wrong" || true
  fi
  wait_linux "$prof" || { log "[$prof] Linux boot unproven"; return 1; }
  collect_linux "$prof" || true
  return 0
}

run_smoke() {
  log "SMOKE: stock Debian live ISO, profile A hardware, USB boot, GRUB driving + frame progression"
  T_READY=0
  start_qemu A 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" none 0 1 || { jset run harness fatal-qemu-start; exit 1; }
  grub_select A 0
  if ! wait_linux A && [ "$BOOT_VIA" = "usb" ]; then
    log "USB boot unproven; retrying smoke via cdrom to isolate USB vs harness fault"
    jsetp A usb_boot "unproven-retrying-cdrom"
    stop_qemu A; BOOT_VIA=virtio; T_READY=0
    start_qemu A 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" none 0 1 || { jset run harness fatal-qemu-start; exit 1; }
    grub_select A 0
  fi
  if wait_linux A; then
    sleep 15; qemu_screendump A-02-smoke-settled
    local gh sh; gh=$(shot_hash "$SHOTS/A-00-grub.png"); sh=$(shot_hash "$SHOTS/A-02-smoke-settled.png")
    jsetp A grub_hash "$gh"; jsetp A settled_hash "$sh"
    if [ -n "$sh" ] && [ "$sh" != "$gh" ]; then jset run smoke_pass "1"; else jset run smoke_pass "0-frame-stuck-at-grub"; fi
  else
    jset run smoke_pass "0"
  fi
  jset run harness smoke-complete
  stop_qemu A
}

run_full() {
  build_apk_map
  make_plain_persistence || log "WARN plain persistence creation failed"
  make_luks_persistence || log "WARN LUKS persistence creation failed"
  make_internal_disk
  make_shared_disk

  # --- A: Fleex-class, LUKS boot, markers, apps, coexistence ---
  if boot_profile A 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" 1 luks 0; then
    jset encryption unlock_ok "$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('A',{}).get('luks_unlock_ok','0'))")"
    jsetn encryption unlock_seconds "$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('A',{}).get('unlock_seconds',''))" 2>/dev/null || echo '')"
    if wait_android A; then
      write_markers A
      check_isolation A private
      coexistence_checks A
      run_apps A full
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 3; adb_screencap A-90-final-home || true
      adb -s "$ADB_TARGET" logcat -d -b main,system,crash -v threadtime > "$LOGS/logcat-A-full.txt" 2>/dev/null || true
    else
      write_markers A; coexistence_checks A
      jsetp A apps "skipped-waydroid-down"
    fi
  fi
  stop_qemu A
  local hash_after_a; hash_after_a=$(sha256sum "$INTERNAL_IMG" | awk '{print $1}')
  jset coexistence internal_hash_after_A "$hash_after_a"
  [ "$hash_after_a" = "$INTERNAL_HASH_BEFORE" ] && jset coexistence internal_hash_unchanged "1" || jset coexistence internal_hash_unchanged "0-CHANGED"

  [ "$PROFILE_MATRIX" = "a-only" ] && return 0

  # --- OP: S26 Open persona (plain persistence s26open, GRUB entry 0) ---
  # Open must boot with NO passphrase prompt: watch serial during boot.
  T_READY=0; EXPECTED_LABEL="s26open"; export EXPECTED_LABEL
  if start_qemu OP 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" plain 1 1; then
    grub_select OP 0
    local op_prompted=0
    for i in $(seq 1 12); do
      serial_has "Enter passphrase|Please unlock|passphrase for" && op_prompted=1 && break
      serial_has "CB3100_READY" && break
      sleep 5
    done
    jsetp OP luks_prompt_seen "$op_prompted"
    [ "$op_prompted" = "0" ] && jset two_version open_no_prompt "1" || jset two_version open_no_prompt "0-PROMPT-SEEN"
    if wait_linux OP; then
      collect_linux OP || true
      wait_android OP || true
      check_isolation OP open
      write_open_markers OP
      check_isolation OP open
      adb_screencap OP-90-open-home || true
    fi
  fi
  stop_qemu OP

  # --- OPB: S26 Open on second-PC profile B (Open portability) ---
  if boot_profile OPB 8192 4 qemu64 std 1920 1080 52:54:00:cb:31:0b "HP" "HP ProBook 450 G8" 0 plain 0; then
    wait_android OPB || true
    check_isolation OPB open
  fi
  stop_qemu OPB

  # --- B: second-PC simulation, same LUKS persistence ---
  if boot_profile B 8192 4 qemu64 std 1920 1080 52:54:00:cb:31:0b "HP" "HP ProBook 450 G8" 1 luks 0; then
    if wait_android B; then
      check_markers B present
      check_isolation B private
      run_apps B spot
    else
      check_markers B present
      check_isolation B private
    fi
    # pc-profile distinctness
    if [ -f "$LOGS/pc-profile-A.json" ] && [ -f "$LOGS/pc-profile-B.json" ]; then
      if cmp -s "$LOGS/pc-profile-A.json" "$LOGS/pc-profile-B.json"; then jsetp B pc_profile_distinct "0-identical-to-A"
      else jsetp B pc_profile_distinct "1"; fi
    else jsetp B pc_profile_distinct "unproven-pc-profile-absent"; fi
    jsetp B simulation_note "Lab simulation only (QEMU DMI/hardware change). Real second-PC test = user ProBook."
  fi
  stop_qemu B
  jset encryption data_survives_profile_b "$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('B',{}).get('markers_ok','0'))")"
  jset persistence profile_b_markers "$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('B',{}).get('markers_ok','0'))")"

  [ "$PROFILE_MATRIX" = "a-b" ] && return 0

  # --- A2: reboot, wrong passphrase then correct ---
  if boot_profile A2 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" 1 luks 1; then
    wait_android A2 || true
    check_markers A2 present
  fi
  stop_qemu A2
  jset encryption wrong_pass_retry_ok "$(python3 -c "import json; d=json.load(open('$VERDICTS')); print('1' if d['profiles'].get('A2',{}).get('luks_unlock_ok')=='1' and d['profiles'].get('A2',{}).get('markers_ok')=='1' else '0')")"
  jset encryption data_survives_reboot "$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('A2',{}).get('markers_ok','0'))")"
  jset persistence reboot_markers "$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('A2',{}).get('markers_ok','0'))")"

  # --- OP2: S26 Open reboot on Fleex profile (Open reboot survival) ---
  if boot_profile OP2 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" 0 plain 0; then
    wait_android OP2 || true
    check_isolation OP2 open
  fi
  stop_qemu OP2

  # --- NP: no-persistence entry, both volumes attached, Private stays locked ---
  T_READY=0; EXPECTED_LABEL="none"; export EXPECTED_LABEL
  if start_qemu NP 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" luks 1 1; then
    grub_select NP 4
    # NP must NOT prompt for passphrase: watch serial for prompt while booting
    local prompted=0
    for i in $(seq 1 12); do
      serial_has "Enter passphrase|Please unlock|passphrase for" && prompted=1 && break
      serial_has "CB3100_READY" && break
      sleep 5
    done
    jsetp NP luks_prompt_seen "$prompted"
    if wait_linux NP; then
      collect_linux NP || true
      wait_android NP || true
      check_markers NP absent
      local pm; pm=$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('NP',{}).get('persistence_mounted','?'))")
      if [ "$prompted" = "0" ] && [ "$pm" = "0" ]; then jset encryption nopersist_no_unlock_ok "1"; else jset encryption nopersist_no_unlock_ok "0 prompted=$prompted persistence_mounted=$pm"; fi
      jsetp NP evidence "shots/NP-01-kiosk.png serial-NP.log logs/linux-NP.txt"
    fi
  fi
  stop_qemu NP

  # --- A3: persistence again; data must be intact after NP ---
  if boot_profile A3 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" 1 luks 0; then
    wait_android A3 || true
    check_markers A3 present
    check_isolation A3 private
  fi
  stop_qemu A3
  jset persistence intact_after_nopersist "$(python3 -c "import json; print(json.load(open('$VERDICTS'))['profiles'].get('A3',{}).get('markers_ok','0'))")"

  # --- S: safe graphics on B hardware, plain persistence ---
  if boot_profile S 8192 4 qemu64 std 1920 1080 52:54:00:cb:31:0b "HP" "HP ProBook 450 G8" 2 plain 0; then
    wait_android S || true
    jsetp S safe_graphics_note "GRUB entry 2 (nomodeset + SwiftShader path); renderer in logs/android-S.txt"
  fi
  stop_qemu S

  # --- FT: fallthrough, USB absent, internal disk only ---
  T_READY=0
  if start_qemu FT 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" none 1 0; then
    sleep 25; qemu_screendump FT-00-fallthrough
    if serial_has "INTERNAL_DISK_STUB|Boot000|BdsDxe"; then
      jset coexistence fallthrough_simulated "1"
    else
      jset coexistence fallthrough_simulated "0-no-firmware-evidence"
    fi
    jset coexistence fallthrough_method "OVMF bootindex: USB absent, internal virtio disk (ESP GRUB stub) is next boot entry. Serial BdsDxe lines + FT-00-fallthrough.png are the evidence. MrChromebox NVRAM boot-order reality differs — user Dell test decides."
    tail -n 40 "$SERIAL_LOG" > "$LOGS/fallthrough-serial.txt" 2>/dev/null || true
  fi
  stop_qemu FT

  local hash_final; hash_final=$(sha256sum "$INTERNAL_IMG" | awk '{print $1}')
  jset coexistence internal_hash_final "$hash_final"
  [ "$hash_final" = "$INTERNAL_HASH_BEFORE" ] && jset coexistence internal_hash_unchanged "1" || jset coexistence internal_hash_unchanged "0-CHANGED"
}

# ===========================================================================
if [ "$MODE" = "smoke" ]; then run_smoke; else run_full; fi

python3 - "$VERDICTS" <<'PYEOF'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
counts = {}
for a in d.get("apps", []):
    k = f"{a['profile']}:{a['verdict']}"; counts[k] = counts.get(k, 0) + 1
d["run"]["verdict_counts"] = counts
d["run"]["finished_utc"] = __import__("datetime").datetime.utcnow().isoformat() + "Z"
if d["run"].get("harness") in (None, ""):
    d["run"]["harness"] = "complete"

# --- two_version rollup (Private s26priv LUKS + Open s26open plain) ---
P = d.get("profiles", {}); ISO = d.get("isolation", {}); ENC = d.get("encryption", {})
def g(prof, key, default=""):
    return P.get(prof, {}).get(key, default)
tv = d.setdefault("two_version", {})
tv["private_unlock_ok"] = g("A", "luks_unlock_ok", ENC.get("unlock_ok", ""))
a2_locked = g("A2", "wrong_pass_still_locked")
a2_private = "1" if g("A2", "markers_ok") == "1" and g("A2", "isolation_other_leak") == "0" else "0"
tv["wrong_pass_no_fallback"] = "1" if a2_locked == "1" and a2_private == "1" else f"0 still_locked={a2_locked} private_after={a2_private}"
tv.setdefault("open_no_prompt", "unproven-OP-not-run")
tv["isolation_private_to_open"] = ISO.get("private_not_visible_in_open", "")
tv["isolation_open_to_private"] = ISO.get("open_not_visible_in_private", "")
tv["shared_bridge_ok"] = ISO.get("shared_bridge_ok", "")
tv["nopersist_no_unlock"] = ENC.get("nopersist_no_unlock_ok", "")
tv["survives_reboot_private"] = g("A2", "markers_ok")
tv["survives_reboot_open"] = "1" if g("OP2", "isolation_own_marker") == "1" and g("OP2", "isolation_other_leak") == "0" else g("OP2", "isolation_own_marker")
tv["survives_profile_b_private"] = g("B", "markers_ok")
tv["survives_profile_b_open"] = "1" if g("OPB", "isolation_own_marker") == "1" and g("OPB", "isolation_other_leak") == "0" else g("OPB", "isolation_own_marker")
tv["unlock_seconds"] = g("A", "unlock_seconds", ENC.get("unlock_seconds", ""))
tv["unlock_seconds_note"] = "Fleex-class profile A (4GB, 2 vCPU), passphrase submit -> persistence mounted; argon2id iter-time 2000ms target 2-3s KDF on real Fleex CPU will differ from runner CPU"
label_boots = {k: v.get("label_selection_ok") for k, v in P.items() if v.get("label_selection_ok") not in (None, "na")}
tv["label_selection_per_boot"] = label_boots
tv["label_selection_reliable"] = "1" if label_boots and all(v == "1" for v in label_boots.values()) else ("0 see logs/label-evidence-*.txt (cmdline + mounted device per boot); pivot candidates: separate system partitions / full-install two roots" if label_boots else "unproven-no-full-boots")
tv["evidence"] = "shots/ per profile; logs/label-evidence-*.txt; logs/serial-*.log; logs/isolation-luks-OP.txt; logs/pc-profile-*.json"
json.dump(d, open(p, "w"), indent=2)
print(json.dumps(d, indent=2))
PYEOF
cat "$VERDICTS" | tee -a "$MAIN_LOG"
log "LAB_DONE mode=$MODE"
exit 0
