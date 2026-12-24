#!/usr/bin/env bash
# cb3100 lab test driver v4 — Tab re-base (Route A, user 19 Dec 2026 08:35 WAT).
# Runs INSIDE the GitHub Actions runner.
#
# Galaxy Tab S12 Ultra software (SM-X946B, X946BXXS3AZL3) on the Dell
# Chromebook 3100 universal-USB stick. Spec:
# Tab-Universal-USB-Spec-19Dec2026.md (supersedes the S26 stick spec).
# TWO ISO EDITIONS, one on the stick at a time:
#   Tab-Private.iso — LUKS persistence (inner ext4 label tabpriv),
#                     passphrase at boot. Lab ISO Tab-Private-lab.iso.
#   Tab-Open.iso    — plain persistence (ext4 label tabopen), no password.
#                     Lab ISO Tab-Open-lab.iso.
# Verdict edition keys: editions.tab_open / editions.tab_private
# (apps[].edition uses the same keys). Test order mirrors the user's Dell
# order: Tab-Open FIRST, then Tab-Private, then Open->Private migration
# (required proof). Smoke PASS run 50456186471 remains core harness
# evidence (USB boot plumbing is edition-independent).
#
# Per-edition GRUB (base contract): 0 kiosk (edition persistence params,
# default), 1 safe graphics, 2 fallback desktop, 3 no-persistence.
# Selection is verified from /proc/cmdline on every boot.
#
# Boots (full matrix):
#   TAB-OPEN (1): OA  A, NO prompt, markers, Tab apps full, DeX windows,
#                 coexistence, shared exFAT
#            OA2 A reboot, markers present (persistence reboot)
#            OB  B, markers present, apps spot, pc-profile diff (profileB)
#            OD  A, fallback-desktop entry
#            + offline: marker FOUND in raw bytes (contrast: Open is open)
#   TAB-PRIVATE (2): PA  A, unlock correct, markers, Tab apps full, DeX,
#                 unlock_seconds
#            PWRONG A, wrong passphrase x2 (never unlocks) then correct;
#                   PA markers present = reboot survival
#            PB  B, unlock, markers, apps spot, pc-profile diff
#            PS  B, safe-graphics entry, unlock, Android home
#            PNP A, no-persistence entry: no prompt, persistence locked
#            + offline: isLuks + marker ABSENT in raw partition + mount
#              without passphrase fails; recovery keyslot unlock verified
#   MIGRATION (3, Open -> Private, REQUIRED): MO Open boot, markers +
#            shared keep-file, backup in Open (helper or ssh tar) ->
#            shared; stick rewritten with Tab-Private ISO; MP0 Private
#            no-persistence boot recreates mig volume as Private
#            (tab-lab-luks-setup, s26- name fallback) + recovery slot,
#            restore backup; MP Private unlock boot, markers present,
#            shared keep=yes preserves file+UUID; MP2 keep=no recreates
#            shared empty, markers survive.
#   DeX/window test (OA + PA at 1366x768): launch two Tab apps, attempt
#            freeform/multi-window (settings + am start --windowingMode
#            freeform + title-bar drag), screenshot each state; verdict
#            dex_windows works/partial/unavailable from dumpsys window
#            evidence — DeX is never faked.
#   COEXISTENCE (once, in OA): internal NTFS hash unchanged, NTFS RO
#            mount + write blocked, RTC UTC; FT firmware fallthrough sim.
#   PC-INSTALL (tab-install; profile_matrix=install runs ONLY these,
#            full runs them after migration):
#            IR  replace/Open on blank 20G virtio disk: refusals (boot
#                disk, wrong confirm, removable) -> install -> boot
#                internal-only to Android home -> reboot, marker stays
#            ID  alongside/Open on GPT ESP+NTFS+free-space disk: install
#                -> GRUB menu shows Tab + Windows -> Tab home; stub
#                bootmgfw.efi + NTFS hashes unchanged; Windows entry
#                chainloads the stub (real Windows boot = user Dell)
#            IP  replace/Private: install with lab passphrase file ->
#                wrong pass x2 never unlocks, recovery passphrase
#                unlocks -> main passphrase unlocks, marker stays;
#                offline LUKS unreadable without passphrase
# Lab evidence maps to the user's Dell checklist
# (Dell3100-Open-ISO-Live-Test-Checklist.md, Tab naming) via
# verdicts.checklist_map.
#
# QEMU profiles: A = Fleex-class (Dell Chromebook 3100 DMI, 4 GB, 2 vCPU,
# virtio-gpu 1366x768, MAC ..0a); B = second-PC sim (HP DMI, 8 GB, 4 vCPU
# qemu64, std VGA 1920x1080, MAC ..0b). B is a simulation; the real
# second-PC test is the user's ProBook.
#
# Smoke mode: stock Debian live ISO on profile A via USB boot; proves
# harness plumbing (run 50456186471 PASS retained as core evidence).
# Smoke pass requires frame PROGRESSION past GRUB (v1 false-pass lesson).
#
# Failure policy: `set -uo pipefail

MODE="${MODE:-smoke}"
IMAGE_PATH="${IMAGE_PATH:-}"
IMAGE_PRIVATE="${IMAGE_TAB_PRIVATE:-${IMAGE_PRIVATE:-}}"
IMAGE_OPEN="${IMAGE_TAB_OPEN:-${IMAGE_OPEN:-}}"
PROFILE_MATRIX="${PROFILE_MATRIX:-full}"
BOOT_VIA="${BOOT_VIA:-usb}"
APP_LIST="${APP_LIST:-default}"
APK_DIR="${APK_DIR:-cb3100/apks}"
LUKS_PASS="${LUKS_LAB_PASSPHRASE:-lab-test-only}"
OUT_DIR="${OUT_DIR:-cb3100-out}"
SHOTS="$OUT_DIR/shots"; LOGS="$OUT_DIR/logs"
mkdir -p "$SHOTS" "$LOGS"
VERDICTS="$OUT_DIR/verdicts.json"
MAIN_LOG="$LOGS/lab-test.log"
SSH_PORT=2222; ADB_PORT=5555
PRIV_TOKEN="CB3100-PRIVATE-MARKER-7f3a"
OPEN_TOKEN="CB3100-OPEN-MARKER-9b1c"
MIG_TOKEN="CB3100-MIGRATION-MARKER-4d2e"
OFFLINE_PRIV_TOKEN="CB3100-OFFLINE-PRIVATE-PROBE-51aa"
OFFLINE_OPEN_TOKEN="CB3100-OFFLINE-OPEN-PROBE-62bb"
WRONG_PASS="wrong-pass-000"
ENTRY_KIOSK=0; ENTRY_SAFE=1; ENTRY_DESKTOP=2; ENTRY_NOPERSIST=3

log() { echo "[$(date -u +%H:%M:%S)] $*" | tee -a "$MAIN_LOG"; }
now_s() { date +%s; }
elapsed() { echo $(( $(now_s) - $1 )); }

# --- verdicts.json via python (bash never hand-writes JSON) ----------------
python3 - "$VERDICTS" <<'PYEOF'
import json, sys
json.dump({"run": {}, "editions": {"tab_open": {}, "tab_private": {}},
           "migration": {}, "coexistence": {}, "profiles": {}, "apps": [],
           "install": {}},
          open(sys.argv[1], "w"), indent=2)
PYEOF
jset() { # section key value(string)
  python3 - "$VERDICTS" "$1" "$2" "$3" <<'PYEOF'
import json, sys
p, sec, k, v = sys.argv[1:5]
d = json.load(open(p)); d.setdefault(sec, {})[k] = v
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
jsete() { # edition key value(string)
  python3 - "$VERDICTS" "$1" "$2" "$3" <<'PYEOF'
import json, sys
p, ed, k, v = sys.argv[1:5]
d = json.load(open(p)); d["editions"].setdefault(ed, {})[k] = v
json.dump(d, open(p, "w"), indent=2)
PYEOF
}
jseten() { # edition key numeric-value
  python3 - "$VERDICTS" "$1" "$2" "$3" <<'PYEOF'
import json, sys
p, ed, k = sys.argv[1:4]
try: v = float(sys.argv[4]); v = int(v) if v == int(v) else v
except Exception: v = sys.argv[4]
d = json.load(open(p)); d["editions"].setdefault(ed, {})[k] = v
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
jset_timing() { # edition profile key numeric-seconds
  python3 - "$VERDICTS" "$1" "$2" "$3" "$4" <<'PYEOF'
import json, sys
p, ed, prof, k = sys.argv[1:5]
try: v = float(sys.argv[5]); v = int(v) if v == int(v) else v
except Exception: v = sys.argv[5]
d = json.load(open(p))
d["editions"].setdefault(ed, {}).setdefault("timings", {}).setdefault(prof, {})[k] = v
json.dump(d, open(p, "w"), indent=2)
PYEOF
}
vget() { # python expr on verdicts dict d -> stdout
  python3 -c "import json; d=json.load(open('$VERDICTS')); print($1)" 2>/dev/null
}

jset run mode "$MODE"
jset run profile_matrix "$PROFILE_MATRIX"; jset run boot_via "$BOOT_VIA"
jset run waydroid_ota_system "${WAYDROID_OTA_SYSTEM:-}"
jset run waydroid_ota_vendor "${WAYDROID_OTA_VENDOR:-}"
jset run system_type "${SYSTEM_TYPE:-}"
jset run editions_design "Tab re-base Route A (user 19 Dec 2026 08:35 WAT): Galaxy Tab S12 Ultra SM-X946B X946BXXS3AZL3. Two ISO editions, one on the stick at a time: Tab-Private.iso (LUKS persistence label tabpriv) and Tab-Open.iso (plain label tabopen), same Tab core, per-edition GRUB 0 kiosk / 1 safe graphics / 2 fallback desktop / 3 no-persistence. Verdict keys: editions.tab_open / editions.tab_private. Lab sizes: persistence 6G per edition, migration 4G, shared exFAT 1G (real stick ~48G + 8G shared) — edition mechanics proven, capacity not."
jset run tab_base "SM-X946B X946BXXS3AZL3 (One UI 9 / Android 17 Tab layer on WayDroid-ATV A16-QPR2 host runtime)"
jset run started_utc "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
jset run tiers_note "Lab profiles simulate Tier 1/2 x86_64 UEFI PCs only. Tier 3 (ARM, 32-bit, USB-boot-locked) cannot boot and is not lab-provable. Lab timings use software rendering (llvmpipe/swiftshader) and runner CPUs — not Fleex GPU numbers. Never read a lab pass as 'works on any PC'."
jset run luks_note "Lab LUKS volumes use a documented ephemeral lab passphrase (harness-created; default lab-test-only matches base tab-lab-luks-setup). The user's real passphrase is set by him at stick setup and never enters the lab."
jsete tab_private persistence_label "tabpriv (LUKS2 inner ext4)"
jsete tab_open persistence_label "tabopen (plain ext4)"

DEFAULT_APPS="com.sec.android.app.launcher,com.samsung.android.app.notes,com.sec.android.desktopmode.uiservice,com.sec.android.gallery3d,com.sec.android.app.myfiles,com.sec.android.daemonapp,com.samsung.android.calendar,com.sec.android.app.clockpackage,com.sec.android.app.popupcalculator,com.samsung.android.honeyboard,com.sec.android.app.camera,com.samsung.android.app.contacts,com.sec.android.app.samsungapps,com.samsung.android.app.soundpicker,com.samsung.android.app.smartcapture,com.samsung.android.video,com.sec.android.app.magnifier,com.samsung.android.themestore,com.samsung.android.dynamiclock,com.samsung.android.app.clipboardedge,com.samsung.android.privacydashboard,com.sec.android.app.soundalive,com.sec.hearingadjust,com.samsung.android.bixby.agent"
[ "$APP_LIST" = "default" ] || [ -z "$APP_LIST" ] && APP_LIST="$DEFAULT_APPS"
jset run app_list "$APP_LIST"

# Image resolution: smoke uses IMAGE_PATH; full uses per-edition images.
if [ "$MODE" = "smoke" ]; then
  if [ -z "$IMAGE_PATH" ] || [ ! -f "$IMAGE_PATH" ]; then
    log "FATAL: smoke IMAGE_PATH '$IMAGE_PATH' missing"
    jset run harness fatal-no-image; exit 1
  fi
  jset run image_path "$IMAGE_PATH"
else
  jset run image_tab_private "${IMAGE_PRIVATE:-missing}"
  jset run image_tab_open "${IMAGE_OPEN:-missing}"
  if { [ -z "$IMAGE_PRIVATE" ] || [ ! -f "$IMAGE_PRIVATE" ]; } && { [ -z "$IMAGE_OPEN" ] || [ ! -f "$IMAGE_OPEN" ]; }; then
    log "FATAL: no edition image (IMAGE_TAB_PRIVATE='$IMAGE_PRIVATE' IMAGE_TAB_OPEN='$IMAGE_OPEN')"
    jset run harness fatal-no-image; exit 1
  fi
  [ -f "$IMAGE_PRIVATE" ] && ls -lh "$IMAGE_PRIVATE" | tee -a "$MAIN_LOG"
  [ -f "$IMAGE_OPEN" ] && ls -lh "$IMAGE_OPEN" | tee -a "$MAIN_LOG"
fi
log "mode=$MODE matrix=$PROFILE_MATRIX boot_via=$BOOT_VIA"
qemu-system-x86_64 --version | head -1 | tee -a "$MAIN_LOG"

OVMF_CODE=""; OVMF_VARS_SRC=""
for c in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd; do [ -f "$c" ] && OVMF_CODE="$c" && break; done
for v in /usr/share/OVMF/OVMF_VARS_4M.fd /usr/share/OVMF/OVMF_VARS.fd; do [ -f "$v" ] && OVMF_VARS_SRC="$v" && break; done
jset run ovmf_code "${OVMF_CODE:-none-bios-fallback}"
log "OVMF: ${OVMF_CODE:-none}"

# ===========================================================================
# Lab disks: per-edition persistence, migration persistence, internal, shared
# ===========================================================================
PERSIST_PRIVATE="$OUT_DIR/persistence-tab-private.img"
PERSIST_OPEN="$OUT_DIR/persistence-tab-open.img"
PERSIST_MIG="$OUT_DIR/persistence-migration.img"
INTERNAL_IMG="$OUT_DIR/internal-windows.img"
SHARED_IMG="$OUT_DIR/shared-exfat.img"
INTERNAL_HASH_BEFORE=""

write_persistence_conf_file() { # $1 path — tailored conf, same as tab-lab-luks-setup
  cat > "$1" <<'EOF'
/home bind
/var/lib/waydroid bind
/var/lib/tab bind
/var/lib/s26 bind
/var/lib/bluetooth bind
/etc/NetworkManager/system-connections bind
EOF
}

make_open_persistence() { # $1 img $2 size $3 label
  local img="$1" size="$2" label="${3:-tabopen}"
  [ -f "$img" ] && return 0
  log "creating plain persistence disk $img (ext4, label $label, $size)"
  truncate -s "$size" "$img"
  mkfs.ext4 -q -L "$label" "$img" >>"$MAIN_LOG" 2>&1 || return 1
  write_persistence_conf_file /tmp/persistence.conf
  debugfs -w -R "write /tmp/persistence.conf persistence.conf" "$img" >>"$MAIN_LOG" 2>&1 || return 1
  debugfs -R "cat persistence.conf" "$img" 2>/dev/null | tee -a "$MAIN_LOG"
}

make_private_persistence() { # $1 img $2 size $3 mapper-name
  local img="$1" size="$2" mapper="${3:-cb3100persist}"
  [ -f "$img" ] && return 0
  log "creating LUKS2 persistence disk $img (argon2id, iter-time 2000ms target, $size)"
  truncate -s "$size" "$img"
  printf '%s' "$LUKS_PASS" | cryptsetup luksFormat --batch-mode --type luks2 \
    --pbkdf argon2id --iter-time 2000 --key-file - "$img" >>"$MAIN_LOG" 2>&1 || return 1
  printf '%s' "$LUKS_PASS" | sudo cryptsetup open --key-file - "$img" "$mapper" >>"$MAIN_LOG" 2>&1 || return 1
  sudo mkfs.ext4 -q -L tabpriv "/dev/mapper/$mapper" >>"$MAIN_LOG" 2>&1
  write_persistence_conf_file /tmp/persistence.conf
  sudo debugfs -w -R "write /tmp/persistence.conf persistence.conf" "/dev/mapper/$mapper" >>"$MAIN_LOG" 2>&1
  sudo cryptsetup close "$mapper" >>"$MAIN_LOG" 2>&1
  cryptsetup luksDump "$img" > "$LOGS/luks-header.txt" 2>&1 || true
  grep -iE "PBKDF|Time cost|Memory|Threads" "$LOGS/luks-header.txt" | tee -a "$MAIN_LOG" || true
  jsete tab_private luks_pbkdf "argon2id iter-time=2000ms (harness-created lab volume)"
}

make_internal_disk() {
  [ -f "$INTERNAL_IMG" ] && return 0
  log "creating Windows-like internal disk (GPT: ESP stub + NTFS WINDOWS)"
  truncate -s 2G "$INTERNAL_IMG"
  if command -v sgdisk >/dev/null 2>&1; then
    sgdisk -Z "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1
    sgdisk -n 1:2048:+64M -t 1:EF00 -c 1:"EFI System" "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1
    sgdisk -n 2:0:0 -t 2:0700 -c 2:"WINDOWS" "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1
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
    local loop; loop=$(sudo losetup -f --show -P "$INTERNAL_IMG" 2>>"$MAIN_LOG") || loop=""
    if [ -n "$loop" ]; then
      sudo mkntfs -F -L WINDOWS "${loop}p2" >>"$MAIN_LOG" 2>&1 || sudo mkfs.ntfs -F -L WINDOWS "${loop}p2" >>"$MAIN_LOG" 2>&1 || true
      sudo mkdir -p /mnt/cb3100-internal
      if sudo mount -t ntfs3 "${loop}p2" /mnt/cb3100-internal 2>>"$MAIN_LOG" || sudo mount "${loop}p2" /mnt/cb3100-internal 2>>"$MAIN_LOG"; then
        echo "WINDOWS-INTERNAL-MARKER $PRIV_TOKEN" | sudo tee /mnt/cb3100-internal/windows-marker.txt >/dev/null
        sudo mkdir -p /mnt/cb3100-internal/Users/Test/Documents
        echo "user document that Tab must never modify" | sudo tee /mnt/cb3100-internal/Users/Test/Documents/keep.txt >/dev/null
        sudo umount /mnt/cb3100-internal
        jset coexistence internal_fs "NTFS (real, mkntfs)"
      else
        jset coexistence internal_fs "NTFS format attempted; marker write via mount failed (see log)"
      fi
      sudo losetup -d "$loop" >>"$MAIN_LOG" 2>&1 || true
    fi
  else
    mkntfs -F -L WINDOWS "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1 || mkfs.ntfs -F -L WINDOWS "$INTERNAL_IMG" >>"$MAIN_LOG" 2>&1 || true
    jset coexistence internal_fs "NTFS whole-image fallback (no GPT/ESP)"
  fi
  INTERNAL_HASH_BEFORE=$(sha256sum "$INTERNAL_IMG" | awk '{print $1}')
  jset coexistence internal_hash_before "$INTERNAL_HASH_BEFORE"
  log "internal disk sha256 (before): $INTERNAL_HASH_BEFORE"
}

make_shared_disk() {
  [ -f "$SHARED_IMG" ] && return 0
  log "creating exFAT shared disk (label TABSHARED)"
  truncate -s 1G "$SHARED_IMG"
  if mkfs.exfat -n TABSHARED "$SHARED_IMG" >>"$MAIN_LOG" 2>&1; then
    jset coexistence shared_fs "exFAT (real)"
  else
    mkfs.vfat -n TABSHARED "$SHARED_IMG" >>"$MAIN_LOG" 2>&1
    jset coexistence shared_fs "FAT fallback (exfatprogs unavailable — exFAT specifics unproven)"
  fi
}

# ===========================================================================
# QEMU per-profile boot machinery
# ===========================================================================
QEMU_PID=""; MON_SOCK=""; SER_SOCK=""; SERIAL_LOG=""; QEMU_LOG=""
SSH_USER_USED=""; SSH_PASS_USED=""; ADB_TARGET=""; GUEST_ADB_SERIAL=""
T0=0; T_READY=0; T_ANDROID=0
CURRENT_EDITION=""; CURRENT_IMAGE=""; EXPECTED_LABEL=""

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
serial_has() { grep -qiE "$1" "$SERIAL_LOG" 2>/dev/null; }

ssh_try() { # user pass cmd...
  local u="$1" p="$2"; shift 2
  sshpass -p "$p" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o ConnectTimeout=8 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -p "$SSH_PORT" "$u@127.0.0.1" "$@" 2>/dev/null
}
ssh_guest() {
  if [ -n "$SSH_USER_USED" ]; then ssh_try "$SSH_USER_USED" "$SSH_PASS_USED" "$@"; return $?; fi
  local pair u p
  for pair in "lab lab" "tab live" "tab tab" "s26 live" "s26 s26"; do
    u=${pair%% *}; p=${pair##* }
    if ssh_try "$u" "$p" true; then SSH_USER_USED="$u"; SSH_PASS_USED="$p"; log "ssh creds: $u (lab-only)"; ssh_try "$u" "$p" "$@"; return $?; fi
  done
  return 1
}
ssh_up() { ssh_guest true; }
ssh_sudo() { ssh_guest "sudo -n $1" || ssh_guest "echo $SSH_PASS_USED | sudo -S $1"; }
GUEST_ADB_SERIAL=""
# App-proof transport: `waydroid shell` over ssh. adb handshake wedges
# after adbd restarts (runs 50674060559/50707948060); waydroid shell is
# proven reliable in diag. ADB_TARGET=wshell routes every adb_* helper
# through wshell. adb itself is one-shot bonus evidence only.
DATA_HOST_PATH=""
wshell() { # run a command inside Android via waydroid shell over ssh
  local cmd="$*" esc
  esc=$(printf %s "$cmd" | sed "s/'/'\\\\''/g")
  ssh_sudo "timeout 60 waydroid shell -- sh -c '$esc'" 2>/dev/null | tr -d '\r'
}
data_host_path() {
  if [ -z "$DATA_HOST_PATH" ]; then
    DATA_HOST_PATH=$(ssh_sudo "awk '\$1==\"lxc.mount.entry\" && \$4==\"data\" {print \$3}' /var/lib/waydroid/lxc/waydroid/config" 2>/dev/null | tr -d '\r' | head -1)
    [ -z "$DATA_HOST_PATH" ] && DATA_HOST_PATH="/home/s26/.local/share/waydroid/data"
  fi
  printf %s "$DATA_HOST_PATH"
}
adb_shell() {
  if [ "$ADB_TARGET" = "wshell" ]; then wshell "$@"
  elif [ "$ADB_TARGET" = "guest" ]; then ssh_sudo "timeout 30 adb -s $GUEST_ADB_SERIAL shell $*" 2>/dev/null | tr -d '\r'
  else adb -s "$ADB_TARGET" shell "$@" 2>/dev/null; fi
}
adb_logcat() {
  if [ "$ADB_TARGET" = "wshell" ]; then wshell logcat "$@"
  elif [ "$ADB_TARGET" = "guest" ]; then ssh_sudo "timeout 60 adb -s $GUEST_ADB_SERIAL logcat $*" 2>/dev/null | tr -d '\r'
  else adb -s "$ADB_TARGET" logcat "$@" 2>/dev/null; fi
}
adb_install() { # $1 runner-side apk path
  if [ "$ADB_TARGET" = "wshell" ]; then
    ssh_guest "cat > /tmp/cb3100-install.apk" < "$1" && ssh_sudo "timeout 300 sudo -n -u s26 waydroid app install /tmp/cb3100-install.apk"
  elif [ "$ADB_TARGET" = "guest" ]; then
    ssh_guest "cat > /tmp/cb3100-install.apk" < "$1" && ssh_sudo "timeout 300 adb -s $GUEST_ADB_SERIAL install -r -g /tmp/cb3100-install.apk"
  else timeout 300 adb -s "$ADB_TARGET" install -r -g "$1"; fi
}
adb_screencap() {
  if [ "$ADB_TARGET" = "wshell" ]; then
    wshell screencap -p /data/local/tmp/cb3100-shot.png >/dev/null 2>&1 || true
    local dhp; dhp=$(data_host_path)
    ssh_sudo "cat $dhp/local/tmp/cb3100-shot.png" > "$SHOTS/$1.png" 2>/dev/null || true
    if ! head -c 4 "$SHOTS/$1.png" 2>/dev/null | grep -q PNG; then
      wshell "base64 /data/local/tmp/cb3100-shot.png" | tr -d '\r' | base64 -d > "$SHOTS/$1.png" 2>/dev/null || true
    fi
  elif [ "$ADB_TARGET" = "guest" ]; then
    ssh_sudo "timeout 30 adb -s $GUEST_ADB_SERIAL shell screencap -p /sdcard/cb3100-shot.png >/dev/null 2>&1; timeout 30 adb -s $GUEST_ADB_SERIAL pull /sdcard/cb3100-shot.png /tmp/cb3100-shot.png >/dev/null 2>&1; cat /tmp/cb3100-shot.png" > "$SHOTS/$1.png" 2>/dev/null || true
  else
    adb -s "$ADB_TARGET" exec-out screencap -p > "$SHOTS/$1.png" 2>/dev/null || true
  fi
  if [ -s "$SHOTS/$1.png" ]; then log "adb shot $1.png"; return 0; fi
  log "adb shot $1 failed; QEMU fallback"; qemu_screendump "$1-qemu-fallback"; return 1
}

# start_qemu PROF RAM SMP CPU GPU XRES YRES MAC MFR PROD IMAGE PERSIST_IMG WITH_INTERNAL WITH_USB
# PERSIST_IMG: this edition's persistence disk only (empty = none attached).
# The other edition's volume is NEVER attached (one edition per stick).
start_qemu() {
  local prof="$1" ram="$2" smp="$3" cpu="$4" gpu="$5" xres="$6" yres="$7" mac="$8" mfr="$9" prod="${10}" image="${11}" persist_img="${12}" withinternal="${13}" withusb="${14}"
  MON_SOCK="$OUT_DIR/mon-$prof.sock"; SER_SOCK="$OUT_DIR/ser-$prof.sock"
  SERIAL_LOG="$LOGS/serial-$prof.log"; QEMU_LOG="$LOGS/qemu-$prof.log"
  rm -f "$MON_SOCK" "$SER_SOCK"; : > "$SERIAL_LOG"
  local -a args=(
    -machine q35,accel=kvm -cpu "$cpu" -m "$ram" -smp "$smp"
    -display gtk,gl=on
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
    virtio-gpu-pci) args+=(-device "virtio-gpu-gl-pci,xres=$xres,yres=$yres") ;;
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
      local imgfmt=raw; case "$image" in *.qcow2) imgfmt=qcow2 ;; esac
      args+=(-drive "file=$image,format=$imgfmt,if=none,id=stick,readonly=on" -device "usb-storage,drive=stick,bootindex=0,removable=true")
      jsetp "$prof" boot_device "usb-storage (xHCI)"
    elif [ "${image##*.}" = "iso" ]; then
      args+=(-cdrom "$image" -boot order=d); jsetp "$prof" boot_device "cdrom"
    else
      args+=(-drive "file=$image,format=qcow2,if=none,id=stick,snapshot=on" -device "virtio-blk-pci,drive=stick,bootindex=0"); jsetp "$prof" boot_device "virtio snapshot"
    fi
    if [ -n "$persist_img" ] && [ -f "$persist_img" ]; then
      args+=(-drive "file=$persist_img,format=raw,if=none,id=persist" -device "usb-storage,drive=persist,removable=true")
    fi
    [ -f "$SHARED_IMG" ] && args+=(-drive "file=$SHARED_IMG,format=raw,if=none,id=shared" -device "usb-storage,drive=shared,removable=true")
  fi
  if [ "$withinternal" = "1" ]; then
    args+=(-drive "file=$INTERNAL_IMG,format=raw,if=none,id=internal" -device "virtio-blk-pci,drive=internal,bootindex=1")
  fi
  log "[$prof] QEMU edition=$CURRENT_EDITION image=$image persist=${persist_img:-none} ram=$ram smp=$smp cpu=$cpu gpu=$gpu ${xres}x${yres} mac=$mac dmi='$mfr/$prod' usb=$withusb internal=$withinternal"
  jsetp "$prof" edition "$CURRENT_EDITION"
  jsetp "$prof" hw "ram=${ram}MB smp=$smp cpu=$cpu gpu=$gpu display=${xres}x${yres} mac=$mac dmi=$mfr/$prod persist=${persist_img:-none}"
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
  SSH_USER_USED=""; SSH_PASS_USED=""; ADB_TARGET=""; GUEST_ADB_SERIAL=""
  adb disconnect >/dev/null 2>&1 || true
}

grub_select() { # $1 profile $2 entry-index
  local prof="$1" entry="$2"
  sleep 4
  qemu_screendump "$prof-00-grub"
  local i
  for ((i=0; i<entry; i++)); do sendkey down; done
  sendkey ret
  log "[$prof] GRUB entry $entry selected via sendkey (0 kiosk, 1 safe, 2 desktop, 3 no-persistence)"
  jsetp "$prof" grub_entry_requested "$entry"
  sleep 3; qemu_screendump "$prof-00b-after-grub"
}

# watch_no_prompt PROFILE SECONDS: returns 0 if no LUKS prompt seen.
watch_no_prompt() {
  local prof="$1" secs="${2:-60}" prompted=0 i
  for i in $(seq 1 $((secs / 5))); do
    serial_has "Enter passphrase|Please unlock|passphrase for" && prompted=1 && break
    serial_has "CB3100_READY" && break
    sleep 5
  done
  jsetp "$prof" luks_prompt_seen "$prompted"
  [ "$prompted" = "0" ]
}

# wait_linux PROFILE: sets T_READY; evidence: serial marker > ssh > frame progression
wait_linux() {
  local prof="$1" grub_hash="" last_hash="" stable=0
  [ -f "$SHOTS/$prof-00-grub.png" ] && grub_hash=$(shot_hash "$SHOTS/$prof-00-grub.png")
  for i in $(seq 1 72); do
    kill -0 "$QEMU_PID" 2>/dev/null || { jsetp "$prof" boot_evidence "qemu-died"; return 1; }
    if serial_has "Failed to boot both|you need to load the kernel"; then jsetp "$prof" boot_evidence "grub-kernel-not-found"; jsetp "$prof" boot_ok "0"; return 1; fi
    if serial_has "Dropping to a shell|ALERT!.*does not exist"; then jsetp "$prof" boot_evidence "initramfs-shell-root-missing"; jsetp "$prof" boot_ok "0"; return 1; fi
    if serial_has "CB3100_READY"; then T_READY=$(now_s); jsetp "$prof" boot_evidence "serial:CB3100_READY"; break; fi
    if ssh_up; then T_READY=$(now_s); jsetp "$prof" boot_evidence "ssh-up"; break; fi
    if serial_has "tab-universal login:"; then T_READY=$(now_s); jsetp "$prof" boot_evidence "serial:getty-login"; break; fi
    if [ $((i % 3)) -eq 0 ]; then
      qemu_screendump "$prof-00c-wait-$i"
      local h=""; [ -f "$SHOTS/$prof-00c-wait-$i.png" ] && h=$(shot_hash "$SHOTS/$prof-00c-wait-$i.png")
      if [ -n "$h" ] && [ "$h" != "$grub_hash" ]; then
        if [ "$h" = "$last_hash" ]; then stable=$((stable+1)); else stable=0; fi
        last_hash="$h"
        if [ "$stable" -ge 1 ] && serial_has "Linux version|CB3100_READY"; then T_READY=$(now_s); jsetp "$prof" boot_evidence "frame+serial-kernel"; break; fi
      fi
    fi
    sleep 10
  done
  if [ "$T_READY" = "0" ] || [ -z "$T_READY" ]; then jsetp "$prof" boot_ok "0"; return 1; fi
  jsetp "$prof" boot_ok "1"; jsetpn "$prof" boot_to_ready_s "$(elapsed "$T0")"
  [ -n "$CURRENT_EDITION" ] && jset_timing "$CURRENT_EDITION" "$prof" boot_to_ready_s "$(elapsed "$T0")"
  log "[$prof] Linux ready in $(elapsed "$T0")s"
  qemu_screendump "$prof-01-kiosk"
  return 0
}

# luks_unlock PROFILE WRONG_COUNT [PASS]: drive initramfs passphrase prompt.
# WRONG_COUNT wrong submissions first (each must leave the system locked at
# the retry prompt), then the correct passphrase. Records unlock_seconds
# (correct submit -> persistence mounted) + method + per-attempt evidence.
luks_unlock() {
  local prof="$1" wrong_count="$2" pass="${3:-$LUKS_PASS}"
  local submit_t=0 method=""
  log "[$prof] waiting for LUKS prompt (wrong_count=$wrong_count, up to 180s)"
  for i in $(seq 1 45); do
    if serial_has "Failed to boot both|you need to load the kernel"; then log "[$prof] GRUB kernel error before LUKS prompt; aborting unlock"; jsetp "$prof" luks_prompt "grub-kernel-error"; jsetp "$prof" luks_unlock_ok "0-grub-kernel-error"; return 1; fi
    if serial_has "Enter passphrase|Please unlock|passphrase for|Unlocking|Cryptsetup|cryptsetup"; then method="serial-prompt-seen"; break; fi
    if serial_has "CB3100_READY"; then log "[$prof] ready without prompt?!"; jsetp "$prof" luks_prompt "absent-ready"; jsetp "$prof" luks_unlock_ok "0-no-prompt"; return 1; fi
    sleep 4
  done
  if [ -z "$method" ]; then
    log "[$prof] LUKS prompt NOT seen in 180s; dumping serial tail to diag"
    jsetp "$prof" luks_prompt "not-seen-180s"; jsetp "$prof" luks_unlock_ok "0-prompt-not-seen"
    qemu_screendump "$prof-00l-luks-prompt-missing"
    tail -n 120 "$SERIAL_LOG" > "$LOGS/luks-fail-$prof.txt" 2>/dev/null || true
    return 1
  fi
  qemu_screendump "$prof-00l-luks-prompt"
  submit_pass() { # $1 pass $2 label
    log "[$prof] submitting passphrase ($2) via serial + sendkey fallback watch"
    serial_send "$1"
    sleep 20
    if ! serial_has "persistence|Mounted|overlay|CB3100_READY|Reached target|Started|No key available|incorrect|Failed to unlock"; then
      log "[$prof] serial submit inconclusive; typing via sendkey"
      type_text "$1"; method="${method}+sendkey"
    else method="${method}+serial"; fi
  }
  local w locked_all=1
  for w in $(seq 1 "$wrong_count"); do
    submit_pass "$WRONG_PASS" "wrong-$w"
    sleep 10; qemu_screendump "$prof-00l-wrong-pass-$w"
    if serial_has "No key available with this passphrase"; then
      jsetp "$prof" "wrong_pass_${w}_retry_evidence" "cryptsetup: No key available with this passphrase (serial)"
    else
      jsetp "$prof" "wrong_pass_${w}_retry_evidence" "NO cryptsetup rejection in serial (frame $prof-00l-wrong-pass-$w.png inspect manually)"
    fi
    if ! serial_has "Linux version|Please unlock|Enter passphrase|passphrase for|No key available|Begin: Running|initramfs"; then
      # Kernel-booted evidence: the initramfs LUKS prompt itself (the
      # "Linux version" banner is suppressed by quiet+loglevel=3 on
      # serial; runs 50534525504/50557511785 false-invalidated on it).
      jsetp "$prof" "wrong_pass_${w}_still_locked" "0-NO-KERNEL-BOOT-PROOF-INVALID"; locked_all=0
    elif serial_has "CB3100_READY" || ssh_up; then
      jsetp "$prof" "wrong_pass_${w}_still_locked" "0-BOOTED-DESPITE-WRONG-PASS"; locked_all=0
    elif serial_has "No key available with this passphrase"; then
      jsetp "$prof" "wrong_pass_${w}_still_locked" "1"
    else
      jsetp "$prof" "wrong_pass_${w}_still_locked" "0-NO-CRYPTSETUP-REJECTION"; locked_all=0
    fi
    log "[$prof] wrong attempt $w: still_locked=$(vget "d['profiles'].get('$prof',{}).get('wrong_pass_${w}_still_locked','?')")"
  done
  [ "$wrong_count" -gt 0 ] && jsetp "$prof" wrong_pass_all_locked "$locked_all"
  submit_t=$(now_s)
  submit_pass "$pass" "correct"
  local mounted=0
  for i in $(seq 1 36); do
    if serial_has "persistence.*mount|Mounted.*persistence|overlay.*persistence"; then mounted=1; break; fi
    if ssh_up && ssh_guest "mount | grep -qi persistence"; then mounted=1; break; fi
    if serial_has "CB3100_READY"; then mounted=1; break; fi
    if serial_has "tab-universal login:"; then mounted=1; break; fi
    sleep 5
  done
  local unlock_s=$(( $(now_s) - submit_t ))
  jsetp "$prof" luks_unlock_method "$method"
  jsetpn "$prof" unlock_seconds "$unlock_s"
  [ -n "$CURRENT_EDITION" ] && jset_timing "$CURRENT_EDITION" "$prof" unlock_seconds "$unlock_s"
  if [ "$mounted" = "1" ]; then
    jsetp "$prof" luks_unlock_ok "1"; log "[$prof] LUKS unlocked, persistence mounted (${unlock_s}s submit->mounted)"
    return 0
  fi
  jsetp "$prof" luks_unlock_ok "0"; log "[$prof] LUKS unlock NOT confirmed"
  qemu_screendump "$prof-00l-unlock-failed"
  tail -n 80 "$SERIAL_LOG" > "$LOGS/luks-fail-$prof.txt" 2>/dev/null || true
  return 1
}

serial_diag() { # $1 profile — log in on ttyS0 (lab/lab, LAB_MODE only) and dump guest state to logs/diag-$prof.txt
  local prof="$1"
  log "[$prof] serial diagnostics via ttyS0 login"
  serial_send "lab"; sleep 3
  serial_send "lab"; sleep 5
  serial_send "echo CB3100_DIAG_BEGIN; id; ip -br a; systemctl --failed --no-pager; echo ---GREETD---; sudo -n systemctl status greetd --no-pager -l | head -30; sudo -n journalctl -b -u greetd --no-pager -n 100"
  sleep 8
  serial_send "echo ---WAYDROID---; sudo -n journalctl -b -u waydroid-container --no-pager -n 60; echo ---FIRSTBOOT---; sudo -n journalctl -b -u s26-firstboot -u s26-probe --no-pager -n 60; echo ---SESSIONLOG---; cat /run/user/1000/s26-session.log 2>&1 | tail -60; ls -la /run/user/1000/ 2>&1 | head"
  sleep 8
  serial_send "echo ---SSH---; ss -tln | head -20; sudo -n sshd -T 2>/dev/null | grep -iE 'passwordauth|pubkeyauth|permitroot|usepam'; echo ---DRI---; ls -la /dev/dri/ 2>&1"
  sleep 8
  serial_send "echo ---RUN---; ls /run/s26/ 2>&1; cat /run/s26/env 2>&1; echo ---WD---; waydroid status 2>&1 | head -20; ls /var/lib/waydroid/ 2>&1 | head; echo ---MOUNTS---; mount | grep -iE 'persistence|overlay|squashfs'; echo ---BUNDLE---; ls /usr/share/s26/bundle/ 2>&1 | head; echo CB3100_DIAG_END"
  local i
  for i in $(seq 1 24); do serial_has "CB3100_DIAG_END" && break; sleep 5; done
  sed -n '/CB3100_DIAG_BEGIN/,/CB3100_DIAG_END/p' "$SERIAL_LOG" > "$LOGS/diag-$prof.txt" 2>/dev/null || true
  log "[$prof] serial diag captured: logs/diag-$prof.txt ($(wc -c < "$LOGS/diag-$prof.txt" 2>/dev/null || echo 0) bytes)"
}

collect_linux() { # $1 profile — inventory, live-mode + label evidence, pc-profile, RTC, benchmark
  local prof="$1"
  local si ssh_ready=0
  for si in $(seq 1 12); do if ssh_up; then ssh_ready=1; break; fi; sleep 10; done
  if [ "$ssh_ready" != "1" ]; then
    jsetp "$prof" ssh_ok "0"; log "[$prof] ssh unavailable after retries; verbose ssh diag + serial diagnostics"
    { nc -vz -w 5 127.0.0.1 "$SSH_PORT" 2>&1; sshpass -p lab ssh -v -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=8 -p "$SSH_PORT" lab@127.0.0.1 true 2>&1 | tail -30; } > "$LOGS/ssh-diag-$prof.txt" 2>&1 || true
    serial_diag "$prof"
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
    echo "== lab helpers =="; ssh_guest 'ls -l /usr/local/bin/tab-lab-luks-setup /usr/local/bin/s26-lab-luks-setup /usr/local/bin/tab-mount-windows-ro /usr/local/bin/s26-mount-windows-ro 2>&1; command -v tab-persistence-backup s26-persistence-backup tab-persistence-backup.sh s26-persistence-backup.sh 2>&1; ls /usr/share/tab/ /usr/share/s26/ 2>&1 | head'
  } > "$LOGS/linux-$prof.txt" 2>&1 || true
  local cmdline; cmdline=$(ssh_guest cat /proc/cmdline | tr -d '\r')
  jsetp "$prof" kernel_cmdline "$cmdline"
  # Edition + GRUB entry verification from cmdline (per-edition GRUB 0..3)
  local cmd_edition; cmd_edition=$(printf '%s' "$cmdline" | tr ' ' '\n' | grep -iE '^(tab|s26)\.(edition|version)=' | head -1 | cut -d= -f2)
  jsetp "$prof" cmdline_edition "${cmd_edition:-absent}"
  case "$cmdline" in
    *tab.session=desktop*|*s26.session=desktop*) jsetp "$prof" grub_entry_verified "2-fallback-desktop" ;;
    *tab.graphics=safe*|*s26.graphics=safe*) jsetp "$prof" grub_entry_verified "1-safe-graphics" ;;
    *persistence-encryption=luks*) jsetp "$prof" grub_entry_verified "0-kiosk-tab-private-luks" ;;
    *persistence-label=tabopen*|*persistence-label=s26open*) jsetp "$prof" grub_entry_verified "0-kiosk-tab-open" ;;
    *persistence*) jsetp "$prof" grub_entry_verified "0-kiosk-persistence-other" ;;
    *) jsetp "$prof" grub_entry_verified "3-no-persistence-or-unknown" ;;
  esac
  local mounts; mounts=$(ssh_guest mount)
  printf '%s' "$mounts" | grep -qi squashfs && jsetp "$prof" live_squashfs "1" || jsetp "$prof" live_squashfs "0"
  printf '%s' "$mounts" | grep -qi overlay && jsetp "$prof" live_overlay "1" || jsetp "$prof" live_overlay "0"
  if printf '%s' "$mounts" | grep -qi persistence; then
    jsetp "$prof" persistence_mounted "1"
    jsetp "$prof" persistence_mount_line "$(printf '%s' "$mounts" | grep -i persistence | head -1)"
  else jsetp "$prof" persistence_mounted "0"; fi
  # --- label-selection evidence (per boot): cmdline label vs mounted label ---
  local exp_label="$EXPECTED_LABEL"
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
    if [ "$plabel" = "$exp_label" ] && [ "$cmd_label" = "$exp_label" ]; then jsetp "$prof" label_selection_ok "1"; else jsetp "$prof" label_selection_ok "0"; fi
  else jsetp "$prof" label_selection_ok "na"; fi
  {
    echo "profile=$prof edition=$CURRENT_EDITION expected_label=$exp_label cmdline_label=${cmd_label:-absent} cmdline_edition=${cmd_edition:-absent}"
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
  for cand in /home/tab/.local/share/tab/pc-profile.json /home/s26/.local/share/s26/pc-profile.json '$HOME/.local/share/tab/pc-profile.json' '$HOME/.local/share/s26/pc-profile.json'; do
    pcp=$(ssh_guest "cat $cand 2>/dev/null")
    [ -n "$pcp" ] && break
  done
  if [ -n "$pcp" ]; then
    printf '%s' "$pcp" > "$LOGS/pc-profile-$prof.json"
    jsetp "$prof" pc_profile_present "1"; jsetp "$prof" pc_profile_file "logs/pc-profile-$prof.json"
    local tier; tier=$(printf '%s' "$pcp" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('speed_tier') or d.get('stick_speed_tier') or d.get('rtc_mode') or '')" 2>/dev/null)
    [ -n "$tier" ] && jsetp "$prof" pc_profile_speed_or_rtc "$tier"
  else
    jsetp "$prof" pc_profile_present "0 (tab-probe/pc-profile not in image yet — base gap)"
  fi
  # Stick benchmark if present
  local bench=""
  for b in /usr/local/bin/tab-stick-benchmark /usr/local/bin/tab-benchmark /usr/local/bin/tab-speed /usr/local/bin/s26-stick-benchmark /usr/local/bin/s26-benchmark /usr/local/bin/s26-speed; do
    bench=$(ssh_guest "test -x $b && timeout 120 $b 2>&1 | head -40")
    [ -n "$bench" ] && { printf '%s' "$bench" > "$LOGS/benchmark-$prof.txt"; jsetp "$prof" benchmark_file "logs/benchmark-$prof.txt"; break; }
  done
  [ -z "$bench" ] && jsetp "$prof" benchmark "absent (no benchmark binary in image; speed tier unmeasured in lab)"
  {
    echo "== waydroid-container journal =="; ssh_sudo "journalctl -u waydroid-container --no-pager -n 80"
    echo "== waydroid log =="; ssh_guest 'cat /var/lib/waydroid/waydroid.log 2>/dev/null | tail -80; ls /var/log/waydroid* 2>/dev/null'
  } > "$LOGS/waydroid-container-$prof.txt" 2>&1 || true
  return 0
}

# Run a shell script on the guest as root via a base64 hand-off. Compound
# `sudo -n cmd1; cmd2` strings only sudo the FIRST command (the rest run
# as the lab user and fail: "Action shell needs root access"), and nested
# waydroid-shell quoting through ssh is fragile; a decoded script file
# avoids both. Scripts must end with exit 0 and echo per-step rc values.
run_guest_script() { # $1 name, $2 script text
  local name="$1" script="$2" b64
  b64=$(printf %s "$script" | base64 -w0)
  ssh_sudo "sh -c 'echo $b64 | base64 -d > /tmp/$name && sh /tmp/$name'"
  echo "guest-script $name rc=$?" >>"$MAIN_LOG"
}

# Pre-authorize the runner adb key inside the guest and restart adbd on
# TCP 5555. The /data host path is discovered from the LXC config at
# runtime and the key is written to every candidate path with explicit
# ls -ln evidence (no silent || true on the ls). Ownership is mapped from
# the host uid of /data/system (container system=1000, shell=2000, so
# shell gid = system host uid + 1000); mode 640 system:shell is what
# adbd expects for /data/misc/adb/adb_keys.
adb_preauthorize() { # $1 profile
  local prof="$1"
  adb start-server >/dev/null 2>&1 || true
  local pubkey_b64=""; [ -f "$HOME/.android/adbkey.pub" ] && pubkey_b64=$(base64 -w0 < "$HOME/.android/adbkey.pub")
  if [ -z "$pubkey_b64" ]; then log "[$prof] no runner adb pubkey at $HOME/.android/adbkey.pub"; return 1; fi
  local script
  script=$(cat <<'GUESTEOF'
#!/bin/sh
set +e
echo "== adb preauth: discovery =="
ls -ld /var/lib/waydroid/data /var/lib/waydroid/data/misc /var/lib/waydroid/data/misc/adb 2>&1
echo "-- lxc config mount/data lines --"
grep -nE 'mount|data|overlay' /var/lib/waydroid/lxc/waydroid/config 2>&1 | head -60
echo "-- lxc dir --"; ls -l /var/lib/waydroid/lxc/waydroid/ 2>&1
echo "-- waydroid status --"; waydroid status 2>&1
echo "-- find adb_keys / misc (host) --"
find /var/lib/waydroid -maxdepth 5 -name adb_keys 2>/dev/null
find /var/lib/waydroid -maxdepth 4 -type d -name misc 2>/dev/null
CANDS="/var/lib/waydroid/data"
extra=$(awk '$1=="lxc.mount.entry" && $4=="data" {print $3}' /var/lib/waydroid/lxc/waydroid/config 2>/dev/null)
for e in $extra; do case " $CANDS " in *" $e "*) ;; *) CANDS="$CANDS $e";; esac; done
echo "candidate /data host paths: $CANDS"
for d in $CANDS; do
  echo "-- write key under $d"
  mkdir -p "$d/misc/adb"; echo "mkdir rc=$?"
  printf %s '__PUBKEY_B64__' | base64 -d > "$d/misc/adb/adb_keys"; echo "write rc=$?"
  sysuid=$(stat -c %u "$d/system" 2>/dev/null)
  echo "host uid of $d/system: ${sysuid:-unknown}"
  if [ -n "$sysuid" ]; then shellgid=$((sysuid+1000)); chown "$sysuid:$shellgid" "$d/misc/adb/adb_keys"; echo "chown $sysuid:$shellgid rc=$?"; fi
  chmod 640 "$d/misc/adb/adb_keys"; echo "chmod rc=$?"
  ls -ln "$d/misc/adb/adb_keys"; echo "ls rc=$?"
  ls -l "$d/misc/adb/" 2>&1
done
echo "== adb preauth: in-container key write (primary) =="
# Host-path writes missed: /var/lib/waydroid/data did not exist (the
# container /data lives in the overlay upperdir). Write inside the
# container where /data/misc/adb is unambiguous.
waydroid shell -- sh -c 'mkdir -p /data/misc/adb; echo __PUBKEY_B64__ | base64 -d > /data/misc/adb/adb_keys; chown system:shell /data/misc/adb/adb_keys; chmod 640 /data/misc/adb/adb_keys; ls -ln /data/misc/adb/adb_keys; cat /data/misc/adb/adb_keys' 2>&1
echo "container write rc=$?"
echo "== adb preauth: restart adbd on TCP 5555 =="
waydroid shell -- setprop service.adb.tcp.port 5555 2>&1; echo "setprop rc=$?"
waydroid shell -- setprop ctl.restart adbd 2>&1; echo "ctl.restart rc=$?"
sleep 4
waydroid shell -- getprop service.adb.tcp.port 2>&1
waydroid shell -- getprop init.svc.adbd 2>&1
echo "== adb preauth: open adbd tcp in container firewall =="
# adbd listens on *:5555 and ping works, but guest TCP is refused:
# netd INPUT policy rejects network adb unless framework enables it.
# setprop bypasses AdbService, so add the accept rule directly.
waydroid shell -- sh -c 'iptables -I INPUT 1 -p tcp --dport 5555 -j ACCEPT 2>&1; iptables -I fw_INPUT 1 -p tcp --dport 5555 -j ACCEPT 2>&1; ip6tables -I INPUT 1 -p tcp --dport 5555 -j ACCEPT 2>&1; ip6tables -I fw_INPUT 1 -p tcp --dport 5555 -j ACCEPT 2>&1; echo "-- iptables INPUT --"; iptables -L INPUT -n --line-numbers 2>&1 | head -20; echo "-- iptables fw_INPUT --"; iptables -L fw_INPUT -n --line-numbers 2>&1 | head -20; echo "-- ip6tables INPUT --"; ip6tables -L INPUT -n --line-numbers 2>&1 | head -20; echo "-- ip6tables fw_INPUT --"; ip6tables -L fw_INPUT -n --line-numbers 2>&1 | head -20' 2>&1
echo "== adb preauth: adbd listening probes =="
waydroid shell -- ps -A 2>&1 | grep -E 'adbd' || echo "no adbd in ps"
waydroid shell -- sh -c 'ss -tlnp 2>/dev/null || netstat -tlnp 2>/dev/null || cat /proc/net/tcp' 2>&1 | head -30
wip=$(waydroid status 2>/dev/null | grep -i "IP address" | awk '{print $NF}')
echo "container ip: ${wip:-unknown}"
waydroid shell -- ip addr show eth0 2>&1 | head -20
waydroid shell -- sh -c 'cat /proc/net/tcp6 2>/dev/null | grep -i 15B3; cat /proc/net/tcp 2>/dev/null | grep -i 15B3' 2>&1
if [ -n "$wip" ]; then
  # NOTE: guest scripts run under dash (sh), which has no /dev/tcp;
  # use bash explicitly or the probe always reports refused.
  bash -c "exec 3<>/dev/tcp/$wip/5555" 2>/dev/null && echo "guest->container tcp4 5555: OPEN" || echo "guest->container tcp4 5555: CLOSED/REFUSED"
  ping -c1 -W2 "$wip" 2>&1 | tail -2
fi
wip6=$(waydroid shell -- sh -c 'ip -6 addr show eth0 scope global 2>/dev/null | grep inet6 | head -1' 2>/dev/null | awk '{print $2}' | cut -d/ -f1)
[ -z "$wip6" ] && wip6=$(waydroid shell -- sh -c 'ip -6 addr show eth0 scope link 2>/dev/null | grep inet6 | head -1' 2>/dev/null | awk '{print $2}' | cut -d/ -f1)
echo "container ip6: ${wip6:-none}"
if [ -n "$wip6" ]; then
  case "$wip6" in fe80:*) t6="$wip6%waydroid0";; *) t6="$wip6";; esac
  bash -c "exec 3<>/dev/tcp/$t6/5555" 2>/dev/null && echo "guest->container tcp6 5555 ($t6): OPEN" || echo "guest->container tcp6 5555 ($t6): CLOSED/REFUSED"
fi
VSOCK_CID=$(python3 - <<'PYEOF' 2>/dev/null
import socket, sys
for cid in range(2,21):
    try:
        sk=socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM); sk.settimeout(1)
        sk.connect((cid,5555)); sk.close()
        print(cid); sys.exit(0)
    except Exception:
        pass
print("")
PYEOF
)
echo "vsock adbd cid found: ${VSOCK_CID:-none}"
python3 - <<'PYEOF' 2>&1
import socket
for cid in range(2,21):
    try:
        sk=socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM); sk.settimeout(1)
        sk.connect((cid,5555)); print(f"guest vsock cid={cid} port 5555: OPEN"); sk.close()
    except Exception as e:
        print(f"guest vsock cid={cid} port 5555: FAIL {e}")
PYEOF
if [ -n "$VSOCK_CID" ]; then
  echo "$VSOCK_CID" > /tmp/cb3100-vsock-cid
  echo "== adb preauth: vsock bridge guest:5555 -> vsock:$VSOCK_CID:5555 =="
  pkill -f cb3100-vsock-bridge 2>/dev/null || true
  if command -v socat >/dev/null 2>&1; then
    nohup socat TCP-LISTEN:5555,fork,reuseaddr,bind=127.0.0.1 "VSOCK-CONNECT:$VSOCK_CID:5555" >/tmp/cb3100-vsock-bridge.log 2>&1 &
    echo "socat bridge started pid $!"
  else
    cat > /tmp/cb3100-vsock-bridge.py <<'BRIDGEEOF'
import socket, threading, sys
CID=int(sys.argv[1])
def pump(a,b):
    try:
        while True:
            d=a.recv(65536)
            if not d: break
            b.sendall(d)
    except Exception: pass
    try: b.shutdown(socket.SHUT_RDWR)
    except Exception: pass
srv=socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1",5555)); srv.listen(16)
print("bridge listening 127.0.0.1:5555 -> vsock:%d:5555"%CID, flush=True)
while True:
    c,_=srv.accept()
    try:
        v=socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM); v.connect((CID,5555))
    except Exception as e:
        print("vsock connect fail", e, flush=True); c.close(); continue
    threading.Thread(target=pump,args=(c,v),daemon=True).start()
    threading.Thread(target=pump,args=(v,c),daemon=True).start()
BRIDGEEOF
    nohup python3 /tmp/cb3100-vsock-bridge.py "$VSOCK_CID" >/tmp/cb3100-vsock-bridge.log 2>&1 &
    echo "python bridge started pid $!"
  fi
  sleep 2
  bash -c "exec 3<>/dev/tcp/127.0.0.1/5555" 2>/dev/null && echo "guest bridge 127.0.0.1:5555: OPEN" || echo "guest bridge 127.0.0.1:5555: CLOSED"
  cat /tmp/cb3100-vsock-bridge.log 2>/dev/null | head -5
fi
echo "== adb preauth: guest-side adb test =="
if command -v adb >/dev/null 2>&1; then
  mkdir -p /root/.android
  [ -f /root/.android/adbkey ] || adb keygen /root/.android/adbkey >/dev/null 2>&1 || true
  if [ -f /root/.android/adbkey.pub ]; then
    GPUB=$(base64 -w0 < /root/.android/adbkey.pub)
    waydroid shell -- sh -c "echo $GPUB | base64 -d >> /data/misc/adb/adb_keys; chown system:shell /data/misc/adb/adb_keys; chmod 640 /data/misc/adb/adb_keys; wc -l /data/misc/adb/adb_keys" 2>&1
  fi
  adb kill-server >/dev/null 2>&1 || true
  timeout 15 adb connect "${wip:-192.168.240.112}:5555" 2>&1
  timeout 15 adb connect "vsock:2:5555" 2>&1
  [ -n "${VSOCK_CID:-}" ] && [ "$VSOCK_CID" != "2" ] && timeout 15 adb connect "vsock:$VSOCK_CID:5555" 2>&1
  timeout 15 adb connect "127.0.0.1:5555" 2>&1
  adb devices 2>&1
  timeout 15 adb -s "${wip:-192.168.240.112}:5555" shell id 2>&1
  sleep 5
  adb disconnect "${wip:-192.168.240.112}:5555" >/dev/null 2>&1 || true
  timeout 15 adb connect "${wip:-192.168.240.112}:5555" 2>&1
  adb devices 2>&1
  timeout 15 adb -s "${wip:-192.168.240.112}:5555" shell id 2>&1
  timeout 15 adb -s "vsock:2:5555" shell id 2>&1
  [ -n "${VSOCK_CID:-}" ] && timeout 15 adb -s "vsock:$VSOCK_CID:5555" shell id 2>&1
  timeout 15 adb -s "127.0.0.1:5555" shell id 2>&1
else
  echo "guest adb binary absent"
fi
waydroid shell -- logcat -b main -d 2>&1 | grep -iE 'adbd|adb' | tail -20
echo "preauth DONE"; exit 0
GUESTEOF
)
  script=${script//__PUBKEY_B64__/$pubkey_b64}
  log "[$prof] adb preauthorize (key write + adbd restart) via guest script"
  run_guest_script "cb3100-adb-preauth.sh" "$script" >>"$MAIN_LOG" 2>&1
  adb kill-server >/dev/null 2>&1 || true; adb start-server >/dev/null 2>&1 || true
  sleep 2
  log "[$prof] adbd tcp prop: $(ssh_sudo "waydroid shell -- getprop service.adb.tcp.port" 2>/dev/null | tr -d '\r')"
}

wait_android() { # $1 profile [$2 budget seconds, default 2700]
  local prof="$1"
  local budget="${2:-2700}"
  # App-proof transport is `waydroid shell` over ssh (proven in diag).
  # adb is recorded once as bonus evidence and never gates verdicts:
  # repeated adbd restarts wedge the adb handshake (runs 50674060559 /
  # 50707948060: guest tcp4 reached state=device, shell service then
  # died with "error: closed"), while waydroid shell stays reliable.
  # waydroid_ok := boot_completed=1 AND cmd activity get-current-user
  # responds AND HOME role == com.sec.android.app.launcher. The budget
  # covers firstboot provision (10min wait + Tab app installs >19min on
  # runner): provision sets the HOME role when done.
  if [ "$(vget "d['profiles'].get('$prof',{}).get('ssh_ok','')")" = "0" ] && [ "$budget" -gt 300 ]; then budget=300; log "[$prof] ssh down; capping Android wait at ${budget}s"; fi
  local t_start deadline preauth_done=0 bc="" home="" user="" prov="" poll=0
  t_start=$(now_s); deadline=$((t_start + budget))
  ADB_STATE_BONUS=""; ADB_ID_BONUS=""
  while [ "$(now_s)" -lt "$deadline" ]; do
    poll=$((poll+1))
    if ssh_up; then
      bc=$(ssh_sudo "timeout 20 waydroid shell -- getprop sys.boot_completed" 2>/dev/null | tr -d '\r')
      if [ "$bc" = "1" ] && [ "$preauth_done" = "0" ]; then
        log "[$prof] Android boot_completed=1 via ssh; one-shot adb preauth (bonus evidence only, never gates)"
        adb_preauthorize "$prof" || true
        preauth_done=1
        log "[$prof] adbd settle 30s after single restart"
        sleep 30
        local wip; wip=$(ssh_guest 'waydroid status 2>/dev/null | grep -i "IP address" | awk "{print \$NF}"' | tr -d '\r')
        if [ -n "${wip:-}" ]; then
          ssh_sudo "timeout 15 adb connect $wip:5555; adb devices" >>"$MAIN_LOG" 2>&1 || true
          ADB_STATE_BONUS=$(ssh_sudo "adb devices" 2>/dev/null | tr -d '\r' | awk -v s="$wip:5555" '$1==s{print $2}' | head -1)
          ADB_ID_BONUS=$(ssh_sudo "timeout 20 adb -s $wip:5555 shell id" 2>/dev/null | tr -d '\r' | head -1)
          log "[$prof] adb bonus (one guest connect): state=${ADB_STATE_BONUS:-absent} id=${ADB_ID_BONUS:-empty}"
        fi
      fi
      if [ "$bc" = "1" ]; then
        user=$(wshell cmd activity get-current-user | head -1 | tr -d ' \r')
        home=$(wshell cmd role get-role-holders android.app.role.HOME | head -1 | tr -d ' \r')
        prov=$(ssh_guest 'test -f /var/lib/s26/firstboot-done && echo DONE' 2>/dev/null | tr -d '\r')
        log "[$prof] android poll $poll: boot_completed=1 user=${user:-none} home=${home:-none} provision=${prov:-pending} elapsed=$(( $(now_s) - t_start ))s"
        case "$user" in ''|*[!0-9]*) : ;; *)
          if [ "$home" = "com.sec.android.app.launcher" ]; then ADB_TARGET="wshell"; break; fi ;;
        esac
      else
        [ $((poll % 4)) -eq 0 ] && log "[$prof] android poll $poll: boot_completed=${bc:-unreachable} elapsed=$(( $(now_s) - t_start ))s"
      fi
    fi
    sleep 15
  done
  if [ -z "$ADB_TARGET" ]; then
    jsetp "$prof" waydroid_ok "0"; jsetp "$prof" live_container_started "0"
    jsetp "$prof" home_role "${home:-none}"; jsetp "$prof" current_user "${user:-none}"
    jsetp "$prof" adb_state "${ADB_STATE_BONUS:-unproven} (bonus; transport=waydroid-shell)"
    log "[$prof] Android home not proven via waydroid shell (boot_completed=${bc:-none} user=${user:-none} home=${home:-none}) — capturing Android diagnostics via ssh"
    if ssh_up; then
      local diag_script
      diag_script=$(cat <<'GUESTEOF'
#!/bin/sh
set +e
echo "== waydroid status =="; waydroid status 2>&1
echo "== sudo check =="; id; sudo -n id 2>&1
echo "== boot_completed =="; waydroid shell -- getprop sys.boot_completed 2>&1
echo "== BOOTCLASSPATH (derive_classpath output /data/system/environ/classpath) =="
waydroid shell -- cat /data/system/environ/classpath 2>&1
echo "== BOOTCLASSPATH (zygote environ) =="
waydroid shell -- sh -c 'for p in $(pidof zygote64 zygote 2>/dev/null); do echo "zygote pid $p"; tr "\0" "\n" < /proc/$p/environ | grep -E "BOOTCLASSPATH|DEX2OAT"; done' 2>&1
echo "== BOOTCLASSPATH (getprop dalvik.vm.bootclasspath) =="; waydroid shell -- getprop dalvik.vm.bootclasspath 2>&1
echo "== BOOTCLASSPATH (host /proc of container init) =="
cipid=$(lxc-info -n waydroid -pH 2>/dev/null); echo "container init pid: ${cipid:-unknown}"
[ -n "$cipid" ] && tr '\0' '\n' < /proc/$cipid/environ 2>/dev/null | grep -E 'BOOTCLASSPATH|DEX2OAT'
echo "== bootclasspath.pb (container + host overlay) =="
waydroid shell -- sh -c 'strings /system/etc/classpaths/bootclasspath.pb 2>/dev/null || cat /system/etc/classpaths/bootclasspath.pb' 2>&1 | grep -aE 'sem-stub|framework' | head -30
ls -l /var/lib/waydroid/overlay/system/etc/classpaths/bootclasspath.pb 2>&1
strings /var/lib/waydroid/overlay/system/etc/classpaths/bootclasspath.pb 2>/dev/null | grep -E 'sem-stub|framework' | head -30
echo "== init.environ.rc (host overlay) =="
grep -E 'BOOTCLASSPATH|DEX2OATBOOTCLASSPATH' /var/lib/waydroid/overlay/init.environ.rc /var/lib/waydroid/overlay/system/etc/init/hw/init.environ.rc 2>&1
echo "== sem-stub.jar (container + host overlay) =="
waydroid shell -- ls -l /system/framework/sem-stub.jar 2>&1
ls -l /var/lib/waydroid/overlay/system/framework/sem-stub.jar 2>&1
echo "== ART boot image / class-load probes =="
waydroid shell -- getenforce 2>&1
waydroid shell -- sh -c 'ls -Z /system/framework/sem-stub.jar /system/framework/framework.jar 2>&1; ls -l /system/framework/framework.jar; find /system /apex -name boot.art 2>/dev/null | head; ls -la /data/misc/apexdata/com.android.art/dalvik-cache/ /data/misc/apexdata/com.android.art/dalvik-cache/x86_64/ 2>&1 | head -30; cat /data/misc/apexdata/com.android.art/dalvik-cache/cache-info.xml 2>&1 | head -c 2000; echo; iptables -L INPUT -n --line-numbers 2>&1 | head -20; iptables -L fw_INPUT -n --line-numbers 2>&1 | head -20' 2>&1
waydroid shell -- sh -c 'CLASSPATH=/system/framework/sem-stub.jar app_process /system/bin android.os.SemSystemProperties' 2>&1 | head -5
waydroid shell -- sh -c 'app_process /system/bin android.os.SemSystemProperties' 2>&1 | head -5
waydroid shell -- sh -c 'CLASSPATH=/system/framework/sem-stub.jar app_process /system/bin com.samsung.android.feature.SemCscFeature' 2>&1 | head -5
waydroid shell -- sh -c 'CLASSPATH=/system/framework/sem-stub.jar app_process /system/bin com.samsung.android.knox.SemPersonaManager' 2>&1 | head -5
waydroid shell -- sh -c 'strings /system/framework/framework.jar 2>/dev/null | grep -E "SEM_INT|SEM_PLATFORM_INT|SEM_FIRST_SDK_INT" | sort -u' 2>&1 | head -5
waydroid shell -- logcat -b main,system -d 2>&1 | grep -iE 'odrefresh|odsign|boot image|dex2oat|sem-stub|bootclasspath|ClassLinker' | head -60
echo "== adbd probes =="
waydroid shell -- ps -A 2>&1 | grep -E 'adbd' || echo "no adbd in ps"
waydroid shell -- sh -c 'ss -tlnp 2>/dev/null || netstat -tlnp 2>/dev/null || cat /proc/net/tcp' 2>&1 | head -30
waydroid shell -- logcat -b main -d 2>&1 | grep -iE 'adbd' | tail -20
echo "== lxc config + mountinfo =="
cat /var/lib/waydroid/lxc/waydroid/config /var/lib/waydroid/lxc/waydroid/config_nodes /var/lib/waydroid/lxc/waydroid/config_session /var/lib/waydroid/waydroid.cfg 2>&1 | head -120
cipid=$(lxc-info -n waydroid -pH 2>/dev/null); [ -n "$cipid" ] && grep -E ' /data |overlay|waydroid' /proc/$cipid/mountinfo 2>/dev/null | head -20
ls -la /var/lib/waydroid/ 2>&1
echo "== android ps =="; waydroid shell -- ps -A 2>&1 | head -80
echo "== logcat tail =="; timeout 15 waydroid logcat 2>&1 | tail -200
echo "== focus window =="; waydroid shell -- dumpsys window windows 2>/dev/null | grep -iE 'mCurrentFocus|mFocusedApp' | head -5
echo "== HOME role =="; waydroid shell -- cmd role get-role-holders android.app.role.HOME 2>&1
echo "== core services =="; waydroid shell -- sh -c 'service list 2>/dev/null | grep -E "role|package|activity|settings|window|SurfaceFlinger" ; pidof system_server; pidof surfaceflinger' 2>&1
waydroid shell -- pm list packages 2>/dev/null | grep -iE 'sec.android.app.launcher|launcher3'
echo "== launcher state =="
waydroid shell -- pidof com.sec.android.app.launcher 2>&1; echo "launcher pidof rc=$?"
waydroid shell -- cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME com.sec.android.app.launcher 2>&1 | tail -3
waydroid shell -- dumpsys package com.sec.android.app.launcher 2>&1 | grep -E 'enabled|versionName|codePath' | head -10
waydroid shell -- cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME org.lineageos.setupwizard 2>&1 | tail -3
waydroid shell -- settings get global device_provisioned 2>&1
waydroid shell -- settings get secure user_setup_complete 2>&1
echo "== firstboot/provision processes =="
ps aux 2>/dev/null | grep -E 's26-firstboot|s26-provision|s26-session|stage-overlay' | grep -v grep
ls -ld /var/lib/s26 2>&1; ls -l /var/lib/s26/ 2>&1
systemctl show s26-firstboot -p Result,ExecMainStatus,ActiveState,SubState 2>&1 | head -8
journalctl -u s26-firstboot --no-pager -n 30 2>&1 | tail -30
echo "== crash logcat =="; waydroid shell -- logcat -b crash -d 2>&1 | tail -300
echo "== FATAL heads (main) =="; waydroid shell -- logcat -b main,system -d 2>&1 | grep -A3 "FATAL EXCEPTION" | head -120
echo "== adbd state =="
waydroid shell -- getprop service.adb.tcp.port 2>&1
waydroid shell -- getprop init.svc.adbd 2>&1
waydroid shell -- ls -ln /data/misc/adb/ 2>&1; echo "container adb ls rc=$?"
echo "== /data host path discovery =="
ls -ld /var/lib/waydroid/data* 2>&1
grep -nE 'mount|data|overlay' /var/lib/waydroid/lxc/waydroid/config 2>&1 | head -60
ls -l /var/lib/waydroid/lxc/waydroid/ 2>&1
find /var/lib/waydroid -maxdepth 5 -name adb_keys 2>/dev/null
find /var/lib/waydroid -maxdepth 4 -type d -name misc 2>/dev/null
ls -ln /var/lib/waydroid/data/misc/adb/ 2>&1; echo "host adb ls rc=$?"
ls -ln /var/lib/waydroid/data/system 2>&1 | head -3
echo "== provision log =="; ls -l /var/lib/s26/provision.log /var/log/s26-provision.log 2>&1; cat /var/lib/s26/provision.log /var/log/s26-provision.log 2>/dev/null | tail -120
echo "== s26-session log =="; cat /run/user/1000/s26-session.log /tmp/s26-session.log 2>/dev/null | tail -200
echo "== screencap =="
waydroid shell -- screencap -p /data/local/tmp/cb3100-diag.png 2>&1; echo "screencap rc=$?"
dhp=$(awk '$1=="lxc.mount.entry" && $4=="data" {print $3}' /var/lib/waydroid/lxc/waydroid/config 2>/dev/null)
[ -z "$dhp" ] && dhp=/home/s26/.local/share/waydroid/data
echo "data host path: $dhp"
cp "$dhp/local/tmp/cb3100-diag.png" /tmp/cb3100-diag.png 2>&1; ls -l /tmp/cb3100-diag.png 2>&1
echo "diag DONE"; exit 0
GUESTEOF
)
      {
        run_guest_script "cb3100-android-diag.sh" "$diag_script"
        ssh_guest 'sudo cat /tmp/cb3100-diag.png 2>/dev/null' > "$SHOTS/$prof-diag-android.png" 2>/dev/null || true
        [ -s "$SHOTS/$prof-diag-android.png" ] && echo "android screencap saved shots/$prof-diag-android.png" || echo "android screencap FAILED"
        echo "== waydroid log tail =="; ssh_guest 'tail -120 /var/lib/waydroid/waydroid.log 2>&1'
        echo "== session log (head) =="; ssh_sudo "cat /run/user/1000/s26-session.log 2>&1 | grep -v '^STAGE' | head -150"
        echo "== session log (tail) =="; ssh_sudo "cat /run/user/1000/s26-session.log 2>&1 | grep -v '^STAGE' | tail -200"
        echo "== dmesg tail =="; ssh_sudo "dmesg | tail -80"
      } > "$LOGS/android-diag-$prof.txt" 2>&1 || true
    fi
    qemu_screendump "$prof-02-waydroid-failed"; return 1
  fi
  T_ANDROID=$(now_s)
  jsetp "$prof" adb_state "${ADB_STATE_BONUS:-unproven} (bonus; transport=waydroid-shell)"
  jsetp "$prof" adb_shell_id "${ADB_ID_BONUS:-}"
  jsetp "$prof" transport "waydroid-shell"
  jsetp "$prof" home_role "$home"; jsetp "$prof" current_user "$user"
  jsetp "$prof" provision_done_at_home "${prov:-pending}"
  jsetp "$prof" waydroid_ok "1"; jsetp "$prof" live_container_started "1"
  jsetp "$prof" adb_target "$ADB_TARGET"; jsetpn "$prof" boot_to_android_home_s "$(elapsed "$T0")"
  [ -n "$CURRENT_EDITION" ] && jset_timing "$CURRENT_EDITION" "$prof" boot_to_android_home_s "$(elapsed "$T0")"
  {
    for p in ro.build.version.release ro.build.version.sdk ro.build.fingerprint ro.product.model ro.product.cpu.abilist ro.dalvik.vm.native.bridge ro.hardware.egl ro.hardware.gralloc ro.hardware.hwcomposer ro.opengles.version persist.waydroid.width persist.waydroid.height; do
      echo "$p=$(adb_shell getprop $p | tr -d '\r')"
    done
    echo "== SurfaceFlinger GLES =="; adb_shell dumpsys SurfaceFlinger 2>/dev/null | grep -iE "GLES|OpenGL|renderer" | head -5
    echo "== BOOTCLASSPATH (derive_classpath /data/system/environ/classpath) =="; adb_shell cat /data/system/environ/classpath 2>&1
    echo "== BOOTCLASSPATH (zygote environ) =="; adb_shell "for p in \$(pidof zygote64 zygote); do tr '\0' '\n' < /proc/\$p/environ | grep -E 'BOOTCLASSPATH|DEX2OAT'; done" 2>/dev/null
    echo "== sem-stub.jar =="; adb_shell ls -l /system/framework/sem-stub.jar 2>&1
    echo "== vendor hw/egl libs =="; adb_shell ls /vendor/lib64/hw/ 2>&1; adb_shell ls /vendor/lib64/egl/ 2>&1
    echo "== lab render + probe profile =="; ssh_sudo "cat /etc/s26-lab-render 2>/dev/null; echo; cat /run/s26/env 2>/dev/null; grep -E 'render|gralloc|egl|drm_device' /var/lib/waydroid/waydroid.cfg 2>/dev/null; echo --vendor-build.prop--; grep -E 'gralloc|egl|hwcomposer' /var/lib/waydroid/overlay/vendor/build.prop 2>/dev/null; echo --prop.default--; grep -E 'gralloc|egl' /var/lib/waydroid/overlay/system/etc/prop.default 2>/dev/null; echo --system-build.prop--; grep -E 'gralloc|egl' /var/lib/waydroid/overlay/system/build.prop 2>/dev/null; ls -l /usr/share/s26/bundle/apks/ 2>/dev/null | head -5"
    echo "== provision log tail =="; ssh_sudo "tail -60 /var/lib/s26/provision.log 2>/dev/null || tail -60 /var/log/s26-provision.log 2>/dev/null || ls -l /var/lib/s26/ 2>/dev/null"
    echo "== s26-session log tail =="; ssh_sudo "tail -40 /run/user/1000/s26-session.log 2>/dev/null || tail -40 /tmp/s26-session.log 2>/dev/null"
    echo "== pm counts =="; adb_shell "pm list packages | wc -l; pm list packages -a | wc -l" 2>&1
    echo "== crash logcat (adb) =="; adb_logcat -b crash -d | tail -80
  } > "$LOGS/android-$prof.txt" 2>&1 || true
  if adb_shell cat /data/system/environ/classpath 2>/dev/null | grep -q 'BOOTCLASSPATH.*sem-stub'; then
    jsetp "$prof" bootclasspath_semstub "1"
  else
    jsetp "$prof" bootclasspath_semstub "0 (see logs/android-$prof.txt BOOTCLASSPATH section)"
  fi
  jsetp "$prof" native_bridge "$(adb_shell getprop ro.dalvik.vm.native.bridge | tr -d '\r')"
  jsetp "$prof" abilist "$(adb_shell getprop ro.product.cpu.abilist | tr -d '\r')"
  local egl_renderer; egl_renderer=$(adb_shell dumpsys SurfaceFlinger 2>/dev/null | grep -iE "GLES|OpenGL ES" | head -1 | tr -d '\r')
  [ -z "$egl_renderer" ] && egl_renderer="egl=$(adb_shell getprop ro.hardware.egl | tr -d '\r') (SurfaceFlinger GLES line absent)"
  jsetp "$prof" renderer "$egl_renderer"
  jsetp "$prof" android_model "$(adb_shell getprop ro.product.model | tr -d '\r')"
  jsetp "$prof" android_sdk "$(adb_shell getprop ro.build.version.sdk | tr -d '\r')"
  if [ -n "$CURRENT_EDITION" ]; then
    jsete "$CURRENT_EDITION" renderer "$egl_renderer"
    jsete "$CURRENT_EDITION" native_bridge "$(adb_shell getprop ro.dalvik.vm.native.bridge | tr -d '\r')"
    jsete "$CURRENT_EDITION" abilist "$(adb_shell getprop ro.product.cpu.abilist | tr -d '\r')"
    jsete "$CURRENT_EDITION" android_model "$(adb_shell getprop ro.product.model | tr -d '\r')"
    jsete "$CURRENT_EDITION" android_sdk "$(adb_shell getprop ro.build.version.sdk | tr -d '\r')"
  fi
  adb_shell settings put secure user_setup_complete 1 >/dev/null 2>&1 || true
  adb_shell settings put global device_provisioned 1 >/dev/null 2>&1 || true
  adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 5
  adb_screencap "$prof-02-waydroid-home" || true
  qemu_screendump "$prof-02b-kiosk"
  log "[$prof] Android home in $(elapsed "$T0")s"
  return 0
}

# Markers map to the user's Dell persistence test: wallpaper/note/Wi-Fi
# surviving reboot == Linux home file + dummy Wi-Fi connection + Android
# files surviving reboot/profile change.
write_markers() { # $1 profile $2 token $3 offline-probe-token
  local prof="$1" token="$2" probe="${3:-}"
  ssh_guest "echo $token > ~/cb3100-marker.txt" || true
  ssh_sudo "sh -c 'echo $token > /home/s26/cb3100-marker.txt'" >/dev/null 2>&1 || true
  ssh_sudo "sh -c 'mkdir -p /home/tab && echo $token > /home/tab/cb3100-marker.txt'" >/dev/null 2>&1 || true
  [ -n "$probe" ] && ssh_sudo "sh -c 'echo $probe > /home/s26/offline-probe.txt; mkdir -p /home/tab && echo $probe > /home/tab/offline-probe.txt'" >/dev/null 2>&1 || true
  ssh_sudo "sh -c 'printf \"[connection]\\nid=cb3100-dummy\\ntype=wifi\\n\" > /etc/NetworkManager/system-connections/cb3100-dummy.nmconnection && chmod 600 /etc/NetworkManager/system-connections/cb3100-dummy.nmconnection'" >/dev/null 2>&1 || true
  adb_shell "echo $token > /sdcard/cb3100-marker.txt" >/dev/null 2>&1 || true
  adb_shell "echo $token > /data/local/tmp/cb3100-marker.txt" >/dev/null 2>&1 || true
  ensure_shared_mounted
  ssh_sudo "sh -c 'echo $token > /mnt/tab-shared/from-$CURRENT_EDITION.txt'" >/dev/null 2>&1 || ssh_guest "echo $token > /mnt/tab-shared/from-$CURRENT_EDITION.txt" || true
  log "[$prof] markers written (linux home, offline probe, wifi dummy, android /sdcard + /data/local/tmp, exFAT shared from-$CURRENT_EDITION.txt)"
  jsetp "$prof" markers_written "1"
}

ensure_shared_mounted() {
  ssh_guest 'ls /mnt/tab-shared 2>/dev/null' >/dev/null 2>&1 || ssh_sudo "sh -c 'mkdir -p /mnt/tab-shared && (mount -L TABSHARED /mnt/tab-shared || mount -L S26SHARED /mnt/tab-shared)'" >/dev/null 2>&1 || true
}

check_markers() { # $1 profile $2 token $3 expect(present|absent)
  local prof="$1" token="$2" expect="$3"
  local linux_m="" android_m="" wifi_m="" shared_m=""
  linux_m=$(ssh_guest 'cat ~/cb3100-marker.txt 2>/dev/null; cat /home/tab/cb3100-marker.txt 2>/dev/null; cat /home/s26/cb3100-marker.txt 2>/dev/null' | head -1 | tr -d '\r')
  wifi_m=$(ssh_sudo "cat /etc/NetworkManager/system-connections/cb3100-dummy.nmconnection" 2>/dev/null | head -1)
  [ -n "$ADB_TARGET" ] && android_m=$(adb_shell 'cat /sdcard/cb3100-marker.txt 2>/dev/null' | tr -d '\r')
  ensure_shared_mounted
  shared_m=$(ssh_guest "cat /mnt/tab-shared/from-$CURRENT_EDITION.txt 2>/dev/null" | tr -d '\r')
  local present=0
  [ "$linux_m" = "$token" ] && present=$((present+1))
  [ "$android_m" = "$token" ] && present=$((present+1))
  [ -n "$wifi_m" ] && present=$((present+1))
  jsetp "$prof" marker_linux "${linux_m:-absent}"; jsetp "$prof" marker_android "${android_m:-absent}"
  jsetp "$prof" marker_wifi_dummy "$([ -n "$wifi_m" ] && echo present || echo absent)"
  jsetp "$prof" marker_shared "${shared_m:-absent}"
  if [ "$expect" = "present" ]; then
    [ "$present" -ge 2 ] && jsetp "$prof" markers_ok "1" || jsetp "$prof" markers_ok "0"
    [ "$shared_m" = "$token" ] && jsetp "$prof" shared_exchange_ok "1" || jsetp "$prof" shared_exchange_ok "0"
  else
    [ "$present" -eq 0 ] && jsetp "$prof" markers_ok "1-fresh-as-expected" || jsetp "$prof" markers_ok "0-markers-leaked-into-nopersist"
  fi
  log "[$prof] markers expect=$expect present_count=$present shared=${shared_m:-absent}"
}

coexistence_checks() { # $1 profile (run once, Open OA first): NTFS RO + write-blocked + shared + RTC
  local prof="$1"
  jset coexistence edition_used "$CURRENT_EDITION"
  local helper_out="" mount_ok=0
  if ssh_guest 'command -v tab-mount-windows-ro || command -v s26-mount-windows-ro' | grep -q mount-windows; then
    helper_out=$(ssh_sudo "tab-mount-windows-ro 2>/dev/null || s26-mount-windows-ro" 2>&1); jset coexistence ntfs_mount_method "tab-mount-windows-ro helper (s26- fallback)"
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
  local wout; wout=$(ssh_sudo "sh -c 'echo x > /mnt/windows-ro/should-fail.txt'" 2>&1)
  if ssh_guest 'test -f /mnt/windows-ro/should-fail.txt && echo EXISTS' | grep -q EXISTS; then
    jset coexistence ntfs_write_blocked "0-WRITE-SUCCEEDED-BUG"
  else
    jset coexistence ntfs_write_blocked "1"
  fi
  printf '%s' "$wout" >> "$LOGS/ntfs-mount-$prof.txt"
  qemu_screendump "$prof-03-coexistence"
  ensure_shared_mounted
  local shared_ls; shared_ls=$(ssh_guest 'mount | grep -i tab-shared; ls -la /mnt/tab-shared 2>/dev/null | head' | tr -d '\r')
  printf '%s' "$shared_ls" > "$LOGS/shared-$prof.txt"
  printf '%s' "$shared_ls" | grep -qi "tab-shared" && jset coexistence exfat_mounted "1" || jset coexistence exfat_mounted "0 (manual mount attempted)"
  log "[$prof] coexistence: ntfs_ro=$mount_ok write_blocked recorded"
}

# --- per-app verdicts (per edition: A full sweep, B spot-check) -------------
NATIVE_RE='UnsatisfiedLinkError|dlopen failed|not a 64-bit|wrong ELF class|library.*not found|libipmd'
# Service/panel/provider/IME/wallpaper apps have no LAUNCHER activity by
# design; installed+no-fatal = service-present, never no-launcher.
SERVICE_PKGS=" com.samsung.android.providers.contacts com.android.providers.calendar com.samsung.android.vexfwk.service com.samsung.android.smartcallprovider com.samsung.android.hwresourceshare com.samsung.android.dynamiclock com.samsung.android.game.gos com.samsung.android.game.gametools com.samsung.android.app.taskedge com.samsung.android.app.clipboardedge com.samsung.android.wallpaper.live com.samsung.android.app.vex.scanner com.samsung.android.honeyboard com.samsung.android.secsoundpicker com.samsung.android.app.soundpicker com.sec.android.app.magnifier com.samsung.android.privacydashboard com.sec.android.app.soundalive com.sec.hearingadjust com.samsung.android.smartmirroring "
install_app() { # pkg apk -> echoes method
  local pkg="$1" apk="$2"
  if ssh_up; then
    if sshpass -p "$SSH_PASS_USED" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -P "$SSH_PORT" "$apk" "$SSH_USER_USED@127.0.0.1:/tmp/$pkg.apk" >>"$MAIN_LOG" 2>&1; then
      if timeout 180 sshpass -p "$SSH_PASS_USED" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p "$SSH_PORT" "$SSH_USER_USED@127.0.0.1" "sudo -n -u s26 waydroid app install /tmp/$pkg.apk" >>"$MAIN_LOG" 2>&1; then
        adb_shell pm path "$pkg" | grep -q package: && { echo "waydroid-app-install"; return 0; }
      fi
      log "  waydroid app install did not land $pkg; adb fallback"
    fi
  fi
  adb_install "$apk" >>"$MAIN_LOG" 2>&1 && { echo "adb-install"; return 0; }
  return 1
}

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
    for cand in (os.path.join(base, f), os.path.join(base, 'apks', f), os.path.join(apkdir, f), os.path.join(apkdir, 'apks', f), f):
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

# Tab report ordering: tablet One UI Home, Samsung Notes, DeX components
# first (when present in the placement list), then the rest in list order.
TAB_APP_PRIORITY="com.sec.android.app.launcher com.samsung.android.app.notes com.sec.android.desktopmode.uiservice com.samsung.android.desktopmode com.sec.android.gallery3d com.sec.android.app.myfiles com.sec.android.daemonapp com.samsung.android.calendar com.sec.android.app.clockpackage com.sec.android.app.popupcalculator com.samsung.android.honeyboard"
reorder_tab_apps() { # $1 comma list -> prioritised comma list on stdout
  python3 - "$1" "$TAB_APP_PRIORITY" <<'PYEOF'
import sys
lst = [p.strip() for p in sys.argv[1].split(",") if p.strip()]
prio = sys.argv[2].split()
ordered = [p for p in prio if p in lst] + [p for p in lst if p not in prio]
print(",".join(ordered))
PYEOF
}

run_apps() { # $1 profile $2 mode(full|spot) — verdict taxonomy unchanged from v2
  local prof="$1" amode="$2" list="$APP_LIST"
  list=$(reorder_tab_apps "$list")
  [ "$amode" = "spot" ] && list="com.sec.android.app.launcher,com.samsung.android.app.notes,com.sec.android.gallery3d,com.sec.android.app.myfiles"
  local idx=10
  IFS=',' read -ra PKGS <<< "$list"
  for pkg in "${PKGS[@]}"; do
    pkg=$(printf '%s' "$pkg" | tr -d ' \r'); [ -z "$pkg" ] && continue
    local num; num=$(printf %02d "$idx"); idx=$((idx+1))
    log "[$prof/$CURRENT_EDITION] APP $pkg"
    local verdict="" method="none" detail="" launch_s=""
    local pre=0 try
    # pm path can time out under a slow matrix (run 51259219576:
    # 18 install-fail for installed P/S apps). Retry before judging.
    for try in 1 2 3; do
      adb_shell pm path "$pkg" | grep -q package: && { pre=1; break; }
      adb_shell pm list packages -a | tr -d '\r' | grep -qx "package:$pkg" && { pre=1; break; }
      sleep 5
    done
    local apk=""; apk=$(apk_for_pkg "$pkg")
    if [ "$pre" = "1" ]; then method="preinstalled-or-persisted"
    elif [ -n "$apk" ]; then
      if M=$(install_app "$pkg" "$apk"); then method="$M"; else verdict="install-fail"; detail=$(grep -iE "Failure|INSTALL_FAILED" "$MAIN_LOG" | tail -2 | tr '\n' ' '); fi
    else verdict="apk-missing"; fi
    if [ -z "$verdict" ]; then
      local launch; launch=$(adb_shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$pkg" | tail -1 | tr -d '\r')
      # Launcher resolves under HOME, not LAUNCHER.
      if ! printf '%s' "$launch" | grep -q '/'; then
        launch=$(adb_shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME "$pkg" | tail -1 | tr -d '\r')
      fi
      adb_shell am force-stop "$pkg" >/dev/null 2>&1 || true
      adb_logcat -c >/dev/null 2>&1 || true
      local lt0; lt0=$(now_s)
      if printf '%s' "$launch" | grep -q '/'; then adb_shell am start -n "$launch" >>"$MAIN_LOG" 2>&1 || true
      else adb_shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >>"$MAIN_LOG" 2>&1 || true; fi
      local pid=""
      for w in $(seq 1 30); do
        pid=$(adb_shell pidof "$pkg" | tr -d '\r')
        [ -n "$pid" ] && break; sleep 1
      done
      for w in $(seq 1 15); do
        adb_shell dumpsys activity top 2>/dev/null | grep -m1 ACTIVITY | grep -q "$pkg" && break; sleep 1
      done
      adb_screencap "$prof-$num-$pkg" || true
      launch_s=$(( $(now_s) - lt0 ))
      pid=$(adb_shell pidof "$pkg" | tr -d '\r')
      adb_logcat -d > "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null || true
      local fatal native crashbuf topact
      # Process-matched FATAL only: HoneyBoard (IME) crashed in
      # every app window in run 50954093477 and polluted verdicts.
      fatal=$(grep -A1 "FATAL EXCEPTION" "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null | grep -c "Process: $pkg," || true)
      native=$(grep -ciE "$NATIVE_RE" "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null || true)
      crashbuf=$(adb_logcat -b crash -d 2>/dev/null | grep -c "FATAL EXCEPTION" || true)
      topact=$(adb_shell dumpsys activity top 2>/dev/null | grep -m1 ACTIVITY | tr -d '\r')
      if [ -n "${pid:-}" ] && [ "${fatal:-0}" = "0" ]; then
        if printf '%s' "$topact" | grep -q "$pkg"; then verdict="runs"; detail="pid=$pid top=$topact"
        elif printf '%s' "$launch" | grep -q '/'; then verdict="runs"; detail="pid=$pid launch=$launch top-lag=${topact:-none} crashbuf=$crashbuf"
        else verdict="service-present"; detail="pid=$pid top=${topact:-none}"; fi
      elif [ -n "${pid:-}" ]; then verdict="crash-other"; detail="pid=$pid fatal=$fatal crashbuf=$crashbuf"
      elif grep -qi "libipmd" "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null; then verdict="unavailable-native-lib"; detail="libipmd.so absent in vendor (GOS/DynamicLock dependency); not faked"
      elif [ "${native:-0}" != "0" ] && grep -iE "$NATIVE_RE" "$LOGS/$prof-$num-$pkg.logcat.txt" 2>/dev/null | grep -qi "$pkg\|dlopen failed\|UnsatisfiedLink"; then verdict="crash-native"; detail=$(grep -iE "$NATIVE_RE" "$LOGS/$prof-$num-$pkg.logcat.txt" | head -2 | tr '\n' ' ' | cut -c1-300)
      elif [ "${fatal:-0}" != "0" ]; then verdict="crash-other"; detail=$(grep -A2 "Process: $pkg," "$LOGS/$prof-$num-$pkg.logcat.txt" | head -3 | tr '\n' ' ' | cut -c1-300)
      elif ! printf '%s' "$launch" | grep -q '/'; then
        case "$SERVICE_PKGS" in *" $pkg "*) verdict="service-present"; detail="installed, no launcher by design, pid=none (not started)";; *) verdict="no-launcher"; detail="pid=none";; esac
      else verdict="launch-timeout"; detail="pid=none fatal=0 native=0"; fi
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 2
    fi
    log "[$prof/$CURRENT_EDITION]   $pkg verdict=$verdict method=$method launch_s=${launch_s:-na} $detail"
    python3 - "$VERDICTS" "$CURRENT_EDITION" "$prof" "$pkg" "$verdict" "$method" "${launch_s:-}" "$prof-$num-$pkg.png" "$detail" <<'PYEOF'
import json, sys
p, ed, prof, pkg, verdict, method, launch_s, shot, detail = sys.argv[1:10]
d = json.load(open(p))
d["apps"].append({"edition": ed, "profile": prof, "package": pkg, "verdict": verdict,
                  "install_method": method,
                  "launch_to_first_frame_s": int(launch_s) if launch_s.isdigit() else None,
                  "screenshot": shot, "detail": detail})
json.dump(d, open(p, "w"), indent=2)
PYEOF
  done
}


# --- DeX / window behaviour at 1366x768 (profile A boots OA + PA) ----------
# Launch two Tab apps, attempt freeform/multi-window, screenshot each state.
# Verdict from dumpsys window/activity evidence only: works = both tasks in
# freeform windowing mode (or non-fullscreen bounds side by side);
# partial = one freeform task or split/multi-window only;
# unavailable = everything stayed fullscreen. DeX is never faked.
dex_launch_freeform() { # $1 pkg $2 shot-name -> echoes component or empty
  local pkg="$1" shot="$2" comp=""
  comp=$(adb_shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$pkg" | tail -1 | tr -d '\r')
  if printf '%s' "$comp" | grep -q '/'; then
    adb_shell am start --windowingMode freeform -n "$comp" >>"$MAIN_LOG" 2>&1 || adb_shell am start --windowingMode 5 -n "$comp" >>"$MAIN_LOG" 2>&1 || true
  else
    adb_shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >>"$MAIN_LOG" 2>&1 || true
  fi
  sleep 6
  adb_screencap "$shot" || true
  echo "$comp"
}
dex_window_test() { # $1 profile (A only: 1366x768)
  local prof="$1"
  log "[$prof/$CURRENT_EDITION] DEX window test at 1366x768"
  {
    echo "== wm size/density =="; adb_shell wm size; adb_shell wm density
    echo "== freeform settings before =="
    adb_shell settings get global enable_freeform_support
    adb_shell settings get global enable_non_resizable_multi_window
    adb_shell settings get global force_desktop_mode_on_external_displays
    echo "== desktop/dex packages =="
    adb_shell 'pm list packages | grep -iE "desktop|dex|launcher"'
  } > "$LOGS/dex-$prof-before.txt" 2>&1 || true
  adb_shell settings put global enable_freeform_support 1 >/dev/null 2>&1 || true
  adb_shell settings put global enable_non_resizable_multi_window 1 >/dev/null 2>&1 || true
  adb_shell settings put global force_desktop_mode_on_external_displays 1 >/dev/null 2>&1 || true
  adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 3
  adb_screencap "$prof-dex-00-home" || true
  # Pick two installed Tab apps (Notes + Gallery preferred, fallbacks next)
  local app1="" app2="" cand
  for cand in com.samsung.android.app.notes com.sec.android.gallery3d com.sec.android.app.myfiles com.sec.android.app.clockpackage com.samsung.android.calendar com.android.settings; do
    if adb_shell pm path "$cand" | grep -q package:; then
      [ -z "$app1" ] && { app1="$cand"; continue; }
      [ -z "$app2" ] && [ "$cand" != "$app1" ] && { app2="$cand"; break; }
    fi
  done
  jsetp "$prof" dex_app1 "${app1:-none-installed}"; jsetp "$prof" dex_app2 "${app2:-none-installed}"
  if [ -z "$app1" ] || [ -z "$app2" ]; then
    jsetp "$prof" dex_windows "unavailable"
    jsetp "$prof" dex_evidence "fewer than two candidate Tab apps installed (app1=${app1:-none} app2=${app2:-none}); logs/dex-$prof-before.txt; shots/$prof-dex-00-home.png"
    log "[$prof] DEX unavailable: candidate apps missing"
    return 0
  fi
  dex_launch_freeform "$app1" "$prof-dex-01-app1-freeform" >/dev/null
  dex_launch_freeform "$app2" "$prof-dex-02-app2-freeform" >/dev/null
  {
    echo "== dumpsys activity tasks (windowing) =="
    adb_shell dumpsys activity activities 2>/dev/null | grep -iE "Task|windowingMode|mWindowingMode|bounds|freeform" | head -80
    echo "== dumpsys window windows (frames) =="
    adb_shell dumpsys window windows 2>/dev/null | grep -iE "Window #|mFrame|freeform|windowing" | head -80
  } > "$LOGS/dex-$prof-after.txt" 2>&1 || true
  # Title-bar drag attempt on the front window (top area swipe), then re-shot
  adb_shell input swipe 680 120 300 300 400 >/dev/null 2>&1 || true; sleep 3
  adb_screencap "$prof-dex-03-after-drag" || true
  adb_shell dumpsys activity activities 2>/dev/null | grep -iE "Task|windowingMode|mWindowingMode|bounds|freeform" | head -40 >> "$LOGS/dex-$prof-after.txt" 2>&1 || true
  local ff_tasks split_evidence
  ff_tasks=$(grep -ciE "windowingMode=5|mWindowingMode=5|windowingMode=FREEFORM|FREEFORM" "$LOGS/dex-$prof-after.txt" 2>/dev/null || true)
  split_evidence=$(grep -ciE "split|multi.window|windowingMode=3|windowingMode=4" "$LOGS/dex-$prof-after.txt" 2>/dev/null || true)
  local pid1 pid2
  pid1=$(adb_shell pidof "$app1" | tr -d '\r'); pid2=$(adb_shell pidof "$app2" | tr -d '\r')
  jsetp "$prof" dex_freeform_task_hits "${ff_tasks:-0}"; jsetp "$prof" dex_split_hits "${split_evidence:-0}"
  jsetp "$prof" dex_app1_pid "${pid1:-none}"; jsetp "$prof" dex_app2_pid "${pid2:-none}"
  local verdict="unavailable"
  if [ "${ff_tasks:-0}" -ge 2 ] && [ -n "$pid1" ] && [ -n "$pid2" ]; then verdict="works"
  elif [ "${ff_tasks:-0}" -ge 1 ] || [ "${split_evidence:-0}" -ge 1 ]; then verdict="partial"; fi
  jsetp "$prof" dex_windows "$verdict"
  jsetp "$prof" dex_evidence "shots/$prof-dex-00-home.png, $prof-dex-01-app1-freeform.png, $prof-dex-02-app2-freeform.png, $prof-dex-03-after-drag.png; logs/dex-$prof-before.txt + dex-$prof-after.txt (freeform hits=${ff_tasks:-0}, split hits=${split_evidence:-0}, apps $app1/$app2)"
  log "[$prof] DEX verdict=$verdict (freeform_hits=${ff_tasks:-0} split_hits=${split_evidence:-0} pids=$pid1/$pid2)"
  adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 2
}

# Checklist AOSP apps (user checklist: Clock/Calendar/Calculator/Reminder/
# Voice Recorder/Weather/browser) — presence probe only; Samsung matrix
# above carries the verdicts.
checklist_aosp_probe() { # $1 profile
  local prof="$1" out=""
  for pkg in com.android.deskclock com.android.calendar com.android.calculator2 org.lineageos.etar com.android.soundrecorder com.android.chrome org.mozilla.firefox; do
    if adb_shell pm path "$pkg" | grep -q package:; then out="$out $pkg=present"; else out="$out $pkg=absent"; fi
  done
  jsetp "$prof" checklist_aosp_apps "$out"
  log "[$prof] checklist AOSP probe:$out"
}

# --- offline examination (host-side, guest shut down) -----------------------
offline_private_checks() {
  log "OFFLINE tab-private: examining $PERSIST_PRIVATE without passphrase"
  {
    echo "== cryptsetup isLuks =="; cryptsetup isLuks "$PERSIST_PRIVATE"; echo "rc=$?"
    echo "== luksDump (header only) =="; cryptsetup luksDump "$PERSIST_PRIVATE" 2>&1 | head -40
    echo "== raw grep marker tokens (must be 0) =="
    grep -a -c "$PRIV_TOKEN" "$PERSIST_PRIVATE" || echo "grep PRIV_TOKEN rc=$? (1 = absent, expected)"
    grep -a -c "$OFFLINE_PRIV_TOKEN" "$PERSIST_PRIVATE" || echo "grep OFFLINE_PRIV_TOKEN rc=$? (1 = absent, expected)"
    echo "== mount without passphrase (must fail) =="
    sudo mkdir -p /mnt/cb3100-offline
    sudo mount -o loop,ro "$PERSIST_PRIVATE" /mnt/cb3100-offline 2>&1; echo "mount rc=$?"
    sudo umount /mnt/cb3100-offline 2>/dev/null || true
    echo "== cryptsetup open with wrong passphrase (must fail) =="
    printf '%s' "$WRONG_PASS" | sudo cryptsetup open --key-file - "$PERSIST_PRIVATE" cb3100offline 2>&1; echo "open rc=$?"
    sudo cryptsetup close cb3100offline 2>/dev/null || true
  } > "$LOGS/offline-tab-private.txt" 2>&1
  local isluks=0 marker_absent=0 mount_fails=0
  cryptsetup isLuks "$PERSIST_PRIVATE" 2>/dev/null && isluks=1
  if ! grep -a -q "$PRIV_TOKEN" "$PERSIST_PRIVATE" && ! grep -a -q "$OFFLINE_PRIV_TOKEN" "$PERSIST_PRIVATE"; then marker_absent=1; fi
  grep -q "mount rc=0" "$LOGS/offline-tab-private.txt" || mount_fails=1
  jsete tab_private offline_is_luks "$isluks"
  jsete tab_private offline_marker_absent_raw "$marker_absent"
  jsete tab_private offline_mount_without_pass_fails "$mount_fails"
  jsete tab_private offline_unreadable "$([ "$isluks" = "1" ] && [ "$marker_absent" = "1" ] && [ "$mount_fails" = "1" ] && echo 1 || echo 0)"
  jsete tab_private offline_evidence "logs/offline-tab-private.txt (isLuks + raw grep counts + mount/open failure rc)"
  log "OFFLINE tab-private: isLuks=$isluks marker_absent=$marker_absent mount_fails=$mount_fails"
  # Recovery slot: add lab recovery keyslot, prove it unlocks (host-side).
  # Mirrors real Private setup: recovery passphrase shown once, both verified.
  local rec_pass="lab-recovery-only"
  # Temp key files: process substitution fds are closed by sudo ("Failed
  # to open key file" in run 50593458775).
  local kdir; kdir=$(mktemp -d); chmod 700 "$kdir"
  printf '%s' "$LUKS_PASS" > "$kdir/pass.key"; printf '%s' "$rec_pass" > "$kdir/rec.key"; chmod 600 "$kdir"/*.key
  if sudo cryptsetup luksAddKey --key-file "$kdir/pass.key" "$PERSIST_PRIVATE" "$kdir/rec.key" >>"$MAIN_LOG" 2>&1; then
    if printf '%s' "$rec_pass" | sudo cryptsetup open --key-file - "$PERSIST_PRIVATE" cb3100rec >>"$MAIN_LOG" 2>&1; then
      sudo cryptsetup close cb3100rec >>"$MAIN_LOG" 2>&1 || true
      jsete tab_private recovery_slot_unlock "1 (second keyslot added + unlock verified host-side; real setup shows recovery passphrase once for offline storage)"
    else
      jsete tab_private recovery_slot_unlock "0-recovery-open-failed"
    fi
  else
    jsete tab_private recovery_slot_unlock "0-luksAddKey-failed (see log)"
  fi
  shred -u "$kdir"/*.key 2>/dev/null; rmdir "$kdir" 2>/dev/null || true
}

offline_open_checks() {
  log "OFFLINE tab-open: examining $PERSIST_OPEN (contrast: Open IS readable)"
  {
    echo "== cryptsetup isLuks (must fail) =="; cryptsetup isLuks "$PERSIST_OPEN"; echo "rc=$?"
    echo "== blkid =="; blkid "$PERSIST_OPEN" 2>&1
    echo "== raw grep marker tokens (must be found) =="
    grep -a -c "$OPEN_TOKEN" "$PERSIST_OPEN" || echo "grep OPEN_TOKEN rc=$?"
    grep -a -c "$OFFLINE_OPEN_TOKEN" "$PERSIST_OPEN" || echo "grep OFFLINE_OPEN_TOKEN rc=$?"
    echo "== debugfs read offline-probe =="
    debugfs -R "cat home/tab/offline-probe.txt" "$PERSIST_OPEN" 2>&1; debugfs -R "cat home/s26/offline-probe.txt" "$PERSIST_OPEN" 2>&1
    debugfs -R "cat home/tab/cb3100-marker.txt" "$PERSIST_OPEN" 2>&1; debugfs -R "cat home/s26/cb3100-marker.txt" "$PERSIST_OPEN" 2>&1
    echo "== debugfs persistence.conf =="
    debugfs -R "cat persistence.conf" "$PERSIST_OPEN" 2>&1
  } > "$LOGS/offline-tab-open.txt" 2>&1
  local found=0 readable=0
  grep -a -q "$OPEN_TOKEN" "$PERSIST_OPEN" && grep -a -q "$OFFLINE_OPEN_TOKEN" "$PERSIST_OPEN" && found=1
  grep -q "$OFFLINE_OPEN_TOKEN" "$LOGS/offline-tab-open.txt" && readable=1
  jsete tab_open offline_marker_found_raw "$found"
  jsete tab_open offline_readable "$readable"
  jsete tab_open offline_evidence "logs/offline-tab-open.txt (raw grep counts + debugfs reads; contrast evidence that Open is open — anyone with the stick can read it)"
  log "OFFLINE tab-open: marker_found=$found readable=$readable"
}

shared_uuid() { blkid -s UUID -o value "$SHARED_IMG" 2>/dev/null | tr -d '\r'; }
shared_file_hash() { # $1 filename on shared (host-side via loop mount ro)
  local f="$1" h=""
  sudo mkdir -p /mnt/cb3100-shared
  if sudo mount -o loop,ro "$SHARED_IMG" /mnt/cb3100-shared 2>>"$MAIN_LOG"; then
    [ -f "/mnt/cb3100-shared/$f" ] && h=$(sha256sum "/mnt/cb3100-shared/$f" | awk '{print $1}')
    sudo umount /mnt/cb3100-shared
  fi
  echo "$h"
}

# ===========================================================================
# Edition boot helpers + suites. Run order (user decision 19 Dec 08:29 WAT):
# OPEN first (his Dell test order), then PRIVATE, then MIGRATION.
# ===========================================================================
# boot_edition EDITION PROF HW(A|B) ENTRY PERSIST_IMG UNLOCK(none|correct|wrong2) [PASS]
boot_edition() {
  local ed="$1" prof="$2" hw="$3" entry="$4" persist_img="$5" unlock="$6" pass="${7:-$LUKS_PASS}"
  CURRENT_EDITION="$ed"
  case "$ed" in
    tab_private) CURRENT_IMAGE="$IMAGE_PRIVATE"; EXPECTED_LABEL="tabpriv" ;;
    tab_open) CURRENT_IMAGE="$IMAGE_OPEN"; EXPECTED_LABEL="tabopen" ;;
  esac
  [ "$entry" = "$ENTRY_NOPERSIST" ] && EXPECTED_LABEL="none"
  T_READY=0; T_ANDROID=0
  local ram smp cpu gpu xres yres mac mfr prod
  if [ "$hw" = "A" ]; then ram=4096; smp=2; cpu=host; gpu=virtio-gpu-pci; xres=1366; yres=768; mac=52:54:00:cb:31:0a; mfr="Dell Inc."; prod="Chromebook 3100"
  else ram=8192; smp=4; cpu=qemu64; gpu=std; xres=1920; yres=1080; mac=52:54:00:cb:31:0b; mfr="HP"; prod="HP ProBook 450 G8"; fi
  start_qemu "$prof" "$ram" "$smp" "$cpu" "$gpu" "$xres" "$yres" "$mac" "$mfr" "$prod" "$CURRENT_IMAGE" "$persist_img" 1 1 || { jsetp "$prof" harness "qemu-start-failed"; return 1; }
  grub_select "$prof" "$entry"
  case "$unlock" in
    correct) luks_unlock "$prof" 0 "$pass" || true ;;
    wrong2) luks_unlock "$prof" 2 "$pass" || true ;;
    none)
      if watch_no_prompt "$prof" 60; then jsetp "$prof" no_prompt_ok "1"; else jsetp "$prof" no_prompt_ok "0-PROMPT-SEEN"; fi
      ;;
  esac
  wait_linux "$prof" || { log "[$prof] Linux boot unproven"; return 1; }
  collect_linux "$prof" || true
  return 0
}

pc_profile_distinct() { # $1 profB $2 profA
  if [ -f "$LOGS/pc-profile-$2.json" ] && [ -f "$LOGS/pc-profile-$1.json" ]; then
    if cmp -s "$LOGS/pc-profile-$2.json" "$LOGS/pc-profile-$1.json"; then jsetp "$1" pc_profile_distinct "0-identical-to-$2"
    else jsetp "$1" pc_profile_distinct "1"; fi
  else jsetp "$1" pc_profile_distinct "unproven-pc-profile-absent"; fi
  jsetp "$1" simulation_note "Lab simulation only (QEMU DMI/hardware change). Real second-PC test = user ProBook."
}

# Release the held show-full-ui client (lab gate in s26-session) and
# record whether core services survive the UI connect. Separate
# evidence only: the software-render hwcomposer crash loop must not
# gate waydroid_ok/app verdicts proven headless.
ui_connect_test() { # $1 profile
  local prof="$1"
  ssh_sudo "sh -c 'mkdir -p /run/s26 && touch /run/s26/lab-ui-go'" >/dev/null 2>&1 || true
  log "[$prof] lab-ui-go touched; waiting 60s for show-full-ui connect"
  sleep 60
  local holders; holders=$(wshell cmd role get-role-holders android.app.role.HOME 2>&1 | head -1 | tr -d '\r')
  log "[$prof] ui_connect HOME holders after UI connect: [$holders]"
  if [ "$holders" = "com.sec.android.app.launcher" ]; then
    jsetp "$prof" ui_connect "1"
  else
    jsetp "$prof" ui_connect "0 holders=[$holders] (hwcomposer presentDisplay crash loop suspected; see diag)"
  fi
  adb_screencap "$prof-91-ui-connect" || true
  qemu_screendump "$prof-91b-kiosk-ui"
}

run_open_suite() {
  log "=== TAB-OPEN EDITION SUITE (priority 1: his Dell test order) ==="
  make_open_persistence "$PERSIST_OPEN" 6G tabopen || log "WARN open persistence creation failed"
  # OA: Fleex A, kiosk entry, NO prompt, markers, apps full, coexistence
  if boot_edition tab_open OA A "$ENTRY_KIOSK" "$PERSIST_OPEN" none; then
    if wait_android OA; then
      write_markers OA "$OPEN_TOKEN" "$OFFLINE_OPEN_TOKEN"
      coexistence_checks OA
      run_apps OA full
      dex_window_test OA
      checklist_aosp_probe OA
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 3; adb_screencap OA-90-final-home || true
      ui_connect_test OA
      adb_logcat -d -b main,system,crash -v threadtime > "$LOGS/logcat-OA-full.txt" 2>/dev/null || true
    else
      write_markers OA "$OPEN_TOKEN" "$OFFLINE_OPEN_TOKEN"; coexistence_checks OA
      jsetp OA apps "skipped-waydroid-down"
    fi
  fi
  stop_qemu OA
  offline_open_checks
  [ "$PROFILE_MATRIX" = "a-only" ] && return 0
  # OA2: reboot survival (user persistence test: wallpaper/note/Wi-Fi still there)
  if boot_edition tab_open OA2 A "$ENTRY_KIOSK" "$PERSIST_OPEN" none; then
    wait_android OA2 || true
    check_markers OA2 "$OPEN_TOKEN" present
  fi
  stop_qemu OA2
  # OB: second-PC sim
  if boot_edition tab_open OB B "$ENTRY_KIOSK" "$PERSIST_OPEN" none; then
    if wait_android OB; then check_markers OB "$OPEN_TOKEN" present; run_apps OB spot
    else check_markers OB "$OPEN_TOKEN" present; fi
    pc_profile_distinct OB OA
  fi
  stop_qemu OB
  [ "$PROFILE_MATRIX" = "a-b" ] && return 0
  # OD: fallback desktop entry (Linux ready + desktop cmdline; Android not required)
  if boot_edition tab_open OD A "$ENTRY_DESKTOP" "$PERSIST_OPEN" none; then
    jsetp OD desktop_note "GRUB entry 2 fallback desktop; cmdline tab.session=desktop expected (see grub_entry_verified)"
    qemu_screendump OD-04-desktop
  fi
  stop_qemu OD
}

run_private_suite() {
  log "=== TAB-PRIVATE EDITION SUITE (priority 2) ==="
  make_private_persistence "$PERSIST_PRIVATE" 6G cb3100persist || log "WARN private persistence creation failed"
  # PA: Fleex A, unlock correct, markers, apps full
  if boot_edition tab_private PA A "$ENTRY_KIOSK" "$PERSIST_PRIVATE" correct; then
    if wait_android PA; then
      write_markers PA "$PRIV_TOKEN" "$OFFLINE_PRIV_TOKEN"
      run_apps PA full
      dex_window_test PA
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 3; adb_screencap PA-90-final-home || true
      ui_connect_test PA
      adb_logcat -d -b main,system,crash -v threadtime > "$LOGS/logcat-PA-full.txt" 2>/dev/null || true
    else
      write_markers PA "$PRIV_TOKEN" "$OFFLINE_PRIV_TOKEN"
      jsetp PA apps "skipped-waydroid-down"
    fi
  fi
  stop_qemu PA
  [ "$PROFILE_MATRIX" = "a-only" ] && { offline_private_checks; return 0; }
  # PWRONG: wrong passphrase x2 -> never unlocks; then correct -> PA markers
  # present (this boot doubles as reboot-survival proof)
  if boot_edition tab_private PWRONG A "$ENTRY_KIOSK" "$PERSIST_PRIVATE" wrong2; then
    wait_android PWRONG || true
    check_markers PWRONG "$PRIV_TOKEN" present
  fi
  stop_qemu PWRONG
  # PB: second-PC sim
  if boot_edition tab_private PB B "$ENTRY_KIOSK" "$PERSIST_PRIVATE" correct; then
    if wait_android PB; then check_markers PB "$PRIV_TOKEN" present; run_apps PB spot
    else check_markers PB "$PRIV_TOKEN" present; fi
    pc_profile_distinct PB PA
  fi
  stop_qemu PB
  [ "$PROFILE_MATRIX" = "a-b" ] && { offline_private_checks; return 0; }
  # PS: safe-graphics entry on B hardware reaches Android home
  if boot_edition tab_private PS B "$ENTRY_SAFE" "$PERSIST_PRIVATE" correct; then
    wait_android PS || true
    jsetp PS safe_graphics_note "GRUB entry 1 (nomodeset + SwiftShader path); renderer in logs/android-PS.txt"
  fi
  stop_qemu PS
  # PNP: no-persistence entry boots WITHOUT unlock prompt; volume stays locked
  if boot_edition tab_private PNP A "$ENTRY_NOPERSIST" "$PERSIST_PRIVATE" none; then
    wait_android PNP || true
    check_markers PNP "$PRIV_TOKEN" absent
    local pm; pm=$(vget "d['profiles'].get('PNP',{}).get('persistence_mounted','?')")
    local np_prompt; np_prompt=$(vget "d['profiles'].get('PNP',{}).get('luks_prompt_seen','?')")
    if [ "$np_prompt" = "0" ] && [ "$pm" = "0" ]; then jsete tab_private nopersist_no_unlock "1"; else jsete tab_private nopersist_no_unlock "0 prompted=$np_prompt persistence_mounted=$pm"; fi
  fi
  stop_qemu PNP
  offline_private_checks
}

# --- Migration: Open -> Private (his exact path, REQUIRED proof) ------------
run_migration() {
  log "=== MIGRATION Tab-Open -> Tab-Private (priority 3, required proof) ==="
  rm -f "$PERSIST_MIG"
  make_open_persistence "$PERSIST_MIG" 4G tabopen || { jset migration harness "mig-open-create-failed"; return 1; }
  # MO: boot Open on migration stick, markers + shared keep-file, backup
  if ! boot_edition tab_open MO A "$ENTRY_KIOSK" "$PERSIST_MIG" none; then
    jset migration mo_boot "0"; stop_qemu MO; return 1
  fi
  wait_android MO 1500 || true
  write_markers MO "$MIG_TOKEN" ""
  ensure_shared_mounted
  ssh_sudo "sh -c 'echo $MIG_TOKEN > /mnt/tab-shared/shared-keep.txt'" >/dev/null 2>&1 || ssh_guest "echo $MIG_TOKEN > /mnt/tab-shared/shared-keep.txt" || true
  # Backup helper in-guest -> shared/mig-backup (real helper preferred)
  local helper=""
  helper=$(ssh_guest 'command -v tab-persistence-backup || command -v s26-persistence-backup || command -v tab-persistence-backup.sh || command -v s26-persistence-backup.sh || ls /usr/local/bin/tab-persistence-backup* /usr/local/bin/s26-persistence-backup* /usr/share/tab/tab-persistence-backup* /usr/share/s26/s26-persistence-backup* 2>/dev/null | head -1' | tr -d '\r' | head -1)
  if [ -n "$helper" ]; then
    jset migration backup_helper_present "1 ($helper)"
    local bout; bout=$(ssh_sudo "$helper backup /mnt/tab-shared/mig-backup" 2>&1)
    printf '%s' "$bout" > "$LOGS/migration-backup.txt"
    if ssh_guest 'ls /mnt/tab-shared/mig-backup/*persistence-*.tar 2>/dev/null' | grep -q tar; then
      jset migration backup_method "tab-persistence-backup helper (in-guest; s26- name fallback)"
    else
      jset migration backup_method "helper present but produced no tar; lab tar fallback"
    fi
  else
    jset migration backup_helper_present "0 (helper not in guest image — base gap; lab tar used)"
    jset migration backup_method "ssh lab tar of /live/persistence (helper absent)"
  fi
  if ! ssh_guest 'ls /mnt/tab-shared/mig-backup/*.tar 2>/dev/null' | grep -q tar; then
    # Correct source is the live persistence mount; exclude bulky
    # waydroid images so tar fits shared exFAT (run 51272289469
    # truncated -> restore "not a tar", migration_ok=0).
    ssh_sudo "sh -c 'mkdir -p /mnt/tab-shared/mig-backup; SRC=\$(ls -d /run/live/persistence/* 2>/dev/null | head -1); [ -n \"\$SRC\" ] || SRC=/live/persistence; tar -C \"\$SRC\" --exclude=./var/lib/waydroid/images --exclude=./var/cache -cf /mnt/tab-shared/mig-backup/lab-mig-backup.tar .'" >>"$MAIN_LOG" 2>&1 || true
    ssh_guest 'ls -lh /mnt/tab-shared/mig-backup/ 2>/dev/null' | tee -a "$MAIN_LOG"
  fi
  ssh_guest 'ls /mnt/tab-shared/mig-backup/*.tar 2>/dev/null' | grep -q tar && jset migration backup_ok "1" || jset migration backup_ok "0"
  stop_qemu MO
  local uuid_before keep_hash_before
  uuid_before=$(shared_uuid); keep_hash_before=$(shared_file_hash shared-keep.txt)
  jset migration shared_uuid_before "$uuid_before"
  jset migration shared_keep_hash_before "$keep_hash_before"
  # MP0: stick REWRITTEN with the Tab-Private ISO (MP0 boots IMAGE_TAB_PRIVATE);
  # Private no-persistence boot; recreate mig volume as Private + restore.
  # keep-shared=yes simulated: shared disk untouched across the rewrite.
  jset migration stick_rewritten_with "Tab-Private-lab.iso (MP0/MP/MP2 boot the Tab-Private image; MO booted Tab-Open)"
  local mig_pass="$LUKS_PASS" recreate_method="host-side"
  if boot_edition tab_private MP0 A "$ENTRY_NOPERSIST" "$PERSIST_MIG" none; then
    local migdev; migdev=$(ssh_sudo "blkid -t LABEL=tabopen -o device || blkid -t LABEL=s26open -o device" 2>/dev/null | tr -d '\r' | head -1)
    jset migration mig_device_in_guest "${migdev:-not-found}"
    if [ -n "$migdev" ] && ssh_guest 'command -v tab-lab-luks-setup || command -v s26-lab-luks-setup' | grep -q lab-luks; then
      local sout; sout=$(ssh_sudo "tab-lab-luks-setup private $migdev 2>/dev/null || s26-lab-luks-setup private $migdev" 2>&1)
      printf '%s' "$sout" > "$LOGS/migration-luks-setup.txt"
      if printf '%s' "$sout" | grep -qi "ready"; then
        recreate_method="tab-lab-luks-setup private (in-guest; s26- fallback)"; mig_pass="lab-test-only"
        # Recovery slot (real setup shows recovery passphrase once, verifies both)
        local rout; rout=$(ssh_sudo "sh -c 'printf %s $mig_pass > /tmp/mig-pass.key; printf %s lab-recovery-only > /tmp/mig-rec.key; cryptsetup luksAddKey --key-file /tmp/mig-pass.key $migdev /tmp/mig-rec.key 2>&1; cryptsetup open --key-file /tmp/mig-rec.key $migdev cb3100migrec 2>&1 && cryptsetup close cb3100migrec && echo RECOVERY_OK; rm -f /tmp/mig-pass.key /tmp/mig-rec.key'" 2>&1)
        printf '%s' "$rout" >> "$LOGS/migration-luks-setup.txt"
        printf '%s' "$rout" | grep -q RECOVERY_OK && jset migration recovery_slot "1 (added + unlock verified in-guest)" || jset migration recovery_slot "0 (see logs/migration-luks-setup.txt)"
      fi
    fi
    if [ "$recreate_method" = "host-side" ]; then
      jset migration recreate_note "tab-lab-luks-setup unavailable/failed in guest; host-side recreation after MP0 shutdown"
    else
      # Restore in-guest: try real helper first (record cross-edition behaviour),
      # then lab tar restore onto the unlocked Private volume.
      ensure_shared_mounted
      if [ -n "$helper" ]; then
        local rout2; rout2=$(ssh_sudo "$helper restore /mnt/tab-shared/mig-backup $migdev" 2>&1)
        printf '%s' "$rout2" > "$LOGS/migration-restore-helper.txt"
        if printf '%s' "$rout2" | grep -qi "refusing\|not tagged\|per-version"; then
          jset migration helper_cross_edition "refused (per-version backup tag; Open backup -> Private volume refused by helper design — lab tar carries the migration proof; base helper cross-edition policy needs coordinator decision)"
        elif printf '%s' "$rout2" | grep -qi "complete\|restored\|verified"; then
          jset migration helper_cross_edition "restored"
        else
          jset migration helper_cross_edition "inconclusive (see logs/migration-restore-helper.txt)"
        fi
      fi
      local tout; tout=$(ssh_sudo "sh -c 'printf %s $mig_pass | cryptsetup open --key-file - $migdev cb3100mig && mkdir -p /mnt/mig-restore && mount /dev/mapper/cb3100mig /mnt/mig-restore && tar -C /mnt/mig-restore -xf /mnt/tab-shared/mig-backup/*.tar && sync && umount /mnt/mig-restore && cryptsetup close cb3100mig && echo RESTORE_OK'" 2>&1)
      printf '%s' "$tout" > "$LOGS/migration-restore.txt"
      printf '%s' "$tout" | grep -q RESTORE_OK && jset migration restore_method "lab tar onto unlocked Private volume (in-guest)" || jset migration restore_method "lab tar FAILED (see logs/migration-restore.txt)"
    fi
  fi
  stop_qemu MP0
  if [ "$recreate_method" = "host-side" ]; then
    rm -f "$PERSIST_MIG"
    make_private_persistence "$PERSIST_MIG" 4G cb3100migpersist || { jset migration harness "mig-private-create-failed"; return 1; }
    # Restore backup tar host-side onto unlocked volume
    sudo mkdir -p /mnt/cb3100-mig /mnt/cb3100-shared
    printf '%s' "$LUKS_PASS" | sudo cryptsetup open --key-file - "$PERSIST_MIG" cb3100mig >>"$MAIN_LOG" 2>&1 || true
    sudo mount /dev/mapper/cb3100mig /mnt/cb3100-mig >>"$MAIN_LOG" 2>&1 || true
    sudo mount -o loop,ro "$SHARED_IMG" /mnt/cb3100-shared >>"$MAIN_LOG" 2>&1 || true
    sudo sh -c 'tar -C /mnt/cb3100-mig -xf /mnt/cb3100-shared/mig-backup/*.tar' >>"$MAIN_LOG" 2>&1 && jset migration restore_method "lab tar onto unlocked Private volume (host-side)" || jset migration restore_method "host-side tar FAILED"
    sudo umount /mnt/cb3100-mig /mnt/cb3100-shared 2>/dev/null || true
    sudo cryptsetup close cb3100mig >>"$MAIN_LOG" 2>&1 || true
    mig_pass="$LUKS_PASS"
  fi
  jset migration recreate_method "$recreate_method"
  jset migration mig_passphrase_used "$([ "$mig_pass" = "lab-test-only" ] && echo lab-test-only || echo workflow-input)"
  # MP: Private unlock boot — markers present, shared keep-file preserved
  if boot_edition tab_private MP A "$ENTRY_KIOSK" "$PERSIST_MIG" correct "$mig_pass"; then
    wait_android MP 1500 || true
    check_markers MP "$MIG_TOKEN" present
    local mp_ok; mp_ok=$(vget "d['profiles'].get('MP',{}).get('markers_ok','0')")
    jset migration markers_present_after "$mp_ok"
    jset migration private_unlock_after "$(vget "d['profiles'].get('MP',{}).get('luks_unlock_ok','0')")"
    ensure_shared_mounted
    local keep_content; keep_content=$(ssh_guest 'cat /mnt/tab-shared/shared-keep.txt 2>/dev/null' | tr -d '\r')
    [ "$keep_content" = "$MIG_TOKEN" ] && jset migration shared_keep_yes "1 (shared-keep.txt intact after rewrite)" || jset migration shared_keep_yes "0"
  fi
  stop_qemu MP
  local uuid_after keep_hash_after
  uuid_after=$(shared_uuid); keep_hash_after=$(shared_file_hash shared-keep.txt)
  jset migration shared_uuid_after "$uuid_after"
  if [ -n "$uuid_before" ] && [ "$uuid_before" = "$uuid_after" ] && [ "$keep_hash_before" = "$keep_hash_after" ] && [ -n "$keep_hash_before" ]; then
    jset migration shared_preserved_keep_yes "1 (UUID + file hash unchanged across rewrite)"
  else
    jset migration shared_preserved_keep_yes "0 uuid $uuid_before->$uuid_after hash $keep_hash_before->$keep_hash_after"
  fi
  # keep=no: setup recreates shared empty. Simulate host-side reformat, boot
  # Private again: shared must be empty, Private markers must survive.
  log "MIGRATION keep=no: recreating shared empty (setup keep-shared=no simulation)"
  rm -f "$SHARED_IMG"; make_shared_disk
  jset migration shared_recreated_uuid "$(shared_uuid)"
  if boot_edition tab_private MP2 A "$ENTRY_KIOSK" "$PERSIST_MIG" correct "$mig_pass"; then
    wait_android MP2 900 || true
    check_markers MP2 "$MIG_TOKEN" present
    ensure_shared_mounted
    local keep2; keep2=$(ssh_guest 'cat /mnt/tab-shared/shared-keep.txt 2>/dev/null; ls /mnt/tab-shared 2>/dev/null' | tr -d '\r')
    if printf '%s' "$keep2" | grep -q "$MIG_TOKEN"; then jset migration shared_keep_no "0-keep-file-survived-recreate"
    else jset migration shared_keep_no "1 (shared recreated empty; keep file gone by choice)"; fi
    jset migration markers_after_keep_no "$(vget "d['profiles'].get('MP2',{}).get('markers_ok','0')")"
  fi
  stop_qemu MP2
}

run_fallthrough() {
  CURRENT_EDITION="tab_open"
  T_READY=0
  if start_qemu FT 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" "$IMAGE_OPEN" "" 1 0; then
    sleep 25; qemu_screendump FT-00-fallthrough
    if serial_has "INTERNAL_DISK_STUB|Boot000|BdsDxe"; then
      jset coexistence fallthrough_simulated "1"
    else
      jset coexistence fallthrough_simulated "0-no-firmware-evidence"
    fi
    jset coexistence fallthrough_method "OVMF bootindex: USB absent, internal virtio disk (ESP GRUB stub) is next boot entry. Serial BdsDxe lines + FT-00-fallthrough.png are the evidence. MrChromebox NVRAM/ESC reality differs — user Dell test decides."
    tail -n 40 "$SERIAL_LOG" > "$LOGS/fallthrough-serial.txt" 2>/dev/null || true
  fi
  stop_qemu FT
}

# ===========================================================================
# PC-install profiles (tab-install). Each boots the live USB with a
# virtio target disk, runs tab-install in lab mode over ssh, then boots
# the target disk ALONE (no USB) and proves Tab home + marker survival.
# ID's Windows entry chainloads a stub bootmgfw.efi (a GRUB stub PE):
# that proves the menu entry executes the Windows boot-manager path,
# NOT that real Windows boots — real Windows boot stays a user-Dell
# proof. Lab install passphrase is harness-created and ephemeral.
# ===========================================================================
INSTALL_TOKEN="CB3100-INSTALL-MARKER-20DEC"
LAB_INSTALL_PASS="lab-install-pass"
IR_IMG="$OUT_DIR/install-ir.img"
ID_IMG="$OUT_DIR/install-id.img"
IP_IMG="$OUT_DIR/install-ip.img"
INSTALL_RC=1; INSTALL_DUR=0

start_qemu_install() { # $1 prof $2 image(""=internal-only) $3 persist_img $4 target_img
  local prof="$1" image="$2" persist_img="$3" target_img="$4"
  MON_SOCK="$OUT_DIR/mon-$prof.sock"; SER_SOCK="$OUT_DIR/ser-$prof.sock"
  SERIAL_LOG="$LOGS/serial-$prof.log"; QEMU_LOG="$LOGS/qemu-$prof.log"
  rm -f "$MON_SOCK" "$SER_SOCK"; : > "$SERIAL_LOG"
  local -a args=(
    -machine q35,accel=kvm -cpu host -m 4096 -smp 2
    -display gtk,gl=on
    -monitor "unix:$MON_SOCK,server,nowait"
    -chardev "socket,id=ser0,path=$SER_SOCK,server=on,wait=off,logfile=$SERIAL_LOG,logappend=on"
    -serial chardev:ser0
    -smbios "type=1,manufacturer=Dell Inc.,product=Chromebook 3100,version=cb3100-lab"
    -smbios "type=2,manufacturer=Dell Inc.,product=Chromebook 3100"
    -netdev "user,id=net0,hostfwd=tcp::$SSH_PORT-:22,hostfwd=tcp::$ADB_PORT-:5555"
    -device "virtio-net-pci,netdev=net0,mac=52:54:00:cb:31:0a"
    -device virtio-rng-pci -no-reboot
    -device "virtio-gpu-gl-pci,xres=1366,yres=768"
  )
  if [ -n "$OVMF_CODE" ] && [ -n "$OVMF_VARS_SRC" ]; then
    cp "$OVMF_VARS_SRC" "$OUT_DIR/OVMF_VARS-$prof.fd"
    args+=(-drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE" -drive "if=pflash,format=raw,file=$OUT_DIR/OVMF_VARS-$prof.fd")
  fi
  local tboot=0
  if [ -n "$image" ]; then
    tboot=1
    args+=(-device qemu-xhci,id=xhci)
    local imgfmt=raw; case "$image" in *.qcow2) imgfmt=qcow2 ;; esac
    args+=(-drive "file=$image,format=$imgfmt,if=none,id=stick,readonly=on" -device "usb-storage,drive=stick,bootindex=0,removable=true")
    if [ -n "$persist_img" ] && [ -f "$persist_img" ]; then
      args+=(-drive "file=$persist_img,format=raw,if=none,id=persist" -device "usb-storage,drive=persist,removable=true")
    fi
  fi
  args+=(-drive "file=$target_img,format=raw,if=none,id=target" -device "virtio-blk-pci,drive=target,bootindex=$tboot")
  log "[$prof] QEMU install-profile image=${image:-none(internal-only)} persist=${persist_img:-none} target=$target_img target_bootindex=$tboot"
  jsetp "$prof" edition "$CURRENT_EDITION"
  jsetp "$prof" hw "ram=4096MB smp=2 cpu=host gpu=virtio-gpu-pci display=1366x768 dmi=Dell Inc./Chromebook 3100 target=$target_img"
  jsetp "$prof" boot_device "$([ -n "$image" ] && echo usb-storage-stick+virtio-target || echo virtio-internal-only)"
  T0=$(now_s); T_READY=0; T_ANDROID=0
  qemu-system-x86_64 "${args[@]}" >"$QEMU_LOG" 2>&1 &
  QEMU_PID=$!
  sleep 5
  if kill -0 "$QEMU_PID" 2>/dev/null; then log "[$prof] QEMU pid=$QEMU_PID"; return 0; fi
  log "[$prof] QEMU failed:"; tail -n 30 "$QEMU_LOG" | tee -a "$MAIN_LOG"; return 1
}

stop_qemu_hard() { # for boots with no Linux to power off (Windows stub)
  local prof="$1"
  monitor_cmd "quit"; sleep 3
  kill -9 "$QEMU_PID" 2>/dev/null || true
  # Wait for the process (and its hostfwd ports 2222/5555) to die:
  # IP0 failed to start in 51183443816 ("Could not set up host
  # forwarding rule tcp::5555") right after ID2 hard quit.
  for i in $(seq 1 20); do kill -0 "$QEMU_PID" 2>/dev/null || break; sleep 1; done
  sleep 2
  log "[$prof] QEMU stopped (hard quit)"
  SSH_USER_USED=""; SSH_PASS_USED=""; ADB_TARGET=""; GUEST_ADB_SERIAL=""
  adb disconnect >/dev/null 2>&1 || true
}

grub_select_installed() { # $1 profile $2 entry-index (installed menu: 0 Tab, 1 safe, 2 desktop, 3 Windows)
  local prof="$1" entry="$2"
  sleep 2; qemu_screendump "$prof-00-grub"
  sleep 3; qemu_screendump "$prof-00-grub"
  local i
  for ((i=0; i<entry; i++)); do sendkey down; done
  sendkey ret
  log "[$prof] installed GRUB entry $entry selected (0 Tab, 1 safe, 2 desktop, 3 Windows)"
  jsetp "$prof" grub_entry_requested "$entry"
  sleep 3; qemu_screendump "$prof-00b-after-grub"
}

ssh_run_timeout() { # secs cmd-string
  local secs="$1"; shift
  timeout "$secs" sshpass -p "$SSH_PASS_USED" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o ServerAliveInterval=30 -o ConnectTimeout=8 -p "$SSH_PORT" "$SSH_USER_USED@127.0.0.1" "$@"
}

run_tab_install() { # $1 logname $2 timeout-secs $3 installer-args-string; sets INSTALL_RC/INSTALL_DUR
  local logname="$1" secs="$2" iargs="$3" t0
  t0=$(now_s)
  ssh_run_timeout "$secs" "sudo -n env TAB_INSTALL_LAB=1 /usr/local/bin/tab-install $iargs" > "$LOGS/$logname" 2>&1
  INSTALL_RC=$?
  INSTALL_DUR=$(( $(now_s) - t0 ))
  log "tab-install ($logname) rc=$INSTALL_RC in ${INSTALL_DUR}s; tail:"
  tail -n 15 "$LOGS/$logname" | tee -a "$MAIN_LOG"
}

guest_target_dev() { ssh_guest lsblk -dno NAME,TYPE,RM 2>/dev/null | awk '$2 == "disk" && $3 == "0" && $1 !~ /^zram/ { print $1; exit }' | tr -d '\r'; }
guest_boot_dev() {
  local src pk
  src=$(ssh_guest findmnt -no SOURCE /run/live/medium 2>/dev/null | tr -d '\r' | head -1)
  [ -n "$src" ] || src=$(ssh_guest findmnt -no SOURCE /lib/live/mount/medium 2>/dev/null | tr -d '\r' | head -1)
  [ -n "$src" ] || { echo ""; return; }
  pk=$(ssh_guest lsblk -no PKNAME "$src" 2>/dev/null | tr -d '\r' | head -1)
  [ -n "$pk" ] && echo "$pk" || basename "$src"
}

wait_provisioned() { # $1 profile $2 cap-secs — installed first boot provisions fresh
  local prof="$1" cap="$2" t0; t0=$(now_s)
  while [ $(( $(now_s) - t0 )) -lt "$cap" ]; do
    if ssh_guest 'test -f /var/lib/s26/firstboot-done && echo DONE' 2>/dev/null | grep -q DONE; then
      jsetp "$prof" provision_done "1"; jsetpn "$prof" provision_wait_s "$(( $(now_s) - t0 ))"
      log "[$prof] provisioning complete (firstboot-done) after $(( $(now_s) - t0 ))s wait"
      return 0
    fi
    sleep 15
  done
  jsetp "$prof" provision_done "0-cap-${cap}s"
  log "[$prof] provisioning not complete within ${cap}s (recorded; home proof uses adb state)"
  return 1
}

installed_evidence() { # $1 profile
  local prof="$1"
  {
    echo "== cmdline =="; ssh_guest cat /proc/cmdline
    echo "== root mount =="; ssh_guest 'findmnt -no SOURCE,FSTYPE /; mount | grep -E " on / |/boot|/boot/efi"'
    echo "== fstab =="; ssh_guest cat /etc/fstab
    echo "== crypttab =="; ssh_sudo cat /etc/crypttab
    echo "== grub.cfg =="; ssh_sudo cat /boot/grub/grub.cfg
    echo "== tab-install.conf =="; ssh_guest cat /etc/tab-install.conf
    echo "== firstboot marker / lab mode =="; ssh_guest 'ls -l /var/lib/s26/firstboot-done 2>&1; ls -l /etc/s26-lab-mode 2>&1'
    echo "== lsblk =="; ssh_guest lsblk -f
    echo "== df =="; ssh_guest 'df -h / /boot /boot/efi 2>&1'
  } > "$LOGS/installed-$prof.txt" 2>&1 || true
  log "[$prof] installed evidence: logs/installed-$prof.txt"
}

write_install_marker_linux() { # $1 profile - via ssh immediately after Linux-ready (never gated on waydroid_ok)
  ssh_guest "echo $INSTALL_TOKEN > ~/tab-install-marker.txt" || true
  log "[$1] linux install marker written via ssh"
}
write_install_marker_android() { # $1 profile - only when adb is up
  [ -n "$ADB_TARGET" ] && adb_shell "echo $INSTALL_TOKEN > /sdcard/tab-install-marker.txt" >/dev/null 2>&1 || true
  log "[$1] android install marker written via adb"
}
write_install_marker() { write_install_marker_linux "${1:-?}"; write_install_marker_android "${1:-?}"; }
check_install_marker() { # $1 profile [$2 writer profile] -> 0 if linux marker present (+ android when writer adb was proven)
  local prof="$1" writer="${2:-$1}" lm="" am=""
  lm=$(ssh_guest 'cat ~/tab-install-marker.txt 2>/dev/null' | tr -d '\r' | head -1)
  [ -n "$ADB_TARGET" ] && am=$(adb_shell 'cat /sdcard/tab-install-marker.txt 2>/dev/null' | tr -d '\r')
  jsetp "$prof" install_marker_linux "${lm:-absent}"; jsetp "$prof" install_marker_android "${am:-absent}"
  log "[$prof] install markers linux=${lm:-absent} android=${am:-absent} (writer=$writer)"
  [ "$lm" = "$INSTALL_TOKEN" ] || return 1
  if [ "$(vget "d['profiles'].get('$writer',{}).get('waydroid_ok','')")" = "1" ]; then
    [ "$am" = "$INSTALL_TOKEN" ]
  else
    log "[$prof] writer $writer adb unproven; linux marker alone satisfies marker verdict"
    return 0
  fi
}

boot_live_install() { # $1 prof $2 edition(open|private) $3 target_img
  local prof="$1" ed="$2" target="$3" img persist
  CURRENT_EDITION="tab_$ed"
  if [ "$ed" = "open" ]; then img="$IMAGE_OPEN"; persist="$PERSIST_OPEN"; EXPECTED_LABEL="tabopen"
  else img="$IMAGE_PRIVATE"; persist="$PERSIST_PRIVATE"; EXPECTED_LABEL="tabpriv"; fi
  start_qemu_install "$prof" "$img" "$persist" "$target" || { jsetp "$prof" harness "qemu-start-failed"; return 1; }
  grub_select "$prof" "$ENTRY_KIOSK"
  if [ "$ed" = "private" ]; then luks_unlock "$prof" 0 "$LUKS_PASS" || true
  else watch_no_prompt "$prof" 60 || true; fi
  wait_linux "$prof" || { log "[$prof] live boot unproven"; return 1; }
  collect_linux "$prof" || true
  ssh_up || { log "[$prof] ssh down; cannot run tab-install"; return 1; }
  ssh_guest 'ls -l /usr/local/bin/tab-install; command -v parted grub-install unsquashfs' >>"$MAIN_LOG" 2>&1 || true
  return 0
}

boot_installed() { # $1 prof $2 target_img $3 entry $4 unlock(none|correct|wrong2) [$5 pass]
  local prof="$1" target="$2" entry="$3" unlock="$4" pass="${5:-}"
  EXPECTED_LABEL="none"
  start_qemu_install "$prof" "" "" "$target" || { jsetp "$prof" harness "qemu-start-failed"; return 1; }
  grub_select_installed "$prof" "$entry"
  case "$unlock" in
    correct) luks_unlock "$prof" 0 "$pass" || true ;;
    wrong2) luks_unlock "$prof" 2 "$pass" || true ;;
  esac
  wait_linux "$prof" || { log "[$prof] installed Linux boot unproven"; return 1; }
  collect_linux "$prof" || true
  installed_evidence "$prof"
  return 0
}

host_check_installed() { # $1 img $2 prof — host-side layout/config evidence
  local img="$1" prof="$2" loop="" rootp="" espp="" p lbl
  local out="$LOGS/install-$prof-hostcheck.txt"
  {
    echo "== sgdisk -p =="; sgdisk -p "$img" 2>&1
    echo "== image blkid =="; blkid "$img" 2>&1
  } > "$out" 2>&1
  loop=$(sudo losetup -f --show -P "$img" 2>>"$MAIN_LOG") || loop=""
  if [ -n "$loop" ]; then
    for p in "$loop"p*; do
      [ -b "$p" ] || continue
      lbl=$(sudo blkid -s LABEL -o value "$p" 2>/dev/null)
      [ "$lbl" = "tabroot" ] && rootp="$p"
      [ "$lbl" = "TABESP" ] && espp="$p"
      echo "partition $p label=${lbl:-none} type=$(sudo blkid -s TYPE -o value "$p" 2>/dev/null)" >> "$out"
    done
    sudo mkdir -p /mnt/cb3100-inst /mnt/cb3100-inst-esp
    if [ -n "$rootp" ] && sudo mount -o ro "$rootp" /mnt/cb3100-inst 2>>"$MAIN_LOG"; then
      {
        echo "== /etc/fstab =="; cat /mnt/cb3100-inst/etc/fstab
        echo "== /boot/grub/grub.cfg =="; cat /mnt/cb3100-inst/boot/grub/grub.cfg 2>&1
        echo "== menuentries =="; grep -c '^menuentry' /mnt/cb3100-inst/boot/grub/grub.cfg 2>&1
        echo "== firstboot-done present? =="; ls -l /mnt/cb3100-inst/var/lib/s26/firstboot-done 2>&1
        echo "== lab mode present? =="; ls -l /mnt/cb3100-inst/etc/s26-lab-mode 2>&1
        echo "== tab-install.conf =="; cat /mnt/cb3100-inst/etc/tab-install.conf 2>&1
        echo "== root df =="; df -h /mnt/cb3100-inst | tail -1
      } >> "$out" 2>&1
      sudo umount /mnt/cb3100-inst
    fi
    if [ -n "$espp" ] && sudo mount -o ro "$espp" /mnt/cb3100-inst-esp 2>>"$MAIN_LOG"; then
      { echo "== ESP tree =="; find /mnt/cb3100-inst-esp -maxdepth 3 -type f | head -20; } >> "$out" 2>&1
      sudo umount /mnt/cb3100-inst-esp
    fi
    sudo losetup -d "$loop" >>"$MAIN_LOG" 2>&1 || true
  fi
  local entries firstboot_absent lab_present
  entries=$(grep -A1 'menuentries' "$out" 2>/dev/null | tail -1 | tr -d ' ')
  grep -q 'firstboot-done.*No such file' "$out" && firstboot_absent=1 || firstboot_absent=0
  grep -q 's26-lab-mode' "$out" && lab_present=1 || lab_present=0
  jsetp "$prof" host_grub_menuentries "${entries:-unknown}"
  jsetp "$prof" host_firstboot_marker_absent "$firstboot_absent"
  jsetp "$prof" host_lab_mode_present "$lab_present"
  log "[$prof] host check: grub entries=${entries:-?} firstboot_absent=$firstboot_absent lab_mode=$lab_present (logs/install-$prof-hostcheck.txt)"
}

run_install_ir() {
  log "=== INSTALL IR: replace, Tab-Open (blank 20G virtio disk) ==="
  rm -f "$IR_IMG"; truncate -s 20G "$IR_IMG"
  if ! boot_live_install IR0 open "$IR_IMG"; then
    jset install replace_ok "0-live-boot-failed"; stop_qemu IR0; return 1
  fi
  local tdev bdev
  tdev=$(guest_target_dev); bdev=$(guest_boot_dev)
  log "[IR0] target dev=${tdev:-?} boot dev=${bdev:-?}"
  jset install ir_target_dev "${tdev:-unknown}"; jset install ir_boot_dev "${bdev:-unknown}"
  if [ -z "$tdev" ] || [ -z "$bdev" ]; then
    jset install replace_ok "0-device-discovery-failed"; stop_qemu IR0; return 1
  fi
  # Refusals: boot disk, wrong confirm, removable persistence disk.
  local r_ok=1
  run_tab_install install-refusal-bootdisk.txt 120 "--lab --disk /dev/$bdev --mode replace --edition open --confirm $bdev --confirm-mode replace --confirm-install INSTALL"
  if [ "$INSTALL_RC" != "0" ] && grep -q REFUSED "$LOGS/install-refusal-bootdisk.txt"; then jset install refusal_bootdisk "1"; else jset install refusal_bootdisk "0 rc=$INSTALL_RC"; r_ok=0; fi
  run_tab_install install-refusal-confirm.txt 120 "--lab --disk /dev/$tdev --mode replace --edition open --confirm wrongname --confirm-mode replace --confirm-install INSTALL"
  if [ "$INSTALL_RC" != "0" ] && grep -q REFUSED "$LOGS/install-refusal-confirm.txt"; then jset install refusal_wrong_confirm "1"; else jset install refusal_wrong_confirm "0 rc=$INSTALL_RC"; r_ok=0; fi
  local pdev
  # Removable candidate: any RM=1 disk that is neither boot nor
  # target (shared disk in install boots; persistence disk is not
  # created in install-only matrix, so LABEL=tabopen finds nothing
  # — refusal_removable unproven in 51183443816).
  pdev=$(ssh_guest lsblk -dno NAME,TYPE,RM 2>/dev/null | awk -v b="$bdev" -v t="$tdev" '$2 == "disk" && $3 == "1" && $1 != b && $1 != t { print $1; exit }' | tr -d '\r')
  if [ -n "$pdev" ] && [ "$pdev" != "$tdev" ]; then
    run_tab_install install-refusal-removable.txt 120 "--lab --disk /dev/$pdev --mode replace --edition open --confirm $pdev --confirm-mode replace --confirm-install INSTALL"
    if [ "$INSTALL_RC" != "0" ] && grep -q REFUSED "$LOGS/install-refusal-removable.txt"; then jset install refusal_removable "1"; else jset install refusal_removable "0 rc=$INSTALL_RC"; r_ok=0; fi
  else
    jset install refusal_removable "unproven-persistence-dev-not-found"
  fi
  jset install refusals_ok "$r_ok"
  jset install refusals_evidence "logs/install-refusal-bootdisk.txt + install-refusal-confirm.txt + install-refusal-removable.txt (nonzero rc + REFUSED)"
  # Install.
  run_tab_install install-IR.log 1800 "--lab --disk /dev/$tdev --mode replace --edition open --confirm $tdev --confirm-mode replace --confirm-install INSTALL"
  jsetn install replace_install_s "$INSTALL_DUR"
  if [ "$INSTALL_RC" != "0" ]; then
    jset install replace_ok "0-installer-rc-$INSTALL_RC"; stop_qemu IR0; return 1
  fi
  jset install replace_installer "1 (logs/install-IR.log)"
  stop_qemu IR0
  host_check_installed "$IR_IMG" IR
  # Installed boot 1: internal disk only.
  CURRENT_EDITION="tab_open"
  if boot_installed IR1 "$IR_IMG" 0 none; then
    write_install_marker_linux IR1
    if wait_android IR1; then
      wait_provisioned IR1 1500 || true
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 3
      adb_screencap IR1-02-installed-home || true
      qemu_screendump IR1-02b-installed-kiosk
      write_install_marker_android IR1
      jset install replace_home "1 (shots/IR1-02-installed-home.png)"
    else
      jset install replace_home "0-waydroid-down"
    fi
  else
    jset install replace_home "0-boot-failed"
  fi
  stop_qemu IR1
  # Installed boot 2: marker survival.
  if boot_installed IR2 "$IR_IMG" 0 none; then
    wait_android IR2 || true
    if check_install_marker IR2 IR1; then jset install replace_marker_survives "1"; else jset install replace_marker_survives "0"; fi
    adb_screencap IR2-02-installed-home || true
  fi
  stop_qemu IR2
  local ok=0
  [ "$(vget "d['install'].get('replace_home','')")" = "1 (shots/IR1-02-installed-home.png)" ] && \
  [ "$(vget "d['install'].get('replace_marker_survives','')")" = "1" ] && ok=1
  jset install replace_ok "$ok"
  log "INSTALL IR verdict: replace_ok=$ok"
}

slice_hash() { # $1 img $2 first-sector $3 last-sector -> sha256 of the byte slice
  python3 - "$1" "$2" "$3" <<'PYEOF'
import hashlib, sys
img, s, e = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
h = hashlib.sha256()
with open(img, "rb") as f:
    f.seek(s * 512)
    left = (e - s + 1) * 512
    while left > 0:
        chunk = f.read(min(8 * 1024 * 1024, left))
        if not chunk:
            break
        h.update(chunk)
        left -= len(chunk)
print(h.hexdigest())
PYEOF
}

ID_BOOTMGR_HASH_BEFORE=""; ID_NTFS_HASH_BEFORE=""; ID_NTFS_LINE_BEFORE=""
make_id_target() {
  rm -f "$ID_IMG"; truncate -s 20G "$ID_IMG"
  log "creating ID Windows-like target (GPT: ESP 512M stub bootmgr + NTFS 6G + ~13G free)"
  sgdisk -Z "$ID_IMG" >>"$MAIN_LOG" 2>&1
  sgdisk -n 1:2048:+512M -t 1:EF00 -c 1:"EFI System" "$ID_IMG" >>"$MAIN_LOG" 2>&1
  sgdisk -n 2:0:+6G -t 2:0700 -c 2:"WINDOWS" "$ID_IMG" >>"$MAIN_LOG" 2>&1
  local esp="$OUT_DIR/install-id-esp.img"
  truncate -s 512M "$esp"; mkfs.vfat -n ESP "$esp" >>"$MAIN_LOG" 2>&1
  local grubefi=""
  for g in /usr/lib/grub/x86_64-efi/monolithic/grubx64.efi /usr/lib/grub/x86_64-efi/grubx64.efi; do [ -f "$g" ] && grubefi="$g" && break; done
  [ -n "$grubefi" ] || { log "ID target: no grubx64.efi for stub bootmgr"; return 1; }
  mmd -i "$esp" ::EFI ::EFI/BOOT ::EFI/Microsoft ::EFI/Microsoft/Boot ::boot ::boot/grub >>"$MAIN_LOG" 2>&1 || true
  mcopy -i "$esp" "$grubefi" ::EFI/Microsoft/Boot/bootmgfw.efi >>"$MAIN_LOG" 2>&1
  mcopy -i "$esp" "$grubefi" ::EFI/BOOT/BOOTX64.EFI >>"$MAIN_LOG" 2>&1
  printf 'set timeout=10\nmenuentry "WINDOWS-STUB-BOOTMGR" { echo WINDOWS_STUB_BOOTMGR_REACHED; sleep 20 }\n' > /tmp/id-stub.cfg
  mcopy -i "$esp" /tmp/id-stub.cfg ::boot/grub/grub.cfg >>"$MAIN_LOG" 2>&1
  printf 'WINDOWS-ESP-MARKER\n' > /tmp/id-esp-marker.txt
  mcopy -i "$esp" /tmp/id-esp-marker.txt ::windows-esp-marker.txt >>"$MAIN_LOG" 2>&1
  mcopy -i "$esp" ::EFI/Microsoft/Boot/bootmgfw.efi /tmp/bootmgfw-before.efi >>"$MAIN_LOG" 2>&1
  ID_BOOTMGR_HASH_BEFORE=$(sha256sum /tmp/bootmgfw-before.efi | awk '{print $1}')
  dd if="$esp" of="$ID_IMG" bs=512 seek=2048 conv=notrunc >>"$MAIN_LOG" 2>&1
  local loop
  loop=$(sudo losetup -f --show -P "$ID_IMG" 2>>"$MAIN_LOG") || loop=""
  [ -n "$loop" ] || { log "ID target: losetup failed"; return 1; }
  sudo mkntfs -F -L WINDOWS "${loop}p2" >>"$MAIN_LOG" 2>&1 || sudo mkfs.ntfs -F -L WINDOWS "${loop}p2" >>"$MAIN_LOG" 2>&1
  sudo mkdir -p /mnt/cb3100-idntfs
  if sudo mount -t ntfs3 "${loop}p2" /mnt/cb3100-idntfs 2>>"$MAIN_LOG" || sudo mount "${loop}p2" /mnt/cb3100-idntfs 2>>"$MAIN_LOG"; then
    echo "WINDOWS-INTERNAL-MARKER" | sudo tee /mnt/cb3100-idntfs/windows-marker.txt >/dev/null
    sudo mkdir -p /mnt/cb3100-idntfs/Users/Test/Documents
    echo "user document that Tab must never modify" | sudo tee /mnt/cb3100-idntfs/Users/Test/Documents/keep.txt >/dev/null
    sudo umount /mnt/cb3100-idntfs
  fi
  sudo losetup -d "$loop" >>"$MAIN_LOG" 2>&1 || true
  sgdisk -p "$ID_IMG" > "$LOGS/install-ID-partitions-before.txt" 2>&1
  ID_NTFS_LINE_BEFORE=$(sgdisk -i 2 "$ID_IMG" 2>/dev/null | grep -E 'First sector|Last sector|Partition unique GUID' | tr '\n' ' ')
  local fs ls_
  fs=$(sgdisk -i 2 "$ID_IMG" 2>/dev/null | awk '/First sector/ { print $3 }')
  ls_=$(sgdisk -i 2 "$ID_IMG" 2>/dev/null | awk '/Last sector/ { print $3 }')
  ID_NTFS_HASH_BEFORE=$(slice_hash "$ID_IMG" "$fs" "$ls_")
  jset install id_bootmgr_hash_before "$ID_BOOTMGR_HASH_BEFORE"
  jset install id_ntfs_hash_before "$ID_NTFS_HASH_BEFORE"
  jset install id_stub "EFI/Microsoft/Boot/bootmgfw.efi = GRUB stub PE (WINDOWS-STUB-BOOTMGR menu) + NTFS WINDOWS 6G + free space; stub chainload proves the entry executes the boot-manager path, not real Windows boot"
  log "ID target ready: bootmgr sha256=$ID_BOOTMGR_HASH_BEFORE ntfs slice sha256=$ID_NTFS_HASH_BEFORE"
}

run_install_id() {
  log "=== INSTALL ID: alongside Windows, Tab-Open (dual-boot) ==="
  make_id_target || { jset install dualboot_ok "0-target-create-failed"; return 1; }
  if ! boot_live_install ID0 open "$ID_IMG"; then
    jset install dualboot_ok "0-live-boot-failed"; stop_qemu ID0; return 1
  fi
  local tdev
  tdev=$(guest_target_dev)
  log "[ID0] target dev=${tdev:-?}"
  if [ -z "$tdev" ]; then jset install dualboot_ok "0-device-discovery-failed"; stop_qemu ID0; return 1; fi
  run_tab_install install-ID.log 1800 "--lab --disk /dev/$tdev --mode alongside --edition open --confirm $tdev --confirm-mode alongside --confirm-install INSTALL"
  jsetn install dualboot_install_s "$INSTALL_DUR"
  if [ "$INSTALL_RC" != "0" ]; then
    jset install dualboot_ok "0-installer-rc-$INSTALL_RC"; stop_qemu ID0; return 1
  fi
  jset install dualboot_installer "1 (logs/install-ID.log)"
  stop_qemu ID0
  host_check_installed "$ID_IMG" ID
  # Host-side Windows-untouched proofs.
  sgdisk -p "$ID_IMG" > "$LOGS/install-ID-partitions-after.txt" 2>&1
  local ntfs_line_after fs ls_ ntfs_hash_after bootmgr_hash_after loop
  ntfs_line_after=$(sgdisk -i 2 "$ID_IMG" 2>/dev/null | grep -E 'First sector|Last sector|Partition unique GUID' | tr '\n' ' ')
  fs=$(sgdisk -i 2 "$ID_IMG" 2>/dev/null | awk '/First sector/ { print $3 }')
  ls_=$(sgdisk -i 2 "$ID_IMG" 2>/dev/null | awk '/Last sector/ { print $3 }')
  ntfs_hash_after=$(slice_hash "$ID_IMG" "$fs" "$ls_")
  [ "$ntfs_line_after" = "$ID_NTFS_LINE_BEFORE" ] && [ "$ntfs_hash_after" = "$ID_NTFS_HASH_BEFORE" ] \
    && jset install dualboot_ntfs_untouched "1 (partition line + NTFS slice hash unchanged)" \
    || jset install dualboot_ntfs_untouched "0 line_same=$([ "$ntfs_line_after" = "$ID_NTFS_LINE_BEFORE" ] && echo 1 || echo 0) hash $ID_NTFS_HASH_BEFORE->$ntfs_hash_after"
  loop=$(sudo losetup -f --show -P "$ID_IMG" 2>>"$MAIN_LOG") || loop=""
  bootmgr_hash_after=""
  if [ -n "$loop" ]; then
    sudo mkdir -p /mnt/cb3100-inst-esp
    if sudo mount -o ro "${loop}p1" /mnt/cb3100-inst-esp 2>>"$MAIN_LOG"; then
      bootmgr_hash_after=$(sha256sum /mnt/cb3100-inst-esp/EFI/Microsoft/Boot/bootmgfw.efi 2>/dev/null | awk '{print $1}')
      { echo "== ESP after install =="; find /mnt/cb3100-inst-esp -maxdepth 4 -type f; echo "== esp marker =="; cat /mnt/cb3100-inst-esp/windows-esp-marker.txt 2>&1; } > "$LOGS/install-ID-esp-after.txt" 2>&1
      sudo umount /mnt/cb3100-inst-esp
    fi
    sudo losetup -d "$loop" >>"$MAIN_LOG" 2>&1 || true
  fi
  [ -n "$bootmgr_hash_after" ] && [ "$bootmgr_hash_after" = "$ID_BOOTMGR_HASH_BEFORE" ] \
    && jset install dualboot_bootmgr_untouched "1 (bootmgfw.efi sha256 unchanged)" \
    || jset install dualboot_bootmgr_untouched "0 $ID_BOOTMGR_HASH_BEFORE->$bootmgr_hash_after"
  if grep -q 'menuentry "Windows"' "$LOGS/install-ID-hostcheck.txt" && grep -q 'chainloader' "$LOGS/install-ID-hostcheck.txt"; then
    jset install dualboot_windows_entry "1 (grub.cfg chainloader entry; logs/install-ID-hostcheck.txt)"
  else
    jset install dualboot_windows_entry "0 (see logs/install-ID-hostcheck.txt)"
  fi
  # Installed boot 1: Tab entry -> home. Menu shot = dual-boot menu proof.
  CURRENT_EDITION="tab_open"
  if boot_installed ID1 "$ID_IMG" 0 none; then
    if wait_android ID1; then
      wait_provisioned ID1 900 || true
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 3
      adb_screencap ID1-02-installed-home || true
      qemu_screendump ID1-02b-installed-kiosk
      jset install dualboot_home "1 (shots/ID1-02-installed-home.png; menu shots/ID1-00-grub.png)"
    else
      jset install dualboot_home "0-waydroid-down"
    fi
  else
    jset install dualboot_home "0-boot-failed"
  fi
  stop_qemu ID1
  # Windows-entry verdict from the installed boot's own grub.cfg dump
  # (logs/installed-ID1.txt): the hostcheck grep ran before ID1 booted
  # and missed the file at verdict time in run 50619052389.
  if grep -q 'menuentry "Windows"' "$LOGS/installed-ID1.txt" 2>/dev/null && grep -q 'chainloader' "$LOGS/installed-ID1.txt" 2>/dev/null; then
    jset install dualboot_windows_entry "1 (grub.cfg chainloader entry; logs/installed-ID1.txt)"
  elif grep -q 'menuentry "Windows"' "$LOGS/install-ID-hostcheck.txt" 2>/dev/null && grep -q 'chainloader' "$LOGS/install-ID-hostcheck.txt" 2>/dev/null; then
    jset install dualboot_windows_entry "1 (grub.cfg chainloader entry; logs/install-ID-hostcheck.txt)"
  else
    jset install dualboot_windows_entry "0 (see logs/installed-ID1.txt + logs/install-ID-hostcheck.txt)"
  fi
  # Installed boot 2: Windows entry -> stub boot manager screen.
  EXPECTED_LABEL="none"
  if start_qemu_install ID2 "" "" "$ID_IMG"; then
    grub_select_installed ID2 3
    sleep 12; qemu_screendump ID2-windows-stub
    local mh sh2
    mh=$(shot_hash "$SHOTS/ID2-00-grub.png"); sh2=$(shot_hash "$SHOTS/ID2-windows-stub.png")
    if [ -n "$sh2" ] && [ "$sh2" != "$mh" ]; then
      jset install dualboot_chainload "1 (frame left the Tab menu for the stub boot manager; shots/ID2-windows-stub.png — stub chainload only, real Windows boot is a user-Dell proof)"
    else
      jset install dualboot_chainload "0-frame-stuck-at-menu (shots/ID2-windows-stub.png)"
    fi
  fi
  stop_qemu_hard ID2
  local ok=0
  [ "$(vget "d['install'].get('dualboot_home','')")" = "1 (shots/ID1-02-installed-home.png; menu shots/ID1-00-grub.png)" ] && \
  { [ "$(vget "d['install'].get('dualboot_windows_entry','')")" = "1 (grub.cfg chainloader entry; logs/installed-ID1.txt)" ] || [ "$(vget "d['install'].get('dualboot_windows_entry','')")" = "1 (grub.cfg chainloader entry; logs/install-ID-hostcheck.txt)" ]; } && \
  [ "$(vget "d['install'].get('dualboot_bootmgr_untouched','')")" = "1 (bootmgfw.efi sha256 unchanged)" ] && \
  [ "$(vget "d['install'].get('dualboot_ntfs_untouched','')")" = "1 (partition line + NTFS slice hash unchanged)" ] && ok=1
  jset install dualboot_ok "$ok"
  log "INSTALL ID verdict: dualboot_ok=$ok"
}

offline_ip_checks() {
  log "OFFLINE install-IP: examining $IP_IMG root partition without passphrase"
  local loop luksp="" p
  loop=$(sudo losetup -f --show -P "$IP_IMG" 2>>"$MAIN_LOG") || loop=""
  if [ -z "$loop" ]; then jset install private_offline_unreadable "0-losetup-failed"; return 1; fi
  for p in "$loop"p*; do
    [ -b "$p" ] || continue
    [ "$(sudo blkid -s TYPE -o value "$p" 2>/dev/null)" = "crypto_LUKS" ] && luksp="$p"
  done
  {
    echo "== partitions =="; sgdisk -p "$IP_IMG" 2>&1
    echo "== LUKS partition: ${luksp:-none} =="
    echo "== cryptsetup isLuks =="; cryptsetup isLuks "$luksp"; echo "rc=$?"
    echo "== luksDump header =="; cryptsetup luksDump "$luksp" 2>&1 | head -30
    echo "== mount without passphrase (must fail) =="
    sudo mkdir -p /mnt/cb3100-ipoff
    sudo mount -o ro "$luksp" /mnt/cb3100-ipoff 2>&1; echo "mount rc=$?"
    sudo umount /mnt/cb3100-ipoff 2>/dev/null || true
    echo "== open with wrong passphrase (must fail) =="
    printf '%s' "$WRONG_PASS" | sudo cryptsetup open --key-file - "$luksp" cb3100ipoff 2>&1; echo "open rc=$?"
    sudo cryptsetup close cb3100ipoff 2>/dev/null || true
    echo "== open with lab install passphrase (must succeed) =="
    printf '%s' "$LAB_INSTALL_PASS" | sudo cryptsetup open --key-file - "$luksp" cb3100ipoff 2>&1; echo "open rc=$?"
    if sudo mount -o ro /dev/mapper/cb3100ipoff /mnt/cb3100-ipoff 2>&1; then
      echo "== fstab =="; cat /mnt/cb3100-ipoff/etc/fstab
      echo "== crypttab =="; cat /mnt/cb3100-ipoff/etc/crypttab
      echo "== firstboot-done present? =="; ls -l /mnt/cb3100-ipoff/var/lib/s26/firstboot-done 2>&1
      sudo umount /mnt/cb3100-ipoff
    fi
    sudo cryptsetup close cb3100ipoff 2>/dev/null || true
    echo "== raw grep lab passphrase in image (must be 0) =="
    grep -a -c "$LAB_INSTALL_PASS" "$IP_IMG" || echo "grep rc=$? (1 = absent, expected)"
  } > "$LOGS/install-IP-offline.txt" 2>&1
  sudo losetup -d "$loop" >>"$MAIN_LOG" 2>&1 || true
  local isluks=0 mount_fails=0 wrong_fails=0 pass_absent=0
  [ -n "$luksp" ] && isluks=1
  grep -q "mount rc=0" "$LOGS/install-IP-offline.txt" || mount_fails=1
  grep -q "No key available" "$LOGS/install-IP-offline.txt" && wrong_fails=1
  grep -a -q "$LAB_INSTALL_PASS" "$IP_IMG" || pass_absent=1
  jset install private_offline_is_luks "$isluks"
  jset install private_offline_mount_fails "$mount_fails"
  jset install private_offline_wrong_pass_fails "$wrong_fails"
  jset install private_offline_passphrase_absent_raw "$pass_absent"
  jset install private_offline_unreadable "$([ "$isluks" = 1 ] && [ "$mount_fails" = 1 ] && [ "$wrong_fails" = 1 ] && echo 1 || echo 0)"
  jset install private_offline_evidence "logs/install-IP-offline.txt (isLuks + mount/open failure rc + fstab/crypttab read after correct unlock)"
  log "OFFLINE install-IP: isLuks=$isluks mount_fails=$mount_fails wrong_fails=$wrong_fails pass_absent=$pass_absent"
}

run_install_ip() {
  log "=== INSTALL IP: replace, Tab-Private (LUKS2 root) ==="
  rm -f "$IP_IMG"; truncate -s 20G "$IP_IMG"
  if ! boot_live_install IP0 private "$IP_IMG"; then
    jset install private_ok "0-live-boot-failed"; stop_qemu IP0; return 1
  fi
  local tdev
  tdev=$(guest_target_dev)
  log "[IP0] target dev=${tdev:-?}"
  if [ -z "$tdev" ]; then jset install private_ok "0-device-discovery-failed"; stop_qemu IP0; return 1; fi
  ssh_sudo "sh -c 'printf %s $LAB_INSTALL_PASS > /run/tab-lab-pass; chmod 600 /run/tab-lab-pass'" >/dev/null 2>&1
  run_tab_install install-IP.log 1800 "--lab --disk /dev/$tdev --mode replace --edition private --passphrase-file /run/tab-lab-pass --confirm $tdev --confirm-mode replace --confirm-install INSTALL"
  jsetn install private_install_s "$INSTALL_DUR"
  if grep -q "$LAB_INSTALL_PASS" "$LOGS/install-IP.log"; then
    jset install private_passphrase_not_logged "0-LEAKED-INTO-INSTALL-LOG"
  else
    jset install private_passphrase_not_logged "1"
  fi
  if [ "$INSTALL_RC" != "0" ]; then
    jset install private_ok "0-installer-rc-$INSTALL_RC"; stop_qemu IP0; return 1
  fi
  jset install private_installer "1 (logs/install-IP.log)"
  local rec_pass
  rec_pass=$(ssh_sudo "cat /run/tab-lab-pass.recovery" 2>/dev/null | tr -d '\r' | head -1)
  if [ -n "$rec_pass" ]; then jset install private_recovery_file "1 (recovery keyslot generated; value held host-side only for unlock proof)"; else jset install private_recovery_file "0"; fi
  stop_qemu IP0
  offline_ip_checks
  # Installed boot 1: wrong x2 (never unlocks) then recovery unlock.
  CURRENT_EDITION="tab_private"
  if boot_installed IP1 "$IP_IMG" 0 wrong2 "$rec_pass"; then
    jset install private_wrong_x2_locked "$(vget "d['profiles'].get('IP1',{}).get('wrong_pass_all_locked','0')")"
    jset install private_recovery_unlock "$(vget "d['profiles'].get('IP1',{}).get('luks_unlock_ok','0')")"
    write_install_marker_linux IP1
    if wait_android IP1 1200; then
      wait_provisioned IP1 300 || true
      adb_shell input keyevent 3 >/dev/null 2>&1 || true; sleep 3
      adb_screencap IP1-02-installed-home || true
      write_install_marker_android IP1
      jset install private_home_recovery_boot "1 (shots/IP1-02-installed-home.png)"
    else
      jset install private_home_recovery_boot "0-waydroid-down"
    fi
  else
    jset install private_home_recovery_boot "0-boot-failed"
  fi
  stop_qemu IP1
  # Installed boot 2: main passphrase unlock + marker survival.
  if boot_installed IP2 "$IP_IMG" 0 correct "$LAB_INSTALL_PASS"; then
    jset install private_main_unlock "$(vget "d['profiles'].get('IP2',{}).get('luks_unlock_ok','0')")"
    wait_android IP2 900 || true
    if check_install_marker IP2 IP1; then jset install private_marker_survives "1"; else jset install private_marker_survives "0"; fi
    adb_screencap IP2-02-installed-home || true
  fi
  stop_qemu IP2
  local ok=0
  [ "$(vget "d['install'].get('private_wrong_x2_locked','')")" = "1" ] && \
  [ "$(vget "d['install'].get('private_recovery_unlock','')")" = "1" ] && \
  [ "$(vget "d['install'].get('private_main_unlock','')")" = "1" ] && \
  [ "$(vget "d['install'].get('private_marker_survives','')")" = "1" ] && \
  [ "$(vget "d['install'].get('private_offline_unreadable','')")" = "1" ] && \
  [ "$(vget "d['install'].get('private_passphrase_not_logged','')")" = "1" ] && ok=1
  jset install private_ok "$ok"
  log "INSTALL IP verdict: private_ok=$ok"
}

run_install_suite() {
  log "=== PC-INSTALL SUITE (tab-install: IR replace/Open, ID dual-boot/Open, IP Private replace) ==="
  make_open_persistence "$PERSIST_OPEN" 6G tabopen || log "WARN open persistence creation failed"
  make_private_persistence "$PERSIST_PRIVATE" 6G cb3100persist || log "WARN private persistence creation failed"
  jset install suite "IR replace/Open + refusals; ID alongside/Open dual-boot (stub bootmgfw chainload); IP replace/Private (recovery unlock, wrong-pass lockout, offline unreadable)"
  jset install note "Installed boots run the target disk alone (no USB stick). The ID Windows entry chainloads a stub bootmgfw.efi: that proves the entry executes the Windows boot-manager path and that bootmgfw.efi/NTFS are untouched; real Windows boot remains a user-Dell proof. Lab install passphrase is harness-created (lab-install-pass) and never a user secret; the generated recovery passphrase is used host-side for the unlock proof and never recorded in verdicts."
  if [ -f "$IMAGE_OPEN" ]; then run_install_ir; else jset install replace_ok "0-open-image-missing"; fi
  if [ -f "$IMAGE_OPEN" ]; then run_install_id; else jset install dualboot_ok "0-open-image-missing"; fi
  if [ -f "$IMAGE_PRIVATE" ]; then run_install_ip; else jset install private_ok "0-private-image-missing"; fi
}

run_smoke() {
  log "SMOKE: stock Debian live ISO, profile A hardware, USB boot, GRUB driving + frame progression"
  CURRENT_EDITION=""
  T_READY=0
  start_qemu A 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" "$IMAGE_PATH" "" 0 1 || { jset run harness fatal-qemu-start; exit 1; }
  grub_select A 0
  if ! wait_linux A && [ "$BOOT_VIA" = "usb" ]; then
    log "USB boot unproven; retrying smoke via cdrom to isolate USB vs harness fault"
    jsetp A usb_boot "unproven-retrying-cdrom"
    stop_qemu A; BOOT_VIA=virtio; T_READY=0
    start_qemu A 4096 2 host virtio-gpu-pci 1366 768 52:54:00:cb:31:0a "Dell Inc." "Chromebook 3100" "$IMAGE_PATH" "" 0 1 || { jset run harness fatal-qemu-start; exit 1; }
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
  if [ "$PROFILE_MATRIX" = "install" ]; then
    run_install_suite
    return 0
  fi
  # Split dispatches (full-matrix run 50987886525 cancelled on ~7GB
  # upload): open-ab/private-ab = one edition reboot+second-PC;
  # open-full/private-full = one edition all entries; migration =
  # both a-only + migration only. Suites read PROFILE_MATRIX for
  # a-only/a-b early returns, so map splits onto those gates.
  local want_open=1 want_private=1 want_migration=0 want_install=0
  case "$PROFILE_MATRIX" in
    open-ab) want_private=0; PROFILE_MATRIX=a-b ;;
    private-ab) want_open=0; PROFILE_MATRIX=a-b ;;
    open-full) want_private=0; PROFILE_MATRIX=full ;;
    private-full) want_open=0; PROFILE_MATRIX=full ;;
    migration) want_migration=1; PROFILE_MATRIX=a-only ;;
    full) want_migration=1; want_install=1 ;;
  esac
  make_internal_disk
  make_shared_disk
  if [ "$want_open" = "1" ]; then
    if [ -f "$IMAGE_OPEN" ]; then run_open_suite; else jsete tab_open image "missing — suite skipped"; fi
  fi
  if [ "$want_private" = "1" ]; then
    if [ -f "$IMAGE_PRIVATE" ]; then run_private_suite; else jsete tab_private image "missing — suite skipped"; fi
  fi
  if [ "$want_migration" = "1" ] && [ -f "$IMAGE_OPEN" ] && [ -f "$IMAGE_PRIVATE" ]; then
    run_migration
    [ "$want_install" = "1" ] && run_fallthrough
  elif [ "$want_migration" = "1" ]; then
    jset migration harness "skipped — needs both edition images"
  fi
  if [ "$want_install" = "1" ]; then
    run_install_suite
  fi
  local hash_final; hash_final=$(sha256sum "$INTERNAL_IMG" | awk '{print $1}')
  jset coexistence internal_hash_final "$hash_final"
  [ "$hash_final" = "$INTERNAL_HASH_BEFORE" ] && jset coexistence internal_hash_unchanged "1" || jset coexistence internal_hash_unchanged "0-CHANGED"
}

# ===========================================================================
if [ "$MODE" = "smoke" ]; then run_smoke; else run_full; fi

python3 - "$VERDICTS" <<'PYEOF'
import json, sys, collections
p = sys.argv[1]; d = json.load(open(p))
P = d.get("profiles", {}); E = d.get("editions", {}); M = d.get("migration", {}); C = d.get("coexistence", {})
def g(prof, key, default=""):
    return P.get(prof, {}).get(key, default)
# Per-edition app counts (edition first: tab_open, then tab_private)
counts = {}
for a in d.get("apps", []):
    k = f"{a.get('edition','?')}:{a['profile']}:{a['verdict']}"
    counts[k] = counts.get(k, 0) + 1
d["run"]["verdict_counts"] = counts
for ed in ("tab_open", "tab_private"):
    ed_counts = collections.Counter(a["verdict"] for a in d.get("apps", []) if a.get("edition") == ed)
    E.setdefault(ed, {})["app_verdict_counts"] = dict(ed_counts)
    E[ed]["apps_total"] = sum(ed_counts.values())
    E[ed]["apps_runs"] = ed_counts.get("runs", 0)
# TAB-OPEN rollup (priority 1)
o = E.setdefault("tab_open", {})
o["boots_to_home_no_prompt"] = "1" if g("OA", "luks_prompt_seen") == "0" and g("OA", "boot_ok") == "1" else f"0 prompt={g('OA','luks_prompt_seen')} boot_ok={g('OA','boot_ok')}"
o["waydroid_home"] = g("OA", "waydroid_ok")
o["persistence_reboot"] = g("OA2", "markers_ok")
o["persistence_profile_b"] = g("OB", "markers_ok")
o["shared_exchange"] = g("OA", "shared_exchange_ok")
o["fallback_desktop_entry"] = g("OD", "grub_entry_verified")
o["dex_windows"] = g("OA", "dex_windows")
o["dex_evidence"] = g("OA", "dex_evidence")
o.setdefault("offline_marker_found_raw", "unproven-not-run")
# TAB-PRIVATE rollup (priority 2)
pr = E.setdefault("tab_private", {})
pr["unlock_correct_ok"] = g("PA", "luks_unlock_ok")
pr["unlock_seconds"] = g("PA", "unlock_seconds")
pr["unlock_seconds_note"] = "Fleex-class profile PA (4GB, 2 vCPU), correct-pass submit -> persistence mounted; argon2id iter-time 2000ms. Runner CPU != Fleex CPU; KDF seconds will differ on the Dell."
wlocked = g("PWRONG", "wrong_pass_all_locked"); wmarkers = g("PWRONG", "markers_ok")
pr["wrong_pass_x2_never_unlocks"] = "1" if wlocked == "1" and g("PWRONG", "luks_unlock_ok") == "1" else f"0 all_locked={wlocked} unlock_after={g('PWRONG','luks_unlock_ok')}"
pr["persistence_reboot"] = wmarkers
pr["persistence_profile_b"] = g("PB", "markers_ok")
pr["safe_graphics_home"] = g("PS", "waydroid_ok")
pr["dex_windows"] = g("PA", "dex_windows")
pr["dex_evidence"] = g("PA", "dex_evidence")
pr["shared_exchange"] = g("PA", "shared_exchange_ok")
pr.setdefault("offline_unreadable", "unproven-not-run")
pr.setdefault("nopersist_no_unlock", "unproven-not-run")
# Label selection per edition (cmdline label == mounted label every boot)
for ed, profs in (("tab_open", ["OA", "OA2", "OB", "OD", "MO"]), ("tab_private", ["PA", "PWRONG", "PB", "PS", "MP", "MP2"])):
    boots = {k: g(k, "label_selection_ok") for k in profs if g(k, "label_selection_ok") not in ("", "na")}
    E[ed]["label_selection_per_boot"] = boots
    E[ed]["label_selection_reliable"] = "1" if boots and all(v == "1" for v in boots.values()) else ("0 see logs/label-evidence-*.txt" if boots else "unproven-no-boots")
    E[ed]["label_evidence"] = "logs/label-evidence-<profile>.txt per boot (cmdline persistence-label + mounted device + blkid label)"
# Migration rollup
M["path"] = "Tab-Open backup -> rewrite stick with Tab-Private.iso -> Private setup (recovery slot) -> restore -> data present (user's exact switch path)"
M["migration_ok"] = "1" if (M.get("backup_ok") == "1" and M.get("markers_present_after") == "1" and M.get("private_unlock_after") == "1") else "0"
# PC-install rollup (tab-install)
I = d.setdefault("install", {})
for k in ("replace_ok", "dualboot_ok", "private_ok", "refusals_ok"):
    I.setdefault(k, "unproven-not-run")
I["evidence"] = "logs/install-IR.log, install-ID.log, install-IP.log (installer runs); logs/install-refusal-*.txt; logs/installed-IR1/IR2/ID1/IP1/IP2.txt (fstab/crypttab/grub.cfg from installed boots); logs/install-IR/ID-hostcheck.txt; logs/install-IP-offline.txt; shots/IR1-02-installed-home.png, ID1-00-grub.png (dual menu), ID1-02-installed-home.png, ID2-windows-stub.png, IP1/IP2-02-installed-home.png"
I["limits"] = "Lab proves install mechanics on QEMU virtio disks with fresh OVMF vars (removable fallback boot path). Real-hardware limits stay user-Dell proofs: Dell 16GB eMMC replace fit (rootfs size recorded in hostcheck df), MrChromebox boot-menu behaviour, Secure Boot (installed GRUB is unsigned grub-install --removable; Fleex MrChromebox runs SB off), and real Windows boot after alongside install (ID chainloads a stub bootmgfw.efi only)."
# Checklist map: Dell3100-Open-ISO-Live-Test-Checklist.md items -> lab evidence
d["checklist_map"] = {
  "boot_esc_usb_a": {"lab": "USB-storage (xHCI) boot + GRUB sendkey selection proven in QEMU/OVMF sim (shots/*-00-grub.png, boot_device per profile)", "decided_by": "user Dell (ESC menu + MrChromebox NVRAM + real USB-A port)"},
  "tab_open_no_password_prompt_home": {"lab": f"OA luks_prompt_seen={g('OA','luks_prompt_seen')} waydroid_ok={g('OA','waydroid_ok')} (shots/OA-02-waydroid-home.png)", "decided_by": "lab for prompt/home mechanics; user Dell for real boot feel + first-boot time"},
  "hardware_display_wifi_bt_audio_keys_touchpad_webcam_battery_sleep_usbc": {"lab": "NOT lab-provable (QEMU sim: DMI/display res/renderer recorded per profile only)", "decided_by": "user Dell checklist"},
  "apps_checklist": {"lab": "per-edition Tab app matrix (apps[] with edition tab_open/tab_private; counts in editions.*.app_verdict_counts; tablet One UI Home, Samsung Notes, DeX components first) + OA checklist_aosp_apps probe; install methods recorded (extra-app install path)", "decided_by": "lab for crash/run classification; user Dell for smoothness verdict"},
  "dex_windows_1366x768": {"lab": f"OA dex_windows={g('OA','dex_windows')} PA dex_windows={g('PA','dex_windows')} (shots/OA-dex-*.png, shots/PA-dex-*.png; dumpsys window evidence in logs/dex-*.txt) — works/partial/unavailable, never faked", "decided_by": "lab for window-mode mechanics at 1366x768; user Dell for real DeX feel"},
  "persistence_wallpaper_note_wifi": {"lab": f"markers = home file + dummy Wi-Fi + Android files; OA2 reboot markers_ok={g('OA2','markers_ok')}, OB profile-B markers_ok={g('OB','markers_ok')}", "decided_by": "lab mechanics; user Dell repeats with real wallpaper/note/Wi-Fi"},
  "windows_intact_clock": {"lab": f"internal_hash_unchanged={C.get('internal_hash_unchanged')} ntfs_ro={C.get('ntfs_ro_mount_ok')} write_blocked={C.get('ntfs_write_blocked')} rtc_utc={C.get('rtc_utc_ok')} (Tab side only)", "decided_by": "user Dell (Windows boots, clock correct)"},
  "switch_to_tab_private": {"lab": f"migration_ok={M.get('migration_ok')} backup={M.get('backup_method')} restore={M.get('restore_method')} recovery_slot={M.get('recovery_slot')} keep_yes={M.get('shared_keep_yes')} keep_no={M.get('shared_keep_no')}; wrong/correct passphrase: PWRONG/PA", "decided_by": "lab for data path; user sets real passphrase + stores recovery offline"},
  "usb_speed_tier": {"lab": "benchmark binary output recorded if present in image (profiles.*.benchmark); QEMU storage is not USB flash", "decided_by": "user USB-SPEED-CHECK.ps1 on his 64GB stick"},
  "pc_install_option": {"lab": f"install.replace_ok={I.get('replace_ok')} dualboot_ok={I.get('dualboot_ok')} private_ok={I.get('private_ok')} refusals_ok={I.get('refusals_ok')} (IR/ID/IP profiles; installed boots run the disk alone; ID Windows entry chainloads a stub bootmgfw.efi with bootmgfw/NTFS hashes unchanged)", "decided_by": "lab for install/boot mechanics; user Dell for 16GB eMMC fit, MrChromebox boot menu, and real Windows boot after alongside install"},
}
d["run"]["finished_utc"] = __import__("datetime").datetime.utcnow().isoformat() + "Z"
if d["run"].get("harness") in (None, ""):
    d["run"]["harness"] = "complete"
# Tab-Open-first key order in editions (user test order)
d["editions"] = {"tab_open": E.get("tab_open", {}), "tab_private": E.get("tab_private", {})}
json.dump(d, open(p, "w"), indent=2)
print(json.dumps(d, indent=2))
PYEOF
cat "$VERDICTS" | tee -a "$MAIN_LOG"
log "LAB_DONE mode=$MODE"
exit 0
