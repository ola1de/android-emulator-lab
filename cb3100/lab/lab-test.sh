#!/usr/bin/env bash
# cb3100 lab test driver — runs INSIDE the GitHub Actions runner (cb3100-lab.yml).
#
# Boots a Debian-based image in QEMU/KVM headless, captures Linux-side
# screenshots via the QEMU monitor screendump, waits for the Wayland kiosk +
# Waydroid (Android) to come up, captures Android-side screenshots via adb,
# then installs/launches each Samsung app and records a per-app verdict.
#
# Modes:
#   smoke — boot a stock Debian live ISO; prove the harness itself works
#           (QEMU boots, screendump produces a real frame, serial/console
#           shows a Linux boot). No Waydroid, no apps.
#   full  — boot the built cb3100 image; kiosk + Waydroid home + per-app
#           first-screen/crash verdicts.
#
# Failure policy: `set -uo pipefail`, deliberately NO `set -e`. Per-app
# failures must never kill the run. This script exits 0 whenever it produced
# evidence (shots/logs/verdicts.json), even if apps crashed; it exits 1 only
# for harness-fatal conditions (no image, QEMU cannot start at all).
#
# Base-image contract (full mode; the image builder must provide):
#   - UEFI-bootable disk image (qcow2/raw/img) or ISO; GRUB with
#     console=ttyS0,115200 so the serial log carries kernel + boot markers.
#   - Prints the marker line  CB3100_READY  to the serial console (or to
#     /dev/console) once the kiosk session is up. Absence is not fatal: the
#     harness falls back to ssh/adb reachability + screendump inspection.
#   - sshd on guest port 22, lab-only account: user "lab", password "lab",
#     passwordless sudo. LAB ONLY — ephemeral QEMU guest on a public runner,
#     never a real account, never reused anywhere else.
#   - Waydroid container adb reachable either directly (guest forwards
#     5555 -> waydroid container :5555) or discoverable via `waydroid status`
#     over ssh; the harness tries both, then an ssh tunnel as last resort.
#   - Wayland kiosk session autostarts Waydroid fullscreen at 1366x768.
#
# Environment (set by the workflow):
#   MODE              smoke|full                      (default smoke)
#   IMAGE_PATH        path to ISO/qcow2/raw image    (required)
#   IMAGE_KIND        iso|disk                        (default: by extension)
#   APP_LIST          comma-separated package names, or "default"
#   APK_DIR           dir holding <package>.apk files (default: cb3100/apks)
#   WAYDROID_OTA_SYSTEM / WAYDROID_OTA_VENDOR / SYSTEM_TYPE
#                     recorded in logs for provenance; consumed by the image
#                     build step, not by QEMU. Kept here so verdicts.json
#                     always states exactly which Android base was tested.
#   QEMU_GPU          virtio-gpu-pci|std|virtio-vga   (default virtio-gpu-pci)
#   OUT_DIR           evidence root                   (default: cb3100-out)

set -uo pipefail

MODE="${MODE:-smoke}"
IMAGE_PATH="${IMAGE_PATH:-}"
APP_LIST="${APP_LIST:-default}"
APK_DIR="${APK_DIR:-cb3100/apks}"
QEMU_GPU="${QEMU_GPU:-virtio-gpu-pci}"
OUT_DIR="${OUT_DIR:-cb3100-out}"
SHOTS="$OUT_DIR/shots"
LOGS="$OUT_DIR/logs"
mkdir -p "$SHOTS" "$LOGS"

MON_SOCK="$OUT_DIR/qemu-monitor.sock"
SERIAL_LOG="$LOGS/serial.log"
QEMU_LOG="$LOGS/qemu.log"
MAIN_LOG="$LOGS/lab-test.log"
VERDICTS="$OUT_DIR/verdicts.json"
SSH_PORT=2222
ADB_PORT=5555
SSH_USER="lab"
SSH_PASS="lab"   # lab-only guest credential, see contract above

log() { echo "[$(date -u +%H:%M:%S)] $*" | tee -a "$MAIN_LOG"; }

# ---------------------------------------------------------------------------
# Evidence bookkeeping: verdicts.json assembled by python3 at the end from a
# line-oriented scratch file (bash never hand-writes JSON).
# ---------------------------------------------------------------------------
SCRATCH="$OUT_DIR/.verdict-scratch.tsv"
: > "$SCRATCH"
record() { # key<TAB>value  (value must not contain tabs/newlines)
  printf '%s\t%s\n' "$1" "$(printf '%s' "$2" | tr '\t\n' '  ')" >> "$SCRATCH"
}
record mode "$MODE"
record image_path "$IMAGE_PATH"
record waydroid_ota_system "${WAYDROID_OTA_SYSTEM:-}"
record waydroid_ota_vendor "${WAYDROID_OTA_VENDOR:-}"
record system_type "${SYSTEM_TYPE:-}"
record qemu_gpu "$QEMU_GPU"
record started_utc "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Default Samsung app set: the S26 core set proven on the PC laptop lab,
# trimmed to user-facing apps whose first screen is meaningful in a kiosk.
# All are arm64-native-only builds; on x86_64 Waydroid they depend on ARM
# translation (libhoudini/libndk) — verdicts distinguish translation crashes
# from ordinary crashes. Override with APP_LIST.
DEFAULT_APPS="com.sec.android.app.launcher,com.sec.android.gallery3d,com.sec.android.app.myfiles,com.samsung.android.app.contacts,com.samsung.android.dialer,com.sec.android.daemonapp,com.samsung.android.honeyboard,com.samsung.android.app.sketchbook,com.samsung.android.app.moments,com.samsung.android.app.soundpicker,com.samsung.android.app.smartcapture,com.samsung.android.smartmirroring,com.samsung.android.visionintelligence,com.samsung.android.video,com.sec.android.app.magnifier,com.samsung.android.themestore,com.sec.android.app.samsungapps,com.sec.android.app.camera,com.samsung.android.dynamiclock,com.samsung.android.app.clipboardedge,com.samsung.android.privacydashboard,com.sec.android.app.soundalive,com.sec.hearingadjust,com.samsung.android.bixby.agent"
if [ "$APP_LIST" = "default" ] || [ -z "$APP_LIST" ]; then
  APP_LIST="$DEFAULT_APPS"
fi
record app_list "$APP_LIST"

# ---------------------------------------------------------------------------
# Preconditions
# ---------------------------------------------------------------------------
if [ -z "$IMAGE_PATH" ] || [ ! -f "$IMAGE_PATH" ]; then
  log "FATAL: IMAGE_PATH '$IMAGE_PATH' missing — nothing to boot"
  record harness fatal-no-image
  python3 - "$SCRATCH" "$VERDICTS" <<'PYEOF'
import json, sys
d = {}
for line in open(sys.argv[1]):
    k, _, v = line.rstrip("\n").partition("\t")
    d[k] = v
d["apps"] = []
json.dump(d, open(sys.argv[2], "w"), indent=2)
PYEOF
  exit 1
fi

case "${IMAGE_KIND:-}" in
  iso|disk) ;;
  *) case "$IMAGE_PATH" in *.iso) IMAGE_KIND=iso ;; *) IMAGE_KIND=disk ;; esac ;;
esac
record image_kind "$IMAGE_KIND"
log "mode=$MODE image=$IMAGE_PATH kind=$IMAGE_KIND gpu=$QEMU_GPU"
ls -lh "$IMAGE_PATH" | tee -a "$MAIN_LOG"
qemu-system-x86_64 --version | head -1 | tee -a "$MAIN_LOG"
ls -l /dev/kvm 2>&1 | tee -a "$MAIN_LOG" || log "WARN: /dev/kvm not visible"

# ---------------------------------------------------------------------------
# QEMU launch
# Profile mirrors the Dell Chromebook 3100: 4 GB RAM, 1366x768 display,
# x86_64. CPU: -cpu host under KVM (fastest, exposes the runner's real
# features; the guest is x86_64 either way). Fallback qemu64 if host fails.
# GPU: virtio-gpu-pci (non-GL). Rationale: it is the closest headless-safe
# path to a real virtio-gpu stack and screendump works with -display none
# (pixman rendering). virtio-gpu-gl/virgl needs an EGL host context that
# headless GH runners do not reliably provide, so the guest renders via
# llvmpipe/swiftshader — recorded in logs (ro.hardware.egl, SurfaceFlinger
# GLES line). `std` VGA is the fallback if virtio-gpu-pci fails to start.
# UEFI: OVMF pflash mirrors the device's MrChromebox UEFI Full ROM boot.
# Networking: user-mode with hostfwd 2222->22 (ssh) and 5555->5555 (adb).
# ---------------------------------------------------------------------------
OVMF_CODE=""
for c in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd /usr/share/qemu/OVMF.fd; do
  [ -f "$c" ] && OVMF_CODE="$c" && break
done
OVMF_VARS_SRC=""
for v in /usr/share/OVMF/OVMF_VARS_4M.fd /usr/share/OVMF/OVMF_VARS.fd; do
  [ -f "$v" ] && OVMF_VARS_SRC="$v" && break
done
record ovmf_code "${OVMF_CODE:-none-bios-fallback}"
log "OVMF code: ${OVMF_CODE:-none (BIOS fallback)}"

WORK_IMG=""
DRIVE_ARGS=()
if [ "$IMAGE_KIND" = "iso" ]; then
  DRIVE_ARGS=(-cdrom "$IMAGE_PATH" -boot order=d)
else
  # Boot a copy-on-write overlay so the source image is never mutated and
  # reruns start clean. qcow2 overlay over qcow2/raw backing.
  WORK_IMG="$OUT_DIR/work.qcow2"
  FMT=qcow2
  case "$IMAGE_PATH" in *.raw|*.img) FMT=raw ;; esac
  if qemu-img create -f qcow2 -b "$(readlink -f "$IMAGE_PATH")" -F "$FMT" "$WORK_IMG" >>"$MAIN_LOG" 2>&1; then
    log "overlay created: $WORK_IMG (backing $FMT)"
  else
    log "overlay failed; booting image directly (snapshot mode)"
    WORK_IMG="$IMAGE_PATH"
  fi
  DRIVE_ARGS=(-drive "file=$WORK_IMG,format=qcow2,if=virtio,snapshot=off")
  [ "$WORK_IMG" = "$IMAGE_PATH" ] && DRIVE_ARGS=(-drive "file=$WORK_IMG,format=$FMT,if=virtio,snapshot=on")
fi

start_qemu() { # $1 = gpu device, $2 = cpu model
  local gpu="$1" cpu="$2"
  local -a args=(
    -machine q35,accel=kvm
    -cpu "$cpu"
    -m 4096 -smp 4
    -display none
    -monitor "unix:$MON_SOCK,server,nowait"
    -serial "file:$SERIAL_LOG"
    -device "$gpu"
    -device virtio-net-pci,netdev=net0
    -netdev "user,id=net0,hostfwd=tcp::$SSH_PORT-:22,hostfwd=tcp::$ADB_PORT-:5555"
    -device virtio-rng-pci
    -no-reboot
  )
  if [ -n "$OVMF_CODE" ] && [ -n "$OVMF_VARS_SRC" ]; then
    cp "$OVMF_VARS_SRC" "$OUT_DIR/OVMF_VARS.fd"
    args+=(-drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
           -drive "if=pflash,format=raw,file=$OUT_DIR/OVMF_VARS.fd")
  fi
  args+=("${DRIVE_ARGS[@]}")
  log "QEMU: qemu-system-x86_64 ${args[*]}"
  qemu-system-x86_64 "${args[@]}" >"$QEMU_LOG" 2>&1 &
  QEMU_PID=$!
  sleep 5
  if kill -0 "$QEMU_PID" 2>/dev/null; then
    log "QEMU running pid=$QEMU_PID gpu=$gpu cpu=$cpu"
    record qemu_gpu_used "$gpu"
    record qemu_cpu_used "$cpu"
    return 0
  fi
  log "QEMU exited early with gpu=$gpu cpu=$cpu:"; tail -n 30 "$QEMU_LOG" | tee -a "$MAIN_LOG"
  return 1
}

QEMU_PID=""
if ! start_qemu "$QEMU_GPU" host; then
  if [ "$QEMU_GPU" != "std" ]; then
    log "retrying with std VGA"
    start_qemu std host || start_qemu std qemu64 || true
  else
    start_qemu std qemu64 || true
  fi
fi
if [ -z "${QEMU_PID:-}" ] || ! kill -0 "$QEMU_PID" 2>/dev/null; then
  log "FATAL: QEMU could not start in any profile"
  record harness fatal-qemu-start
  python3 - "$SCRATCH" "$VERDICTS" <<'PYEOF'
import json, sys
d = {}
for line in open(sys.argv[1]):
    k, _, v = line.rstrip("\n").partition("\t")
    d[k] = v
d["apps"] = []
json.dump(d, open(sys.argv[2], "w"), indent=2)
PYEOF
  exit 1
fi
record harness qemu-started

# ---------------------------------------------------------------------------
# Screenshot + probe helpers
# ---------------------------------------------------------------------------
qemu_screendump() { # $1 = shot name (no extension)
  local name="$1" ppm="$SHOTS/$1.ppm" png="$SHOTS/$1.png"
  # Human monitor over the unix socket: "screendump <file>" writes PPM.
  printf 'screendump %s\n' "$ppm" | socat - "UNIX-CONNECT:$MON_SOCK" >/dev/null 2>&1 \
    || printf 'screendump %s\n' "$ppm" | nc -U "$MON_SOCK" >/dev/null 2>&1 || true
  sleep 2
  if [ -s "$ppm" ]; then
    python3 - "$ppm" "$png" <<'PYEOF' 2>>"$MAIN_LOG"
import sys
try:
    from PIL import Image
    Image.open(sys.argv[1]).save(sys.argv[2])
except Exception as e:
    print(f"ppm->png failed: {e}")
    sys.exit(1)
PYEOF
    if [ -s "$png" ]; then
      rm -f "$ppm"
      log "qemu shot $name.png ($(stat -c%s "$png") bytes)"
    else
      log "qemu shot $name: PPM kept (conversion failed)"
    fi
  else
    log "qemu shot $name: screendump produced nothing (display not up yet?)"
  fi
}

# Non-blank check: a real frame has colour variance; a dead/black frame does
# not. Prints "variance=<n>" and returns 0 when variance exceeds threshold.
shot_variance_ok() { # $1 = png path
  python3 - "$1" <<'PYEOF'
import sys
try:
    from PIL import Image
    im = Image.open(sys.argv[1]).convert("L").resize((64, 36))
    px = list(im.getdata())
    mean = sum(px) / len(px)
    var = sum((p - mean) ** 2 for p in px) / len(px)
    print(f"variance={var:.1f} mean={mean:.1f}")
    sys.exit(0 if var > 5.0 else 1)
except Exception as e:
    print(f"variance-check failed: {e}")
    sys.exit(1)
PYEOF
}

serial_has() { grep -qi "$1" "$SERIAL_LOG" 2>/dev/null; }

ssh_guest() { # run a command in the guest over ssh (lab account)
  sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o ConnectTimeout=10 -p "$SSH_PORT" "$SSH_USER@127.0.0.1" "$@" 2>/dev/null
}
ssh_up() { ssh_guest true; }

ADB_TARGET=""
adb_shell() { adb -s "$ADB_TARGET" shell "$@" 2>/dev/null; }

adb_screencap() { # $1 = shot name
  local png="$SHOTS/$1.png"
  adb -s "$ADB_TARGET" exec-out screencap -p > "$png" 2>/dev/null || true
  if [ -s "$png" ]; then
    log "adb shot $1.png ($(stat -c%s "$png") bytes)"
    return 0
  fi
  log "adb shot $1 failed; falling back to QEMU screendump"
  qemu_screendump "$1-qemu-fallback"
  return 1
}

# ---------------------------------------------------------------------------
# Boot phase — GRUB/boot screenshot, then wait for Linux markers
# ---------------------------------------------------------------------------
log "boot phase: waiting for first frame"
sleep 15
qemu_screendump 00-grub-boot
sleep 20
qemu_screendump 00b-boot-progress

BOOT_OK=0
BOOT_EVIDENCE=""
# Up to ~8 minutes for the Linux side: serial markers, ssh, or a non-blank
# frame that keeps changing. Serial is authoritative when present.
for i in $(seq 1 48); do
  if ! kill -0 "$QEMU_PID" 2>/dev/null; then
    log "QEMU died during boot"; BOOT_EVIDENCE="qemu-died"; break
  fi
  if serial_has "CB3100_READY"; then BOOT_OK=1; BOOT_EVIDENCE="serial:CB3100_READY"; break; fi
  if serial_has "Linux version"; then BOOT_EVIDENCE="serial:linux-version"; fi
  if [ "$MODE" = "full" ] && ssh_up; then BOOT_OK=1; BOOT_EVIDENCE="ssh-up"; break; fi
  if [ "$MODE" = "smoke" ] && [ -f "$SHOTS/00b-boot-progress.png" ]; then
    if OUT=$(shot_variance_ok "$SHOTS/00b-boot-progress.png"); then
      log "smoke frame check: $OUT"
      BOOT_OK=1; BOOT_EVIDENCE="frame-nonblank"; break
    fi
  fi
  sleep 10
  if [ $((i % 6)) -eq 0 ]; then qemu_screendump "00c-boot-wait-$i"; fi
done
log "boot result: ok=$BOOT_OK evidence=$BOOT_EVIDENCE"
record boot_ok "$BOOT_OK"
record boot_evidence "$BOOT_EVIDENCE"
tail -n 100 "$SERIAL_LOG" > "$LOGS/serial-tail.txt" 2>/dev/null || true

qemu_screendump 01-linux-kiosk
if [ -f "$SHOTS/01-linux-kiosk.png" ]; then
  V=$(shot_variance_ok "$SHOTS/01-linux-kiosk.png" || true)
  log "kiosk frame: $V"; record kiosk_frame "$V"
fi

# ---------------------------------------------------------------------------
# Smoke mode ends here: harness proven if QEMU booted Linux to a real frame.
# ---------------------------------------------------------------------------
if [ "$MODE" = "smoke" ]; then
  sleep 20
  qemu_screendump 02-smoke-desktop
  SMOKE_PASS=0
  [ "$BOOT_OK" = "1" ] && kill -0 "$QEMU_PID" 2>/dev/null && SMOKE_PASS=1
  record smoke_pass "$SMOKE_PASS"
  record harness smoke-complete
  log "SMOKE_DONE pass=$SMOKE_PASS"
  printf 'quit\n' | socat - "UNIX-CONNECT:$MON_SOCK" >/dev/null 2>&1 || kill "$QEMU_PID" 2>/dev/null || true
  sleep 3; kill -9 "$QEMU_PID" 2>/dev/null || true
  python3 - "$SCRATCH" "$VERDICTS" <<'PYEOF'
import json, sys
d = {}
for line in open(sys.argv[1]):
    k, _, v = line.rstrip("\n").partition("\t")
    d[k] = v
d["apps"] = []
json.dump(d, open(sys.argv[2], "w"), indent=2)
print(json.dumps(d, indent=2))
PYEOF
  cat "$VERDICTS" | tee -a "$MAIN_LOG"
  exit 0
fi

# ---------------------------------------------------------------------------
# Full mode: Linux-side inventory over ssh (best effort, never fatal)
# ---------------------------------------------------------------------------
if ssh_up; then
  log "ssh up; collecting Linux inventory"
  {
    echo "== uname =="; ssh_guest uname -a
    echo "== os-release =="; ssh_guest cat /etc/os-release
    echo "== waydroid status =="; ssh_guest waydroid status
    echo "== waydroid version =="; ssh_guest waydroid --version
    echo "== binder =="; ssh_guest ls -l /dev/binder /dev/binderfs 2>&1
    echo "== session =="; ssh_guest 'echo $XDG_SESSION_TYPE; ps aux | grep -iE "waydroid|cage|weston|sway|kiosk" | grep -v grep'
    echo "== gl =="; ssh_guest 'glxinfo -B 2>/dev/null || eglinfo 2>/dev/null || echo no-glxinfo'
    echo "== dmesg tail =="; ssh_guest 'dmesg | tail -50'
  } > "$LOGS/linux-inventory.txt" 2>&1 || true
else
  log "WARN: ssh not reachable; Linux inventory skipped (adb path still tried)"
fi

# ---------------------------------------------------------------------------
# Waydroid adb bring-up: direct forward, then ssh-discovered IP, then tunnel
# ---------------------------------------------------------------------------
WAYDROID_OK=0
for i in $(seq 1 60); do
  adb connect "127.0.0.1:$ADB_PORT" >>"$MAIN_LOG" 2>&1 || true
  if adb -s "127.0.0.1:$ADB_PORT" shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then
    ADB_TARGET="127.0.0.1:$ADB_PORT"; WAYDROID_OK=1; break
  fi
  if ssh_up; then
    WIP=$(ssh_guest 'waydroid status 2>/dev/null | grep -i "IP address" | awk "{print \$NF}"' | tr -d '\r')
    if [ -n "${WIP:-}" ]; then
      log "waydroid IP via ssh: $WIP; opening tunnel 5556"
      sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -fN -L "5556:$WIP:5555" -p "$SSH_PORT" "$SSH_USER@127.0.0.1" 2>/dev/null || true
      sleep 2
      adb connect "127.0.0.1:5556" >>"$MAIN_LOG" 2>&1 || true
      if adb -s "127.0.0.1:5556" shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then
        ADB_TARGET="127.0.0.1:5556"; WAYDROID_OK=1; break
      fi
    fi
  fi
  sleep 10
done
log "waydroid adb: ok=$WAYDROID_OK target=${ADB_TARGET:-none}"
record waydroid_ok "$WAYDROID_OK"
record adb_target "${ADB_TARGET:-none}"

if [ "$WAYDROID_OK" != "1" ]; then
  log "Waydroid never came up; capturing final state and finishing"
  qemu_screendump 02-waydroid-failed
  record harness full-waydroid-failed
  python3 - "$SCRATCH" "$VERDICTS" <<'PYEOF'
import json, sys
d = {}
for line in open(sys.argv[1]):
    k, _, v = line.rstrip("\n").partition("\t")
    d[k] = v
d["apps"] = []
json.dump(d, open(sys.argv[2], "w"), indent=2)
print(json.dumps(d, indent=2))
PYEOF
  printf 'quit\n' | socat - "UNIX-CONNECT:$MON_SOCK" >/dev/null 2>&1 || kill "$QEMU_PID" 2>/dev/null || true
  exit 0
fi

# Android identity + translation/renderer provenance (the ARM-on-x86 story
# lives here: native bridge, abilist, EGL renderer).
{
  echo "== getprop (selected) =="
  for p in ro.build.version.release ro.build.version.sdk ro.build.fingerprint \
           ro.product.model ro.product.cpu.abi ro.product.cpu.abilist \
           ro.product.cpu.abilist32 ro.product.cpu.abilist64 \
           ro.dalvik.vm.native.bridge ro.enable.native.bridge.exec \
           ro.hardware.egl ro.opengles.version; do
    echo "$p=$(adb_shell getprop $p | tr -d '\r')"
  done
  echo "== waydroid prop (native bridge) =="
  ssh_guest 'waydroid prop get ro.dalvik.vm.native.bridge' 2>/dev/null || echo "(ssh unavailable)"
  echo "== SurfaceFlinger GLES =="
  adb_shell dumpsys SurfaceFlinger 2>/dev/null | grep -iE "GLES|OpenGL|renderer" | head -5
  echo "== features =="
  adb_shell pm list features 2>/dev/null | head -40
} > "$LOGS/android-identity.txt" 2>&1 || true
cat "$LOGS/android-identity.txt" | tee -a "$MAIN_LOG"
NATIVE_BRIDGE=$(adb_shell getprop ro.dalvik.vm.native.bridge | tr -d '\r')
record native_bridge "${NATIVE_BRIDGE:-empty}"
record abilist "$(adb_shell getprop ro.product.cpu.abilist | tr -d '\r')"

# Provisioning so first-run wizards don't block app first-screens.
adb_shell settings put secure user_setup_complete 1 >/dev/null 2>&1 || true
adb_shell settings put global device_provisioned 1 >/dev/null 2>&1 || true
adb_shell input keyevent 3 >/dev/null 2>&1 || true
sleep 5
adb_screencap 02-waydroid-home || true
qemu_screendump 02b-kiosk-with-waydroid

# ---------------------------------------------------------------------------
# Per-app verdicts
# Verdict taxonomy:
#   runs               installed (or preinstalled), launched, process alive,
#                      no FATAL EXCEPTION in logcat window
#   crash-native       launched then died with ARM-translation/native-lib
#                      evidence (UnsatisfiedLinkError, libhoudini, libndk,
#                      "native bridge", "not a 64-bit" style lines)
#   crash-other        launched then died / FATAL EXCEPTION without native
#                      evidence (framework, permission, resource, etc.)
#   install-fail       APK present but install rejected (SDK/ABI/signature…)
#   apk-missing        no APK found for the package (not preinstalled either)
#   no-launcher        installed but no LAUNCHER activity to start
#   launch-timeout     start issued, process never appeared, no crash lines
# Install path: try `waydroid app install` over ssh first (20260717 ATV
# builds claim the integration is fixed with waydroid >= 1.6.3), fall back
# to `adb install`. The method that succeeded is recorded per app.
# ---------------------------------------------------------------------------
APPS_JSON="$OUT_DIR/.apps.tsv"
: > "$APPS_JSON"
NATIVE_RE='UnsatisfiedLinkError|libhoudini|libndk|native.bridge|NativeBridge|houdini|ndk_translation|dlopen failed|not a 64-bit|wrong ELF class|library.*not found'

install_app() { # $1=pkg $2=apk-path ; echoes method on success
  local pkg="$1" apk="$2"
  if ssh_up; then
    log "  trying waydroid app install for $pkg"
    if ssh_guest "cp /dev/null /tmp/.probe" >/dev/null 2>&1; then
      # Copy APK into guest, then waydroid app install. Timeout-bounded.
      if sshpass -p "$SSH_PASS" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
           -P "$SSH_PORT" "$apk" "$SSH_USER@127.0.0.1:/tmp/$pkg.apk" >>"$MAIN_LOG" 2>&1; then
        if timeout 180 sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no \
             -o UserKnownHostsFile=/dev/null -p "$SSH_PORT" "$SSH_USER@127.0.0.1" \
             "waydroid app install /tmp/$pkg.apk" >>"$MAIN_LOG" 2>&1; then
          if adb_shell pm path "$pkg" | grep -q package:; then echo "waydroid-app-install"; return 0; fi
        fi
        log "  waydroid app install did not land $pkg; falling back to adb install"
      fi
    fi
  fi
  if timeout 300 adb -s "$ADB_TARGET" install -r -g "$apk" >>"$MAIN_LOG" 2>&1; then
    echo "adb-install"; return 0
  fi
  return 1
}

idx=10
IFS=',' read -ra PKGS <<< "$APP_LIST"
for pkg in "${PKGS[@]}"; do
  pkg=$(printf '%s' "$pkg" | tr -d ' \r')
  [ -z "$pkg" ] && continue
  num=$(printf %02d "$idx"); idx=$((idx + 1))
  log "APP $pkg"
  verdict=""; method="none"; detail=""

  PREINSTALLED=0
  adb_shell pm path "$pkg" | grep -q package: && PREINSTALLED=1
  APK=""
  for cand in "$APK_DIR/$pkg.apk" "$APK_DIR/$pkg/$pkg.apk" "cb3100/apks/$pkg.apk"; do
    [ -f "$cand" ] && APK="$cand" && break
  done
  [ -z "$APK" ] && APK=$(find "$APK_DIR" -maxdepth 3 -name "$pkg.apk" 2>/dev/null | head -1)

  if [ "$PREINSTALLED" = "1" ]; then
    method="preinstalled"; log "  preinstalled"
  elif [ -n "$APK" ]; then
    if M=$(install_app "$pkg" "$APK"); then
      method="$M"; log "  installed via $M"
    else
      verdict="install-fail"
      detail=$(grep -iE "Failure|INSTALL_FAILED|error" "$MAIN_LOG" | tail -3 | tr '\n' ' ')
      log "  install FAILED"
    fi
  else
    verdict="apk-missing"; log "  no APK found under $APK_DIR"
  fi

  if [ -z "$verdict" ]; then
    # Resolve a launcher activity; monkey is the fallback starter.
    LAUNCH=$(adb_shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$pkg" | tail -1 | tr -d '\r')
    adb_shell am force-stop "$pkg" >/dev/null 2>&1 || true
    adb -s "$ADB_TARGET" logcat -c >/dev/null 2>&1 || true
    if [ -n "$LAUNCH" ] && printf '%s' "$LAUNCH" | grep -q '/'; then
      adb_shell am start -n "$LAUNCH" >>"$MAIN_LOG" 2>&1 || true
      log "  launched $LAUNCH"
    else
      adb_shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >>"$MAIN_LOG" 2>&1 || true
      log "  launched via monkey (no resolved LAUNCHER activity)"
    fi
    sleep 8
    PID=$(adb_shell pidof "$pkg" | tr -d '\r')
    adb -s "$ADB_TARGET" logcat -d > "$LOGS/$num-$pkg.logcat.txt" 2>/dev/null || true
    FATAL=$(grep -c "FATAL EXCEPTION" "$LOGS/$num-$pkg.logcat.txt" 2>/dev/null || true)
    NATIVE=$(grep -ciE "$NATIVE_RE" "$LOGS/$num-$pkg.logcat.txt" 2>/dev/null || true)
    adb_screencap "$num-$pkg" || true
    if [ -n "${PID:-}" ] && [ "${FATAL:-0}" = "0" ]; then
      verdict="runs"; detail="pid=$PID"
    elif [ -n "${PID:-}" ]; then
      verdict="crash-other"; detail="pid=$PID fatal=$FATAL (process alive but fatal logged)"
    elif [ "${NATIVE:-0}" != "0" ]; then
      verdict="crash-native"
      detail=$(grep -iE "$NATIVE_RE" "$LOGS/$num-$pkg.logcat.txt" | head -2 | tr '\n' ' ' | cut -c1-300)
    elif [ "${FATAL:-0}" != "0" ]; then
      verdict="crash-other"
      detail=$(grep -A2 "FATAL EXCEPTION" "$LOGS/$num-$pkg.logcat.txt" | head -3 | tr '\n' ' ' | cut -c1-300)
    elif [ -z "$LAUNCH" ] || ! printf '%s' "$LAUNCH" | grep -q '/'; then
      # Distinguish "nothing to launch" from "launched, silently vanished":
      # if monkey also found no launcher it logs "No activities found".
      if grep -qi "No activities found" "$MAIN_LOG"; then verdict="no-launcher"
      else verdict="launch-timeout"; fi
      detail="pid=none fatal=0 native=0"
    else
      verdict="launch-timeout"; detail="pid=none fatal=0 native=0"
    fi
    log "  verdict=$verdict method=$method $detail"
    adb_shell input keyevent 3 >/dev/null 2>&1 || true
    sleep 2
  fi

  printf '%s\t%s\t%s\t%s\t%s\n' "$pkg" "$verdict" "$method" "$num-$pkg.png" "$detail" >> "$APPS_JSON"
done

# Final state: home again + full logcat dump for post-mortem.
adb_shell input keyevent 3 >/dev/null 2>&1 || true
sleep 3
adb_screencap 90-final-home || true
adb -s "$ADB_TARGET" logcat -d -b main,system,crash -v threadtime > "$LOGS/logcat-full.txt" 2>/dev/null || true
record harness full-complete
record finished_utc "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

python3 - "$SCRATCH" "$APPS_JSON" "$VERDICTS" <<'PYEOF'
import json, sys
d = {}
for line in open(sys.argv[1]):
    k, _, v = line.rstrip("\n").partition("\t")
    d[k] = v
apps = []
for line in open(sys.argv[2]):
    parts = line.rstrip("\n").split("\t")
    while len(parts) < 5:
        parts.append("")
    apps.append({"package": parts[0], "verdict": parts[1],
                 "install_method": parts[2], "screenshot": parts[3],
                 "detail": parts[4]})
d["apps"] = apps
counts = {}
for a in apps:
    counts[a["verdict"]] = counts.get(a["verdict"], 0) + 1
d["verdict_counts"] = counts
json.dump(d, open(sys.argv[3], "w"), indent=2)
print(json.dumps(d, indent=2))
PYEOF
cat "$VERDICTS" | tee -a "$MAIN_LOG"

printf 'quit\n' | socat - "UNIX-CONNECT:$MON_SOCK" >/dev/null 2>&1 || kill "$QEMU_PID" 2>/dev/null || true
sleep 3; kill -9 "$QEMU_PID" 2>/dev/null || true
log "LAB_DONE mode=$MODE"
exit 0
