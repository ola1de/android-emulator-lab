#!/usr/bin/env bash
# build-image.sh — Dell Chromebook 3100 (Fleex) S26 live image builder.
#
# Route B: Debian 13 (trixie) live system -> greetd -> cage -> Waydroid
# (WayDroid-ATV Android 16 QPR2 VANILLA, pinned) fullscreen, labwc fallback.
#
# Where it runs:
#   * GitHub Actions ubuntu runner (docker available): re-execs itself in a
#     privileged debian:13 container, then runs live-build.
#   * Any Debian 13 host with live-build installed: runs directly.
#   * Anywhere else: use --check for static validation (no build).
#
# Usage:
#   ./build-image.sh --check          # static validation only (this VM OK)
#   ./build-image.sh                  # full build -> out/s26-universal-*.iso
#   ANDROID_TRACK=a15 ./build-image.sh   # Android 15 fallback track
#   FLEEX_ONLY=1 ./build-image.sh        # Fleex-firmware subset (internal fit)
#   LAB_MODE=1 OUTPUT=lab ./build-image.sh   # lab image (never for users)
#
# Env vars:
#   S26_ASSET_BUNDLE      Extracted S26 bundle dir (placement.json + apks/
#                         + framework/ + permissions/ + media/). Copied
#                         READ-ONLY into the image and staged into the
#                         Waydroid overlay at build time.
#   S26_ASSET_BUNDLE_URL  Bundle .zip URL (alternative to the local dir).
#   S26_ASSET_BUNDLE_SHA256  Required sha256 when the URL form is used.
#   S26_ASSETS_DIR   Legacy media-only dir (kept for compatibility).
#   ANDROID_TRACK    a16-qpr2 (default) | a15
#   WAYDROID_TYPE    VANILLA (default) | GAPPS
#   FLEEX_ONLY       1 = drop universal firmware (16 GB internal-fit variant)
#   LAB_MODE         1 = lab contract image (lab user, sshd, CB3100_READY)
#   OUTPUT           user (default) | lab. LAB_MODE=1 with OUTPUT=user is
#                    refused: a lab image must never ship as a user image.
#   OUT_DIR          output dir (default: ./out)
#   WORK_DIR         scratch dir (default: ./work)
#   WAYDROID_INIT_AT_BUILD  1 (default) init in chroot; 0 = first-boot init
#
# WayDroid-ATV asks users not to mirror their builds: this script downloads
# the pinned zips from their SourceForge URLs at build time and verifies
# sha256. The resulting ISO embeds the extracted images for offline use on
# the owner's own hardware — do not publicly redistribute it.
set -euo pipefail

# --------------------------------------------------------------------------
# Pinned inputs (verified live 19 Dec 2026)
# --------------------------------------------------------------------------
DEBIAN_SUITE="trixie"
WAYDROID_PKG_VERSION="1.6.3+ds-3~bpo13+1"   # trixie-backports

# Primary track: WayDroid-ATV LineageOS 23.2 / Android 16 QPR2 (SDK 36)
A16_SYSTEM_FILE="lineage-23.2-20260717-VANILLA-waydroid_x86_64-system.zip"
A16_SYSTEM_URL="https://sourceforge.net/projects/waydroid-atv/files/images/system/waydroid_x86_64/lineage-23.2-20260717-VANILLA-waydroid_x86_64-system.zip/download"
A16_SYSTEM_SHA256="152e0f5c01cf10cc4c7ec93723c286308a06cb1334e6eeb4a4039cb345f97ae4"
A16_SYSTEM_SIZE="1103813388"
A16_GAPPS_FILE="lineage-23.2-20260717-GAPPS-waydroid_x86_64-system.zip"
A16_GAPPS_URL="https://sourceforge.net/projects/waydroid-atv/files/images/system/waydroid_x86_64/lineage-23.2-20260717-GAPPS-waydroid_x86_64-system.zip/download"
A16_GAPPS_SHA256=""   # resolved from OTA JSON at build time (see fetch step)
A16_VENDOR_FILE="lineage-23.2-20260717-MAINLINE-waydroid_x86_64-vendor.zip"
A16_VENDOR_URL="https://sourceforge.net/projects/waydroid-atv/files/images/vendor/waydroid_x86_64/lineage-23.2-20260717-MAINLINE-waydroid_x86_64-vendor.zip/download"
A16_VENDOR_SHA256="28dfbd0e423dff6d5c7d2e34e15011fbaf4865da769d9923b84656d87e9f4d3c"
A16_VENDOR_SIZE="210854104"
A16_SYSTEM_OTA="https://waydroid-atv.github.io/ota/a16-qpr2/system"
A16_VENDOR_OTA="https://waydroid-atv.github.io/ota/a16-qpr2/vendor"
A16_SYSTEM_JSON="https://waydroid-atv.github.io/ota/a16-qpr2/system/lineage/waydroid_x86_64/VANILLA.json"

# Fallback track: Android 15 (LineageOS 22.2, SDK 35) — manual zip only,
# no OTA channel exists. Resolved via GitHub releases API at build time and
# locked into the manifest; expect broken `waydroid app install` (adb only)
# and poorer ARM translation. Only use if an S26 APK fails on SDK 36.
A15_RELEASES_API="https://api.github.com/repos/WayDroid-ATV/waydroid-builds/releases"
A15_ASSET_PATTERN="lineage-22.2-*-UNOFFICIAL-waydroid_x86_64.zip"

# ChromeOS UCM overlay (vendored statically; commit recorded in manifest,
# pin UCM_COMMIT after first successful lab audio test).
UCM_REPO="https://github.com/WeirdTreeThing/alsa-ucm-conf-cros"
UCM_BRANCH="standalone"
UCM_COMMIT="${UCM_COMMIT:-}"        # empty = resolve branch HEAD, record it
UCM_PROFILE="sof-glkda7219max"

# Chromebook keyboard hwdb (pinned by recording resolved commit).
HWDB_REPO="https://github.com/tobias-nichols/chromebook-keyboard-hwdb"
HWDB_FILE="hwdb.d/61-keyboard-chromebook.hwdb"

ANDROID_TRACK="${ANDROID_TRACK:-a16-qpr2}"
WAYDROID_TYPE="${WAYDROID_TYPE:-VANILLA}"
WAYDROID_INIT_AT_BUILD="${WAYDROID_INIT_AT_BUILD:-1}"
FLEEX_ONLY="${FLEEX_ONLY:-0}"
LAB_MODE="${LAB_MODE:-0}"
OUTPUT="${OUTPUT:-user}"
S26_ASSET_BUNDLE="${S26_ASSET_BUNDLE:-}"
S26_ASSET_BUNDLE_URL="${S26_ASSET_BUNDLE_URL:-}"
S26_ASSET_BUNDLE_SHA256="${S26_ASSET_BUNDLE_SHA256:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${SCRIPT_DIR}/config"
UNIVERSAL_DIR="$(cd "${SCRIPT_DIR}/../universal" 2>/dev/null && pwd || echo "${SCRIPT_DIR}/../universal")"
OUT_DIR="${OUT_DIR:-${SCRIPT_DIR}/out}"
WORK_DIR="${WORK_DIR:-${SCRIPT_DIR}/work}"
S26_ASSETS_DIR="${S26_ASSETS_DIR:-${SCRIPT_DIR}/assets}"
if [ "$LAB_MODE" = "1" ]; then
    ISO_NAME="s26-lab-${ANDROID_TRACK}-$(date +%Y%m%d).iso"
elif [ "$FLEEX_ONLY" = "1" ]; then
    ISO_NAME="s26-fleex-${ANDROID_TRACK}-$(date +%Y%m%d).iso"
else
    ISO_NAME="s26-universal-${ANDROID_TRACK}-$(date +%Y%m%d).iso"
fi

log()  { printf '[s26-build] %s\n' "$*"; }
die()  { printf '[s26-build] ERROR: %s\n' "$*" >&2; exit 1; }

# --------------------------------------------------------------------------
# --check: static validation, no network, no root, works on this VM
# --------------------------------------------------------------------------
check_mode() {
    local fail=0
    log "static check (no build)"

    bash -n "${BASH_SOURCE[0]}" && log "bash syntax OK" || { log "bash syntax FAIL"; fail=1; }
    if command -v shellcheck >/dev/null 2>&1; then
        shellcheck -S warning "${BASH_SOURCE[0]}" && log "shellcheck OK" || { log "shellcheck warnings (non-fatal)"; }
    else
        log "shellcheck not installed (skipped)"
    fi

    # LAB_MODE / OUTPUT guard: a lab image must never be a user image.
    case "$OUTPUT" in user|lab) log "OUTPUT OK: $OUTPUT";; *) log "bad OUTPUT=$OUTPUT"; fail=1;; esac
    if [ "$LAB_MODE" = "1" ] && [ "$OUTPUT" != "lab" ]; then
        log "REFUSING: LAB_MODE=1 requires OUTPUT=lab"; fail=1
    fi
    if [ "$OUTPUT" = "lab" ] && [ "$LAB_MODE" != "1" ]; then
        log "REFUSING: OUTPUT=lab requires LAB_MODE=1"; fail=1
    fi
    [ "$LAB_MODE" = "1" ] && log "LAB_MODE image: $ISO_NAME" || log "user image: $ISO_NAME"
    [ "$FLEEX_ONLY" = "1" ] && log "FLEEX_ONLY=1: universal firmware dropped (internal-fit variant)"

    # Required config files
    local required=(
        "etc/greetd/config.toml"
        "etc/wireplumber/wireplumber.conf.d/51-s26-headroom.conf"
        "etc/pipewire/pipewire.conf.d/51-s26-octopus.conf"
        "etc/modprobe.d/s26-audio.conf"
        "etc/modules-load.d/s26-cros.conf"
        "etc/udev/rules.d/99-s26-cros.rules"
        "etc/udev/hwdb.d/61-keyboard-chromebook.hwdb"
        "etc/systemd/system/s26-sof-runtime-pm.service"
        "etc/systemd/system/s26-firstboot.service"
        "etc/systemd/system/s26-probe.service"
        "etc/systemd/system/s26-lab-ready.service"
        "etc/systemd/journald.conf.d/s26-volatile.conf"
        "etc/systemd/zram-generator.conf"
        "etc/initramfs-tools/conf.d/s26-generic.conf"
        "etc/tmpfiles.d/s26-cache.conf"
        "etc/skel/.config/labwc/rc.xml"
        "etc/default/s26"
        "usr/local/bin/s26-kiosk"
        "usr/local/bin/s26-session"
        "usr/local/bin/s26-fallback"
        "usr/local/bin/s26-firstboot"
        "usr/local/bin/s26-provision"
        "usr/local/bin/s26-probe"
        "usr/local/bin/s26-stage-overlay"
        "usr/local/bin/s26-lab-ready"
        "usr/local/bin/s26-lab-luks-setup"
        "usr/local/bin/s26-mount-windows-ro"
        "usr/local/bin/s26-sof-runtime-pm"
        "usr/share/s26/s26.props"
        "usr/share/s26/notes/safe-graphics.txt"
        "usr/share/s26/notes/slow-stick.txt"
        "usr/share/s26/notes/dual-os.txt"
        "boot/grub/grub.cfg"
    )
    for f in "${required[@]}"; do
        if [ -f "${CONFIG_DIR}/${f}" ]; then log "config OK: ${f}"; else log "config MISSING: ${f}"; fail=1; fi
    done

    # Shell scripts in config must parse (python scripts via py_compile)
    for s in "${CONFIG_DIR}"/usr/local/bin/*; do
        [ -f "$s" ] || continue
        if head -1 "$s" | grep -q python3; then
            python3 -c 'import py_compile,sys; py_compile.compile(sys.argv[1], cfile="/tmp/s26-check.pyc", doraise=True)' "$s" && log "py syntax OK: $(basename "$s")" || { log "py syntax FAIL: $s"; fail=1; }
        else
            sh -n "$s" && log "sh syntax OK: $(basename "$s")" || { log "sh syntax FAIL: $s"; fail=1; }
        fi
    done

    # Universal helpers must parse too
    for s in "${UNIVERSAL_DIR}"/*.sh; do
        [ -f "$s" ] || continue
        bash -n "$s" && log "bash syntax OK: universal/$(basename "$s")" || { log "bash syntax FAIL: $s"; fail=1; }
    done

    # GRUB contract: lab needs serial console; LUKS entries must carry the
    # encryption parameter; no-persistence must not unlock anything.
    grep -q 'console=ttyS0,115200' "${CONFIG_DIR}/boot/grub/grub.cfg" && log "grub serial console OK" || { log "grub serial console MISSING"; fail=1; }
    grep -q 'persistence-encryption=luks' "${CONFIG_DIR}/boot/grub/grub.cfg" && log "grub LUKS entry OK" || { log "grub LUKS entry MISSING"; fail=1; }
    grep -q 'persistence-label=s26open' "${CONFIG_DIR}/boot/grub/grub.cfg" && log "grub Open entry OK" || { log "grub Open entry MISSING"; fail=1; }
    grep -q 'persistence-label=s26priv' "${CONFIG_DIR}/boot/grub/grub.cfg" && log "grub Private entry OK" || { log "grub Private entry MISSING"; fail=1; }
    grep -q 'psi=1' "${CONFIG_DIR}/boot/grub/grub.cfg" && log "grub psi=1 OK" || { log "grub psi=1 MISSING"; fail=1; }

    # Bundle validation (when supplied): placement.json must parse and
    # every P/S apk must exist; staging dry-run must succeed.
    if [ -n "$S26_ASSET_BUNDLE" ]; then
        if [ -d "$S26_ASSET_BUNDLE" ]; then
            python3 "${CONFIG_DIR}/usr/local/bin/s26-stage-overlay" --bundle "$S26_ASSET_BUNDLE" --check >/dev/null \
                && log "bundle placement OK: $S26_ASSET_BUNDLE" || { log "bundle placement FAIL"; fail=1; }
        else
            log "S26_ASSET_BUNDLE not a directory: $S26_ASSET_BUNDLE"; fail=1
        fi
    elif [ -n "$S26_ASSET_BUNDLE_URL" ]; then
        [ "${#S26_ASSET_BUNDLE_SHA256}" -eq 64 ] && log "bundle URL + sha256 OK" || { log "S26_ASSET_BUNDLE_URL requires 64-char S26_ASSET_BUNDLE_SHA256"; fail=1; }
    else
        log "no S26 bundle supplied (image will ship without S26 apps; lab/coordinator supplies it)"
    fi

    # Pinned values sanity
    [ "${#A16_SYSTEM_SHA256}" -eq 64 ] || { log "A16 system sha256 malformed"; fail=1; }
    [ "${#A16_VENDOR_SHA256}" -eq 64 ] || { log "A16 vendor sha256 malformed"; fail=1; }
    case "$ANDROID_TRACK" in a16-qpr2|a15) log "track OK: $ANDROID_TRACK";; *) log "bad ANDROID_TRACK=$ANDROID_TRACK"; fail=1;; esac
    case "$WAYDROID_TYPE" in VANILLA|GAPPS) log "type OK: $WAYDROID_TYPE";; *) log "bad WAYDROID_TYPE=$WAYDROID_TYPE"; fail=1;; esac

    # Assets dir is optional but must be readable if set explicitly
    if [ -d "$S26_ASSETS_DIR" ]; then log "assets dir OK: $S26_ASSETS_DIR ($(find "$S26_ASSETS_DIR" -type f | wc -l) files)"
    else log "assets dir absent ($S26_ASSETS_DIR) — image will ship without S26 media"; fi

    # Never write into the laptop tree
    case "$OUT_DIR$WORK_DIR$S26_ASSETS_DIR" in
        *"/s26-port/laptop"*) log "REFUSING: path points into laptop/ tree"; fail=1;;
    esac

    [ "$fail" -eq 0 ] && log "CHECK PASSED" || die "CHECK FAILED"
}

# --------------------------------------------------------------------------
# Host preparation: re-exec in debian:13 container when not on Debian
# --------------------------------------------------------------------------
in_debian() { [ -f /etc/debian_version ] && grep -qi debian /etc/os-release 2>/dev/null; }

prepare_host() {
    if [ "${S26_IN_CONTAINER:-0}" = "1" ]; then return 0; fi
    if in_debian && command -v lb >/dev/null 2>&1; then return 0; fi
    if command -v docker >/dev/null 2>&1; then
        log "re-executing in debian:13 container (live-build needs Debian)"
        exec docker run --rm --privileged \
            -e S26_IN_CONTAINER=1 \
            -e ANDROID_TRACK -e WAYDROID_TYPE -e WAYDROID_INIT_AT_BUILD \
            -e FLEEX_ONLY -e LAB_MODE -e OUTPUT \
            -e S26_ASSET_BUNDLE_URL -e S26_ASSET_BUNDLE_SHA256 \
            -e UCM_COMMIT \
            -v "${SCRIPT_DIR}:/build" -v "${SCRIPT_DIR}/../universal:/universal" -w /build \
            debian:13 bash ./build-image.sh "$@"
    fi
    die "Need Debian 13 + live-build, or docker. On a GH runner docker is present; locally use --check."
}

install_build_deps() {
    log "installing build dependencies"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq live-build curl ca-certificates unzip jq git \
        xorriso isolinux syslinux-common grub-efi-amd64-bin grub-pc-bin \
        mtools dosfstools squashfs-tools zstd python3 >/dev/null
}

# --------------------------------------------------------------------------
# Fetch + verify Android images (from WayDroid-ATV SourceForge, no mirror)
# --------------------------------------------------------------------------
fetch_verified() {  # url sha256 outfile [expected_size]
    local url="$1" sha="$2" out="$3" size="${4:-}"
    if [ -f "$out" ] && [ -n "$sha" ] && echo "${sha}  ${out}" | sha256sum -c - >/dev/null 2>&1; then
        log "cached OK: $(basename "$out")"; return 0
    fi
    log "downloading $(basename "$out")"
    curl -fL --retry 3 -o "${out}.part" "$url"
    mv "${out}.part" "$out"
    if [ -n "$size" ]; then
        local got; got=$(stat -c%s "$out")
        [ "$got" = "$size" ] || die "size mismatch for $out: got $got want $size"
    fi
    if [ -n "$sha" ]; then
        echo "${sha}  ${out}" | sha256sum -c - || die "sha256 mismatch for $out"
    else
        log "no pinned sha256 for $(basename "$out"); recording actual: $(sha256sum "$out" | awk '{print $1}')"
    fi
}

resolve_gapps_sha() {
    # GAPPS sha is not pinned above; resolve from the OTA JSON (same source
    # of truth as the download URL) and record it in the manifest.
    curl -fsSL "$A16_SYSTEM_JSON" >/dev/null 2>&1 || true
    local json="https://waydroid-atv.github.io/ota/a16-qpr2/system/lineage/waydroid_x86_64/GAPPS.json"
    A16_GAPPS_SHA256=$(curl -fsSL "$json" | jq -r '.response[] | select(.filename=="'"$A16_GAPPS_FILE"'") | .id')
    [ -n "$A16_GAPPS_SHA256" ] && [ "$A16_GAPPS_SHA256" != "null" ] || die "could not resolve GAPPS sha256 from OTA JSON"
    log "resolved GAPPS sha256 from OTA JSON: $A16_GAPPS_SHA256"
}

fetch_android_images() {
    local dl="${WORK_DIR}/downloads"; mkdir -p "$dl"
    case "$ANDROID_TRACK" in
        a16-qpr2)
            if [ "$WAYDROID_TYPE" = "GAPPS" ]; then
                resolve_gapps_sha
                fetch_verified "$A16_GAPPS_URL" "$A16_GAPPS_SHA256" "${dl}/${A16_GAPPS_FILE}"
                SYSTEM_ZIP="${dl}/${A16_GAPPS_FILE}"
            else
                fetch_verified "$A16_SYSTEM_URL" "$A16_SYSTEM_SHA256" "${dl}/${A16_SYSTEM_FILE}" "$A16_SYSTEM_SIZE"
                SYSTEM_ZIP="${dl}/${A16_SYSTEM_FILE}"
            fi
            fetch_verified "$A16_VENDOR_URL" "$A16_VENDOR_SHA256" "${dl}/${A16_VENDOR_FILE}" "$A16_VENDOR_SIZE"
            VENDOR_ZIP="${dl}/${A16_VENDOR_FILE}"
            SYSTEM_OTA="$A16_SYSTEM_OTA"; VENDOR_OTA="$A16_VENDOR_OTA"
            ;;
        a15)
            log "resolving Android 15 asset from GitHub releases (no OTA channel exists)"
            local asset_url
            asset_url=$(curl -fsSL "$A15_RELEASES_API" | jq -r '[.[].assets[] | select(.name | test("^lineage-22\\.2-.*-UNOFFICIAL-waydroid_x86_64\\.zip$"))][0].browser_download_url')
            [ -n "$asset_url" ] && [ "$asset_url" != "null" ] || die "A15 asset not found via releases API"
            log "A15 asset: $asset_url"
            fetch_verified "$asset_url" "" "${dl}/a15-system.zip"
            SYSTEM_ZIP="${dl}/a15-system.zip"; VENDOR_ZIP=""  # single zip holds both imgs
            SYSTEM_OTA=""; VENDOR_OTA=""
            ;;
        *) die "unknown ANDROID_TRACK=$ANDROID_TRACK" ;;
    esac
}

# --------------------------------------------------------------------------
# Vendor UCM + hwdb (static, recorded commits)
# --------------------------------------------------------------------------
fetch_ucm() {
    local dir="${WORK_DIR}/alsa-ucm-conf-cros"
    if [ ! -d "$dir/.git" ]; then
        git clone --depth 1 -b "$UCM_BRANCH" "$UCM_REPO" "$dir"
    fi
    if [ -n "$UCM_COMMIT" ]; then
        git -C "$dir" fetch --depth 1 origin "$UCM_COMMIT" && git -C "$dir" checkout "$UCM_COMMIT"
    fi
    UCM_RESOLVED=$(git -C "$dir" rev-parse HEAD)
    log "UCM commit: $UCM_RESOLVED"
    [ -d "${dir}/ucm2" ] || die "UCM repo layout unexpected (no ucm2/)"
}

fetch_hwdb() {
    local dir="${WORK_DIR}/chromebook-keyboard-hwdb"
    if [ ! -d "$dir/.git" ]; then git clone --depth 1 "$HWDB_REPO" "$dir"; fi
    HWDB_RESOLVED=$(git -C "$dir" rev-parse HEAD)
    log "hwdb commit: $HWDB_RESOLVED"
    [ -f "${dir}/${HWDB_FILE}" ] || log "upstream hwdb file not found; keeping vendored fallback"
}

# --------------------------------------------------------------------------
# S26 asset bundle (placement.json + apks/ + framework/ + permissions/ +
# media/). Supplied by the coordinator as a local dir or a zip URL with
# a pinned sha256. The bundle is copied into the image and staged into
# the Waydroid overlay at build time (before first container start).
# --------------------------------------------------------------------------
fetch_bundle() {
    BUNDLE_DIR=""
    BUNDLE_SHA256="none"
    if [ -n "$S26_ASSET_BUNDLE_URL" ]; then
        [ "${#S26_ASSET_BUNDLE_SHA256}" -eq 64 ] || die "S26_ASSET_BUNDLE_URL requires S26_ASSET_BUNDLE_SHA256"
        local zip="${WORK_DIR}/downloads/s26-bundle.zip"
        mkdir -p "${WORK_DIR}/downloads"
        fetch_verified "$S26_ASSET_BUNDLE_URL" "$S26_ASSET_BUNDLE_SHA256" "$zip"
        BUNDLE_DIR="${WORK_DIR}/s26-bundle"
        rm -rf "$BUNDLE_DIR"; mkdir -p "$BUNDLE_DIR"
        unzip -o -q "$zip" -d "$BUNDLE_DIR"
        # Tolerate a single top-level folder inside the zip.
        if [ ! -f "${BUNDLE_DIR}/placement.json" ]; then
            local inner
            inner=$(find "$BUNDLE_DIR" -maxdepth 2 -name placement.json | head -1)
            [ -n "$inner" ] && BUNDLE_DIR="$(dirname "$inner")"
        fi
        BUNDLE_SHA256="$S26_ASSET_BUNDLE_SHA256"
    elif [ -n "$S26_ASSET_BUNDLE" ]; then
        [ -d "$S26_ASSET_BUNDLE" ] || die "S26_ASSET_BUNDLE is not a directory: $S26_ASSET_BUNDLE"
        BUNDLE_DIR="$S26_ASSET_BUNDLE"
        BUNDLE_SHA256=$(cd "$BUNDLE_DIR" && find . -type f | sort | xargs sha256sum | sha256sum | awk '{print $1}')
    else
        log "no S26 bundle supplied; image ships without S26 apps (coordinator/lab supplies it)"
        return 0
    fi
    [ -f "${BUNDLE_DIR}/placement.json" ] || die "bundle has no placement.json: $BUNDLE_DIR"
    python3 "${CONFIG_DIR}/usr/local/bin/s26-stage-overlay" --bundle "$BUNDLE_DIR" --check \
        || die "bundle placement check failed"
    log "bundle OK: $BUNDLE_DIR (sha256 $BUNDLE_SHA256)"
}

# --------------------------------------------------------------------------
# live-build tree
# --------------------------------------------------------------------------
setup_live_build() {
    local lb="${WORK_DIR}/live-build"
    rm -rf "$lb"; mkdir -p "$lb"
    cd "$lb"

    lb config noauto \
        --architectures amd64 \
        --binary-images iso-hybrid \
        --distribution "$DEBIAN_SUITE" \
        --archive-areas "main contrib non-free non-free-firmware" \
        --debian-installer none \
        --bootloaders "grub-efi grub-pc" \
        --uefi-secure-boot enable \
        --iso-volume "S26LIVE" \
        --iso-application "S26 Universal Live" \
        --memtest none \
        --bootappend-live "boot=live persistence persistence-encryption=luks persistence-label=s26priv persistence-media=removable-usb components username=s26 hostname=s26-universal psi=1 console=tty0 console=ttyS0,115200 s26.session=kiosk s26.version=private" \
        --apt-indices false \
        --cache-packages true

    # Removable-media Secure Boot: shim-signed (Microsoft-signed shim)
    # becomes EFI/BOOT/BOOTX64.EFI on the ESP, with Debian-signed GRUB
    # alongside. live-build's --uefi-secure-boot wires this where its
    # version supports it; the binary package list guarantees the signed
    # binaries are present either way, and hook 070 verifies the layout.
    cat > config/package-lists/s26-boot.list.binary <<'EOF'
shim-signed
grub-efi-amd64-signed
grub-efi-amd64-bin
EOF

    # Backports for waydroid 1.6.3 (pinned below).
    cat > config/archives/trixie-backports.list.chroot <<'EOF'
deb http://deb.debian.org/debian trixie-backports main contrib non-free non-free-firmware
EOF
    cat > config/archives/s26-pins.pref.chroot <<EOF
Package: waydroid
Pin: version ${WAYDROID_PKG_VERSION}
Pin-Priority: 1001

Package: waydroid
Pin: release n=trixie-backports
Pin-Priority: 990
EOF

    # Package lists ------------------------------------------------------
    cat > config/package-lists/s26-base.list.chroot <<'EOF'
linux-image-amd64
firmware-linux-free
firmware-iwlwifi
firmware-sof-signed
firmware-misc-nonfree
intel-microcode
live-boot
live-config
systemd
dbus
udev
kmod
locales
console-setup
sudo
ca-certificates
curl
nano
htop
evtest
usbutils
pciutils
systemd-zram-generator
cryptsetup
cryptsetup-initramfs
exfatprogs
ntfs-3g
jq
python3
upower
acpi
EOF
    # Universal firmware set (dropped under FLEEX_ONLY=1, which is kept
    # only as a size-reduction variant now that the internal-install
    # target is retired; see DESIGN.md section 10.6). firmware-linux-
    # nonfree is a metapackage over this set; the explicit list keeps
    # the size auditable. nouveau is the in-kernel driver + Mesa
    # llvmpipe path (no xserver-xorg-video-nouveau under Wayland).
    if [ "$FLEEX_ONLY" != "1" ]; then
        cat > config/package-lists/s26-firmware-universal.list.chroot <<'EOF'
firmware-amd-graphics
firmware-atheros
firmware-realtek
firmware-brcm80211
firmware-linux-nonfree
amd64-microcode
EOF
    else
        log "FLEEX_ONLY=1: universal firmware set skipped"
    fi
    if [ "$LAB_MODE" = "1" ]; then
        cat > config/package-lists/s26-lab.list.chroot <<'EOF'
openssh-server
socat
EOF
    fi
    cat > config/package-lists/s26-graphics.list.chroot <<'EOF'
libgl1-mesa-dri
libegl-mesa0
libgbm1
mesa-vulkan-drivers
libva2
intel-media-va-driver
vainfo
seatd
libseat1
cage
labwc
greetd
foot
xwayland
wl-clipboard
brightnessctl
wlr-randr
swaybg
fonts-dejavu-core
EOF
    cat > config/package-lists/s26-audio-net.list.chroot <<'EOF'
pipewire
pipewire-pulse
pipewire-alsa
wireplumber
alsa-utils
alsa-ucm-conf
network-manager
wpasupplicant
iw
bluez
openssh-client
EOF
    cat > config/package-lists/s26-waydroid.list.chroot <<'EOF'
dkms
linux-headers-amd64
build-essential
mokutil
openssl
git
waydroid
lxc
python3-gbinder
python3-trio
nftables
iptables
dnsmasq-base
android-tools-adb
keyd
EOF

    # Config overlay (mirrors target paths) ------------------------------
    mkdir -p config/includes.chroot
    cp -a "${CONFIG_DIR}/etc" config/includes.chroot/
    cp -a "${CONFIG_DIR}/usr" config/includes.chroot/
    chmod +x config/includes.chroot/usr/local/bin/s26-*
    chmod +x config/includes.chroot/etc/skel/.config/labwc/autostart 2>/dev/null || true
    mkdir -p config/includes.binary/boot/grub
    cp -a "${CONFIG_DIR}/boot/grub/grub.cfg" config/includes.binary/boot/grub/grub.cfg

    # Upstream hwdb replaces vendored fallback when available.
    if [ -f "${WORK_DIR}/chromebook-keyboard-hwdb/${HWDB_FILE}" ]; then
        cp "${WORK_DIR}/chromebook-keyboard-hwdb/${HWDB_FILE}" \
           config/includes.chroot/etc/udev/hwdb.d/61-keyboard-chromebook.hwdb
    fi

    # Android images -> pre-seed for offline init.
    mkdir -p config/includes.chroot/etc/waydroid-extra/images
    local imgdir="config/includes.chroot/etc/waydroid-extra/images"
    log "extracting Android images"
    unzip -o -q "$SYSTEM_ZIP" -d "${WORK_DIR}/img-system"
    find "${WORK_DIR}/img-system" -name 'system.img' -exec cp {} "${imgdir}/system.img" \;
    if [ -n "${VENDOR_ZIP:-}" ]; then
        unzip -o -q "$VENDOR_ZIP" -d "${WORK_DIR}/img-vendor"
        find "${WORK_DIR}/img-vendor" -name 'vendor.img' -exec cp {} "${imgdir}/vendor.img" \;
    else
        find "${WORK_DIR}/img-system" -name 'vendor.img' -exec cp {} "${imgdir}/vendor.img" \;
    fi
    [ -f "${imgdir}/system.img" ] && [ -f "${imgdir}/vendor.img" ] || die "system.img/vendor.img extraction failed"

    # S26 asset bundle (read-only copy; never writes back to source).
    # The bundle lands at /usr/share/s26/bundle for runtime provisioning,
    # and is staged into the Waydroid overlay NOW so P/S apps, framework
    # jars, permission XMLs and media exist before first container start.
    mkdir -p config/includes.chroot/usr/share/s26/bundle
    mkdir -p config/includes.chroot/var/lib/waydroid/overlay
    mkdir -p config/includes.chroot/var/lib/s26
    if [ -n "${BUNDLE_DIR:-}" ]; then
        log "copying S26 bundle from $BUNDLE_DIR (read-only)"
        cp -a "${BUNDLE_DIR}/." config/includes.chroot/usr/share/s26/bundle/
        log "staging Waydroid overlay from bundle placement.json"
        python3 "${CONFIG_DIR}/usr/local/bin/s26-stage-overlay" \
            --bundle "$BUNDLE_DIR" \
            --overlay config/includes.chroot/var/lib/waydroid/overlay \
            || die "overlay staging failed"
    else
        log "no S26 bundle; shipping without S26 apps"
    fi
    # Legacy media-only assets dir (kept for compatibility).
    if [ -d "$S26_ASSETS_DIR" ]; then
        mkdir -p config/includes.chroot/usr/share/s26/assets
        cp -a "${S26_ASSETS_DIR}/." config/includes.chroot/usr/share/s26/assets/
    fi

    # UCM overlay: copy the cros ucm2 tree, then keep Debian's alsa-ucm-conf
    # as base (cros files override via conf.d for our card).
    local ucm_src="${WORK_DIR}/alsa-ucm-conf-cros"
    mkdir -p config/includes.chroot/usr/share/alsa/ucm2/conf.d
    if [ -d "${ucm_src}/ucm2" ]; then
        cp -a "${ucm_src}/ucm2/." config/includes.chroot/usr/share/alsa/ucm2/
    fi
    if [ -d "${ucm_src}/overrides" ]; then
        cp -a "${ucm_src}/overrides/." config/includes.chroot/usr/share/alsa/ucm2/conf.d/ 2>/dev/null || true
    fi

    # Chroot hooks ---------------------------------------------------------
    mkdir -p config/hooks/live
    cat > config/hooks/live/010-s26-user.hook.chroot <<'EOF'
#!/bin/sh
set -e
# Live user s26 (live-config also creates it; ensure groups + sudo).
id s26 >/dev/null 2>&1 || useradd -m -s /bin/bash s26
for g in video audio input render seat plugdev netdev bluetooth; do
    getent group "$g" >/dev/null && usermod -aG "$g" s26 || true
done
echo "s26 ALL=(ALL) NOPASSWD: /usr/bin/systemctl start waydroid-container.service, /usr/bin/waydroid, /usr/local/bin/s26-stage-overlay" > /etc/sudoers.d/s26
chmod 440 /etc/sudoers.d/s26
# Seed labwc config for the live user.
mkdir -p /home/s26/.config/labwc
cp -a /etc/skel/.config/labwc/. /home/s26/.config/labwc/ 2>/dev/null || true
chown -R s26:s26 /home/s26
EOF

    cat > config/hooks/live/020-s26-services.hook.chroot <<'EOF'
#!/bin/sh
set -e
systemctl enable greetd.service
systemctl enable waydroid-container.service || true
systemctl enable s26-sof-runtime-pm.service
systemctl enable s26-firstboot.service
systemctl enable s26-probe.service
mkdir -p /etc/systemd/system/multi-user.target.wants
ln -sf /etc/systemd/system/mnt-s26\\x2dshared.automount /etc/systemd/system/multi-user.target.wants/mnt-s26\\x2dshared.automount || true
systemctl enable NetworkManager.service
systemctl enable bluetooth.service || true
systemctl set-default graphical.target || systemctl set-default multi-user.target
# zram: systemd-zram-generator reads /etc/systemd/zram-generator.conf
# (zram-only swap; no swap file/partition is ever created on the stick).
# RTC: S26 always treats the hardware clock as UTC (standard Linux).
# Dual-OS Windows PCs need RealTimeIsUniversal=1 on the Windows side
# (DUALOS-WINDOWS-PREP.ps1) or Windows clock may shift; S26 itself never
# writes local time to the RTC.
printf '0.0 0 0.0\n0\nUTC\n' > /etc/adjtime
timedatectl set-local-rtc 0 2>/dev/null || true
# Generic initramfs (MODULES=most via conf.d) + cryptsetup support for
# LUKS persistence unlock in the initramfs (live-boot requirement).
update-initramfs -u -k all || true
lsinitramfs /boot/initrd.img-* 2>/dev/null | grep -q cryptsetup || \
    echo "WARNING: cryptsetup not found in initramfs listing (lab must verify LUKS unlock)"
# Lid: suspend (lab may flip to ignore if Fleex resume is broken).
mkdir -p /etc/systemd/logind.conf.d
printf '[Login]\nHandleLidSwitch=suspend\nHandlePowerKey=poweroff\n' > /etc/systemd/logind.conf.d/s26.conf
# Sleep hook: re-assert SOF runtime-PM after resume.
mkdir -p /usr/lib/systemd/system-sleep
cat > /usr/lib/systemd/system-sleep/s26-sof <<'EOS'
#!/bin/sh
case "$1" in post) /usr/local/bin/s26-sof-runtime-pm || true;; esac
EOS
chmod +x /usr/lib/systemd/system-sleep/s26-sof
# Rebuild hwdb.
systemd-hwdb update || true
EOF

    cat > config/hooks/live/030-s26-audio.hook.chroot <<'EOF'
#!/bin/sh
set -e
# UCM Syntax compatibility: downgrade Syntax 7 -> 6 only if alsa-lib is old.
ALSA_VER=$(dpkg-query -W -f='${Version}' libasound2t64 2>/dev/null || dpkg-query -W -f='${Version}' libasound2 2>/dev/null || echo "0")
case "$ALSA_VER" in
    1.2.1[0-1]*|1.2.[0-9]*)
        echo "alsa-lib $ALSA_VER: downgrading UCM Syntax 7 -> 6"
        find /usr/share/alsa/ucm2 -type f -exec sed -i 's/Syntax 7/Syntax 6/g' {} + || true
        ;;
    *) echo "alsa-lib $ALSA_VER accepts Syntax 7; leaving UCM as-is" ;;
esac
# Conservative speaker state (MAX98357A has no limiter): init then cap.
alsactl init 2>/dev/null || true
amixer -c sofglkda7219max sset Speaker 60% unmute 2>/dev/null || true
alsactl store 2>/dev/null || true
EOF

    cat > config/hooks/live/040-s26-waydroid.hook.chroot <<EOF
#!/bin/sh
set -e
# Kernel capability assertions — fail the build rather than ship a
# Waydroid that can never start.
CFG=\$(ls /boot/config-* | sort -V | tail -1)
echo "checking \$CFG"
grep -i ANDROID "\$CFG" || true
grep -Eq '^CONFIG_ANDROID_BINDER_IPC=[ym]' "\$CFG" || { echo "binder missing"; exit 1; }
grep -Eq '^CONFIG_PSI=y' "\$CFG" || { echo "PSI missing"; exit 1; }
KVER=\$(ls /lib/modules | sort -V | tail -1)
if grep -Eq '^CONFIG_ANDROID_BINDERFS=[ym]' "\$CFG"; then
    echo "binderfs: in-tree kernel support"
    echo "binderfs=in-tree" > /usr/share/s26/binder-path.txt
else
    echo "binderfs: NOT in Debian kernel config; building choff binder_linux DKMS (includes binderfs)"
    git clone --depth 1 https://github.com/choff/anbox-modules /tmp/anbox-modules
    AM_SHA=\$(git -C /tmp/anbox-modules rev-parse HEAD)
    AM_VER=\$(grep -m1 '^PACKAGE_VERSION=' /tmp/anbox-modules/dkms.conf | cut -d= -f2 | tr -d '"')
    echo "anbox-modules commit=\$AM_SHA version=\$AM_VER"
    cp -a /tmp/anbox-modules "/usr/src/anbox-modules-\$AM_VER"
    dkms add -m anbox-modules -v "\$AM_VER" -k "\$KVER"
    dkms build -m anbox-modules -v "\$AM_VER" -k "\$KVER"
    dkms install -m anbox-modules -v "\$AM_VER" -k "\$KVER" --force
    MOD=\$(find "/lib/modules/\$KVER" -name 'binder_linux.ko*' | head -1)
    [ -n "\$MOD" ] || { echo "DKMS binder_linux module not found"; exit 1; }
    # Sign module with a build-time MOK key (Secure Boot PCs enroll the cert
    # via mokutil; Fleex MrChromebox runs with Secure Boot off). Private key
    # is discarded with the build container; only the cert ships.
    openssl req -new -x509 -newkey rsa:2048 -keyout /tmp/s26-mok.key -outform DER -out /usr/share/s26/s26-mok.der -nodes -days 36500 -subj "/CN=S26 Universal USB module signing/" 2>/dev/null
    SIGN=\$(ls /usr/src/linux-headers-\$KVER/scripts/sign-file /usr/lib/linux-kbuild-*/scripts/sign-file 2>/dev/null | head -1)
    if [ -n "\$SIGN" ]; then "\$SIGN" sha256 /tmp/s26-mok.key /usr/share/s26/s26-mok.der "\$MOD" && echo "module signed (MOK cert shipped)"; fi
    rm -f /tmp/s26-mok.key
    depmod -a "\$KVER"
    printf 'binderfs=dkms-choff\nanbox_modules_commit=%s\nanbox_modules_version=%s\n' "\$AM_SHA" "\$AM_VER" > /usr/share/s26/binder-path.txt
fi
mkdir -p /etc/modules-load.d
echo binder_linux > /etc/modules-load.d/s26-binder.conf
# Waydroid version assertion.
waydroid --version | grep -q "1.6.3" || { echo "waydroid != 1.6.3: \$(waydroid --version)"; exit 1; }
if [ "${WAYDROID_INIT_AT_BUILD}" = "1" ]; then
    echo "initialising Waydroid in chroot (offline, pre-seeded images)"
    waydroid init -f -r lineage -s "${WAYDROID_TYPE}" -c "${SYSTEM_OTA}" -v "${VENDOR_OTA}" || \
        echo "chroot init failed; first-boot init will handle it"
    [ -f /var/lib/waydroid/waydroid.cfg ] && echo "waydroid.cfg present" || echo "waydroid.cfg absent (first-boot init)"
fi
EOF

    cat > config/hooks/live/050-s26-manifest.hook.chroot <<EOF
#!/bin/sh
set -e
mkdir -p /usr/share/s26
{
  echo "build_date=\$(date -Is)"
  echo "debian_suite=${DEBIAN_SUITE}"
  echo "kernel=\$(ls /lib/modules | sort -V | tail -1)"
  echo "waydroid_pkg=${WAYDROID_PKG_VERSION}"
  echo "android_track=${ANDROID_TRACK}"
  echo "waydroid_type=${WAYDROID_TYPE}"
  echo "system_zip=$(basename "${SYSTEM_ZIP}")"
  echo "system_sha256=$(sha256sum "${SYSTEM_ZIP}" | awk '{print $1}')"
  echo "vendor_zip=$(basename "${VENDOR_ZIP:-bundled}")"
  echo "ucm_commit=${UCM_RESOLVED:-unknown}"
  echo "hwdb_commit=${HWDB_RESOLVED:-vendored}"
  echo "arm_translation=bundled-waydroid-atv (verify: waydroid shell getprop ro.dalvik.vm.native.bridge)"
  echo "image_flavour=$([ "${LAB_MODE}" = "1" ] && echo lab || echo user)"
  echo "fleex_only=${FLEEX_ONLY}"
  echo "universal_firmware=$([ "${FLEEX_ONLY}" = "1" ] && echo dropped || echo included)"
  echo "bundle_sha256=${BUNDLE_SHA256:-none}"
  echo "persistence_default=luks2 (plain is a stick-setup alternative)"
  echo "dual_os=windows-internal-untouched; s26-usb-only"
  echo "note=WayDroid-ATV builds downloaded at build time from SourceForge; do not redistribute this ISO publicly."
} > /usr/share/s26/build-manifest.txt
EOF

    # LAB_MODE hook: lab contract (lab/lab, passwordless sudo, sshd,
    # CB3100_READY service, test-LUKS provisioning helper). The hook file
    # is only written for LAB_MODE builds, and build-image.sh refuses
    # LAB_MODE=1 with OUTPUT=user, so none of this can reach a user ISO.
    if [ "$LAB_MODE" = "1" ]; then
        cat > config/hooks/live/060-s26-lab.hook.chroot <<'EOF'
#!/bin/sh
set -e
echo "LAB_MODE image: creating lab account (ephemeral QEMU guest only)"
id lab >/dev/null 2>&1 || useradd -m -s /bin/bash lab
echo "lab:lab" | chpasswd
echo "lab ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/lab
chmod 440 /etc/sudoers.d/lab
touch /etc/s26-lab-mode
systemctl enable ssh.service || systemctl enable sshd.service || true
systemctl enable s26-lab-ready.service
# Lab test LUKS: s26-lab-luks-setup creates an ephemeral test persistence
# volume with the documented lab-only passphrase. It is never the user's
# passphrase and exists only inside the throwaway lab guest.
cat > /usr/share/s26/lab-luks-note.txt <<'EON'
LAB ONLY. Test LUKS passphrase: lab-test-only
Provision with: sudo s26-lab-luks-setup /dev/<test-partition>
This passphrase is public, ephemeral, and must never be used on a real stick.
EON
EOF
        chmod +x config/hooks/live/060-s26-lab.hook.chroot
    fi

    # Binary-stage check: removable ESP must carry shim as BOOTX64.EFI
    # with signed GRUB alongside (Secure Boot path). Warn loudly in the
    # build log if live-build's layout differs; lab boot proof decides.
    mkdir -p config/hooks/normal
    cat > config/hooks/normal/070-s26-shim-check.hook.binary <<'EOF'
#!/bin/sh
set -e
ESP="binary/boot/grub/efi.img"
echo "[s26-shim-check] listing EFI payloads in binary tree:"
find binary -iname '*.efi' 2>/dev/null | head -20 || true
if find binary -iname 'BOOTX64.EFI' 2>/dev/null | grep -q .; then
    echo "[s26-shim-check] BOOTX64.EFI present (verify it is shim-signed in lab)"
else
    echo "[s26-shim-check] WARNING: no BOOTX64.EFI found; check --uefi-secure-boot support of this live-build version"
fi
EOF
    chmod +x config/hooks/normal/070-s26-shim-check.hook.binary
    chmod +x config/hooks/live/*.hook.chroot
}

# --------------------------------------------------------------------------
# Build + outputs
# --------------------------------------------------------------------------
run_build() {
    if [ "$LAB_MODE" = "1" ] && [ "$OUTPUT" != "lab" ]; then
        die "LAB_MODE=1 requires OUTPUT=lab (refusing to build a lab image as a user image)"
    fi
    if [ "$OUTPUT" = "lab" ] && [ "$LAB_MODE" != "1" ]; then
        die "OUTPUT=lab requires LAB_MODE=1"
    fi
    mkdir -p "$WORK_DIR" "$OUT_DIR"
    install_build_deps
    fetch_android_images
    fetch_ucm
    fetch_hwdb
    fetch_bundle
    setup_live_build
    log "running live-build (this takes a while)"
    ( cd "${WORK_DIR}/live-build" && lb build )
    local iso
    iso=$(ls "${WORK_DIR}"/live-build/*.hybrid.iso "${WORK_DIR}"/live-build/*.iso 2>/dev/null | head -1)
    [ -n "$iso" ] && [ -f "$iso" ] || die "ISO not produced"
    cp "$iso" "${OUT_DIR}/${ISO_NAME}"
    ( cd "$OUT_DIR" && sha256sum "$ISO_NAME" > "${ISO_NAME}.sha256" )
    log "ISO: ${OUT_DIR}/${ISO_NAME}"
    log "sha256: $(cat "${OUT_DIR}/${ISO_NAME}.sha256")"
    write_persistence_helper
    log "DONE. Write with: sudo dd if=${OUT_DIR}/${ISO_NAME} of=/dev/sdX bs=4M status=progress conv=fsync"
}

write_persistence_helper() {
    # Stick setup + backup helpers live in build/universal/ (single
    # source); the build copies them next to the ISO for the user pack.
    local copied=0
    for h in make-stick.sh s26-persistence-backup.sh; do
        if [ -f "${UNIVERSAL_DIR}/${h}" ]; then
            cp "${UNIVERSAL_DIR}/${h}" "${OUT_DIR}/${h}"
            chmod +x "${OUT_DIR}/${h}"
            log "helper: ${OUT_DIR}/${h}"
            copied=1
        else
            log "WARNING: ${UNIVERSAL_DIR}/${h} missing; helper not shipped"
        fi
    done
    [ "$copied" = "1" ] || log "WARNING: no stick helpers shipped"
}

# --------------------------------------------------------------------------
main() {
    case "${1:-}" in
        --check) check_mode; exit 0 ;;
        --help|-h)
            sed -n '2,40p' "${BASH_SOURCE[0]}"; exit 0 ;;
    esac
    prepare_host "$@"
    run_build
}
main "$@"
