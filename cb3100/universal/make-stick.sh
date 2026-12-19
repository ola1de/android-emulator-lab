#!/usr/bin/env bash
# make-stick.sh — finish setting up the S26 Universal USB stick AFTER the
# ISO has been written to it (dd / Rufus / balenaEtcher).
#
# What it does, on the stick only — two S26 versions, fully separate:
#   1. S26 Private: LUKS2-encrypted data partition (AES-XTS, argon2id
#      tuned for ~2-3 s unlock on Celeron-class CPUs), ext4 labelled
#      `persistence` inside, passphrase at boot. You set the passphrase
#      yourself in this terminal; it is never logged, never written to
#      disk, and never sent anywhere. A generated recovery passphrase is
#      added as a second LUKS key slot, shown ONCE for offline storage
#      (paper, or your phone / password manager), and BOTH passphrases
#      are verified to unlock before setup will finish. Forgotten
#      passphrase + lost recovery = Private data gone. No reset exists.
#   2. S26 Open: plain data partition (ext4, label `s26open`), no
#      password — anyone holding the stick can read it. Separate apps,
#      accounts and files from Private; nothing is shared automatically.
#   3. Shared exFAT partition (label S26-SHARED): the only bridge
#      between Private, Open and Windows. NOT encrypted, NOT private —
#      any computer can read it. Private data belongs in Private only.
# Default split: Private 28 GB / Open 20 GB / Shared 8 GB.
#
# Safety (dual-OS rule): Windows on the internal drive is never touched.
# This script refuses internal/non-removable devices, refuses the disk
# hosting the running system, requires the S26LIVE ISO label, requires
# an explicit device argument, and asks you to type the device name to
# confirm. GRUB lives only on the stick (removable BOOTX64.EFI path).
#
# Usage:
#   sudo ./make-stick.sh /dev/sdX [--iso s26-universal-....iso]
#                                 [--private-gb 28] [--open-gb 20]
#                                 [--shared-gb 8]
set -euo pipefail

DEV=""
ISO=""
PRIVATE_GB=28
OPEN_GB=20
SHARED_GB=8
while [ $# -gt 0 ]; do
    case "$1" in
        --iso) ISO="$2"; shift 2 ;;
        --private-gb) PRIVATE_GB="$2"; shift 2 ;;
        --open-gb) OPEN_GB="$2"; shift 2 ;;
        --shared-gb) SHARED_GB="$2"; shift 2 ;;
        --help|-h) sed -n '2,45p' "$0"; exit 0 ;;
        /dev/*) DEV="$1"; shift ;;
        *) echo "unknown argument: $1"; exit 1 ;;
    esac
done
[ -n "$DEV" ] || { echo "usage: sudo ./make-stick.sh /dev/sdX [--iso file.iso] [--private-gb 28] [--open-gb 20] [--shared-gb 8]"; exit 1; }
[ "$(id -u)" = "0" ] || { echo "run with sudo"; exit 1; }
[ -b "$DEV" ] || { echo "$DEV is not a block device"; exit 1; }
for v in "$PRIVATE_GB" "$OPEN_GB" "$SHARED_GB"; do
    case "$v" in ''|*[!0-9]*) echo "sizes must be whole GB numbers"; exit 1;; esac
done
[ "$PRIVATE_GB" -ge 8 ] || { echo "--private-gb must be at least 8"; exit 1; }
[ "$OPEN_GB" -ge 8 ] || { echo "--open-gb must be at least 8"; exit 1; }
if [ "$SHARED_GB" != "0" ] && { [ "$SHARED_GB" -lt 4 ] || [ "$SHARED_GB" -gt 16 ]; }; then
    echo "--shared-gb must be 0 or 4-16"; exit 1
fi

# --- Safety gates -----------------------------------------------------------
BASE=$(basename "$DEV")
RM=$(cat "/sys/block/${BASE}/removable" 2>/dev/null || echo "?")
TRAN=$(lsblk -dnpo TRAN "$DEV" 2>/dev/null | tr -d ' ' || echo "?")
if [ "$RM" != "1" ] && [ "$TRAN" != "usb" ]; then
    echo "Refusing: $DEV is not a removable USB device (removable=$RM transport=$TRAN)."
    echo "S26 setup only ever writes to the USB stick. Internal disks are never touched."
    exit 1
fi
ROOTSRC=$(findmnt -n -o SOURCE / 2>/dev/null || true)
case "$ROOTSRC" in
    "$DEV"*) echo "Refusing: $DEV hosts the running system ($ROOTSRC)"; exit 1 ;;
esac
if ! blkid "$DEV" 2>/dev/null | grep -q 'LABEL="S26LIVE"'; then
    # Hybrid ISO: label may sit on partition 1 rather than the whole disk.
    if ! lsblk -lnpo NAME "$DEV" | tail -n +2 | xargs -r blkid 2>/dev/null | grep -q 'S26LIVE'; then
        echo "Refusing: $DEV does not look like the S26 stick (no S26LIVE label)."
        echo "Write the S26 ISO to the stick first, then run this script."
        exit 1
    fi
fi

echo "=== S26 stick setup ==="
lsblk -o NAME,SIZE,TYPE,LABEL,TRAN,RM "$DEV"
echo
echo "S26 Private (LUKS, passphrase at boot): ${PRIVATE_GB} GB"
echo "S26 Open (no password, readable by anyone with the stick): ${OPEN_GB} GB"
echo "Shared exFAT bridge (NOT private; Windows-visible): ${SHARED_GB} GB"
echo "Private and Open share nothing. The shared area is the only bridge."
echo
printf 'Type the device name (%s) to confirm this is the S26 stick: ' "$DEV"
read -r CONFIRM
[ "$CONFIRM" = "$DEV" ] || { echo "confirmation mismatch; nothing changed"; exit 1; }

# --- Partition layout ---------------------------------------------------------
# Keep the ISO partitions; add Private + Open + Shared in the free space.
# Any leftover space beyond the three sizes goes to Private.
DISK_MB=$(lsblk -bdnpo SIZE "$DEV" | awk '{print int($1/1048576)}')
END_MB=$((DISK_MB - 2))
START_MB=$(parted -sm "$DEV" unit MiB print free 2>/dev/null | awk -F: '$5=="free" {print int($2)}' | tail -1)
[ -n "${START_MB:-}" ] && [ "$START_MB" -gt 0 ] || { echo "no free space found on $DEV"; exit 1; }
FREE_MB=$((END_MB - START_MB))
NEED_MB=$(((PRIVATE_GB + OPEN_GB + SHARED_GB) * 1024))
[ "$FREE_MB" -ge "$NEED_MB" ] || { echo "not enough free space: have ${FREE_MB}MiB, need ${NEED_MB}MiB"; exit 1; }
PRIVATE_MB=$((FREE_MB - (OPEN_GB + SHARED_GB) * 1024))
OPEN_END=$((START_MB + PRIVATE_MB + OPEN_GB * 1024))
PRIV_END=$((START_MB + PRIVATE_MB))

echo "Creating Private partition ${START_MB}MiB-${PRIV_END}MiB"
parted -s "$DEV" mkpart primary ext4 "${START_MB}MiB" "${PRIV_END}MiB"
echo "Creating Open partition ${PRIV_END}MiB-${OPEN_END}MiB"
parted -s "$DEV" mkpart primary ext4 "${PRIV_END}MiB" "${OPEN_END}MiB"
if [ "$SHARED_GB" != "0" ]; then
    echo "Creating Shared partition ${OPEN_END}MiB-${END_MB}MiB"
    parted -s "$DEV" mkpart primary fat32 "${OPEN_END}MiB" "${END_MB}MiB"
fi
partprobe "$DEV" || true
sleep 2

mapfile -t PARTS < <(lsblk -lnpo NAME "$DEV" | tail -n +2)
SHARED_PART=""
if [ "$SHARED_GB" != "0" ]; then
    SHARED_PART="${PARTS[-1]}"
    OPEN_PART="${PARTS[-2]}"
    PERS_PART="${PARTS[-3]}"
else
    OPEN_PART="${PARTS[-1]}"
    PERS_PART="${PARTS[-2]}"
fi
[ -n "$PERS_PART" ] && [ "$PERS_PART" != "$DEV" ] || { echo "partition creation failed"; exit 1; }

write_persistence_conf() {
    # Tailored persistence: only these survive reboot. Caches, logs and
    # apt state are deliberately NOT persisted (flash wear + speed).
    cat > "$1/persistence.conf" <<'EOF'
# S26 tailored persistence (live-boot persistence.conf syntax:
# DIR [bind|union|link][,source=PATH]). Deliberately NOT persisted:
# /var/log (journal is volatile), /var/cache, /tmp, ~/.cache (tmpfs).
/home union
/var/lib/waydroid union
/var/lib/s26 bind
/var/lib/bluetooth bind
/etc/NetworkManager/system-connections bind
EOF
}

MNT=$(mktemp -d)
cleanup() {
    mountpoint -q "$MNT" && umount "$MNT" || true
    cryptsetup close s26-persistence 2>/dev/null || true
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

# --- S26 Private (LUKS2) ------------------------------------------------------
    cat <<'EOG'

--- Set your S26 Private passphrase ---
Choose a passphrase you can type on any PC keyboard: letters and numbers
in a phrase work best (some symbols move between keyboard layouts).
Use at least 12 characters. You will type it at every Private boot.
Forgotten passphrase + lost recovery passphrase = your Private data is
gone. There is no reset and nobody can recover it for you.
EOG
    # cryptsetup prompts interactively; this script never sees the passphrase.
    cryptsetup luksFormat --type luks2 \
        --cipher aes-xts-plain64 --key-size 512 --hash sha512 \
        --pbkdf argon2id --iter-time 2000 --pbkdf-memory 262144 \
        --pbkdf-parallel 2 \
        "$PERS_PART"

    # Recovery passphrase: generated, added as slot 2, shown once, verified.
    REC_FILE=$(mktemp /dev/shm/s26-recovery.XXXXXX)
    chmod 600 "$REC_FILE"
    # 24 chars, letters+digits only (typable on any layout), grouped by 4.
    RECOVERY=$(tr -dc 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789' < /dev/urandom | head -c 24 | sed 's/\(....\)/\1-/g; s/-$//')
    printf '%s' "$RECOVERY" > "$REC_FILE"
    echo "Adding recovery key slot (you will be asked for your passphrase once more)..."
    cryptsetup luksAddKey --key-file "$REC_FILE" "$PERS_PART" || \
        cryptsetup luksAddKey "$PERS_PART" "$REC_FILE"

    # Verify BOTH slots unlock before finishing. Refuse otherwise.
    echo "Verifying recovery passphrase unlocks the volume..."
    cryptsetup open --test-passphrase --key-file "$REC_FILE" "$PERS_PART" || {
        echo "ERROR: recovery passphrase does not unlock. Setup NOT finished."
        echo "Do not use this stick yet; re-run setup or ask for help."
        shred -u "$REC_FILE" 2>/dev/null || rm -f "$REC_FILE"
        exit 1
    }
    SLOTS=$(cryptsetup luksDump "$PERS_PART" | grep -c 'Keyslot [0-9]*: ENABLED' || true)
    echo "Enabled LUKS key slots: $SLOTS (need 2: yours + recovery)"
    [ "$SLOTS" -ge 2 ] || { echo "ERROR: fewer than 2 key slots enabled. Setup NOT finished."; exit 1; }

    echo "Opening volume to create the filesystem (enter your passphrase)..."
    cryptsetup open "$PERS_PART" s26-persistence
    mkfs.ext4 -q -L s26priv /dev/mapper/s26-persistence
    mount /dev/mapper/s26-persistence "$MNT"
    write_persistence_conf "$MNT"
    umount "$MNT"
    cryptsetup close s26-persistence

    echo
    echo "================================================================"
    echo "  YOUR S26 RECOVERY PASSPHRASE (shown once, stored nowhere):"
    echo
    echo "      $RECOVERY"
    echo
    echo "  Write it on paper, or save it in your phone / password"
    echo "  manager now. If you forget your passphrase, this recovery"
    echo "  passphrase is the only way back into your S26 data."
    echo "================================================================"
    printf 'Type the recovery passphrase back to confirm you saved it: '
    read -r CHECK
    [ "$CHECK" = "$RECOVERY" ] || {
        echo "That does not match. Setup is complete on the stick, but do"
        echo "not rely on recovery until you have it saved correctly."
    }
    shred -u "$REC_FILE" 2>/dev/null || rm -f "$REC_FILE"
    unset RECOVERY CHECK

# --- S26 Open (plain, no password) ---------------------------------------------
echo "Formatting S26 Open on $OPEN_PART (no password; readable by anyone with the stick)"
mkfs.ext4 -q -L s26open "$OPEN_PART"
mount "$OPEN_PART" "$MNT"
write_persistence_conf "$MNT"
cat > "$MNT/README-OPEN.txt" <<'EOF'
This is S26 Open: no password. Anyone holding this stick can read
everything in Open. Keep private accounts and files in S26 Private.
EOF
umount "$MNT"

# --- Shared exFAT partition ---------------------------------------------------
if [ "$SHARED_GB" != "0" ] && [ -n "$SHARED_PART" ]; then
    echo "Formatting shared partition $SHARED_PART (exFAT, S26-SHARED)"
    mkfs.exfat -L S26-SHARED "$SHARED_PART" >/dev/null
    mount "$SHARED_PART" "$MNT"
    cat > "$MNT/README-NOT-PRIVATE.txt" <<'EOF'
This S26-SHARED area is NOT private and NOT encrypted.
Any computer this stick is plugged into can read everything here.
It is the bridge between S26 Private, S26 Open and Windows: use it
only for moving photos and documents. Keep private files inside
S26 Private (the encrypted area), never here.
EOF
    umount "$MNT"
fi

# --- Default boot version -----------------------------------------------------
echo
echo "Which version should boot by default? (You can always pick the other"
echo "from the boot menu with the arrow keys.)"
echo "  1) S26 Private (passphrase at boot)  [default]"
echo "  2) S26 Open (no password)"
printf 'Choice [1]: '
read -r DEFCHOICE
case "${DEFCHOICE:-1}" in
    2) S26_DEFAULT=1; echo "Default: S26 Open" ;;
    *) S26_DEFAULT=0; echo "Default: S26 Private" ;;
esac
if [ "$SHARED_GB" != "0" ] && [ -n "$SHARED_PART" ]; then
    mount "$SHARED_PART" "$MNT"
    # grubenv format: 1024-byte block, header line, var=value, #-padding.
    {
        printf '# GRUB Environment Block\n'
        printf 's26_default=%s\n' "$S26_DEFAULT"
    } > "$MNT/grubenv.tmp"
    dd if=/dev/zero bs=1 count=1024 2>/dev/null | tr '\0' '#' >> "$MNT/grubenv.tmp"
    head -c 1024 "$MNT/grubenv.tmp" > "$MNT/grubenv"
    rm -f "$MNT/grubenv.tmp"
    umount "$MNT"
    echo "Default written to S26-SHARED/grubenv (GRUB falls back to Private if unreadable)."
else
    echo "No shared partition: GRUB default stays S26 Private."
fi

trap - EXIT
cleanup

echo
echo "=== Stick layout ==="
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL "$DEV"
if [ -n "$ISO" ] && [ -f "$ISO" ]; then
    echo "ISO sha256: $(sha256sum "$ISO" | awk '{print $1}')  ($ISO)"
fi
cat <<'EON'

Done. Next steps:
1. Boot the Dell: ESC at the hare splash -> Boot Menu -> USB.
2. Pick "S26 Private (kiosk)" for your private S26 (passphrase asked),
   or "S26 Open (kiosk, no password)" for the open one.
3. Always shut down fully before removing the stick.
4. In Windows, run DUALOS-WINDOWS-PREP.ps1 once (after the audio fix)
   so the clock and Fast Startup settings agree with S26.
EON
