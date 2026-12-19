#!/usr/bin/env bash
# make-stick.sh — finish setting up ONE Tab edition on the USB stick
# AFTER that edition's ISO has been written to it (dd / Rufus /
# balenaEtcher). Muse guides you through this one step at a time.
# The Samsung layer is Galaxy Tab S12 Ultra software (SM-X946B);
# S26 software is A56-only (Route A re-base, 19 Dec 2026 08:35 WAT).
#
# Two editions exist; the stick carries ONE at a time:
#   Tab-Private.iso -> LUKS2-encrypted data partition (AES-XTS,
#     argon2id tuned for ~2-3 s unlock on Celeron-class CPUs), ext4
#     labelled `tabpriv` inside, passphrase at boot. You set the
#     passphrase yourself in this terminal; it is never logged, never
#     written to disk, and never sent anywhere. A generated recovery
#     passphrase is added as a second LUKS key slot, shown ONCE for
#     offline storage (paper, or your phone / password manager), and
#     setup refuses to finish until BOTH passphrases are verified to
#     unlock AND you have typed the recovery passphrase back correctly.
#     Forgotten passphrase + lost recovery = Private data gone. No
#     reset exists.
#   Tab-Open.iso -> plain data partition (ext4, label `tabopen`), no
#     password — anyone holding the stick can read it. Open is the
#     first-test edition: use TEST accounts only in Open, then switch
#     to Private before signing in real accounts.
#
# Layout per edition (64 GB stick): ESP ~0.5 GB + Tab core ~3 GB (from
# the ISO), ONE persistence partition using nearly all remaining space
# (~48 GB), plus an 8 GB exFAT TAB-SHARED bridge (readable from
# Windows; NOT private — any computer can read it).
#
# Switching editions: back up first (s26-persistence-backup.sh), write
# the other ISO, run this setup, restore. Persistence is ALWAYS
# recreated cleanly — any old tabpriv/tabopen partition (or a legacy
# s26priv/s26open one from a pre-Tab stick) is removed, so
# no orphan partition from the other edition survives. If an existing
# TAB-SHARED partition is still present, setup asks whether to keep
# its files or recreate it empty. Note: writing an ISO with dd/Rufus
# replaces the partition table, so copy important shared files to your
# PC before rewriting the ISO if you want them kept.
#
# Safety (dual-OS rule): Windows on the internal drive is never
# touched. This script refuses internal/non-removable devices, refuses
# the disk hosting the running system, reads the edition from the
# stick's ISO label (TAB-PRIVATE / TAB-OPEN) and refuses any mismatch
# with --edition/--iso, requires an explicit device argument, and
# asks you to type the device name and ERASE to confirm. GRUB lives
# only on the stick (removable BOOTX64.EFI path).
#
# Usage:
#   sudo ./make-stick.sh /dev/sdX --iso Tab-Open.iso
#   sudo ./make-stick.sh /dev/sdX --iso Tab-Private.iso [--shared-gb 8]
#   sudo ./make-stick.sh /dev/sdX [--edition private|open] [--shared-gb 8]
set -euo pipefail

DEV=""
ISO=""
EDITION_ARG=""
SHARED_GB=8
while [ $# -gt 0 ]; do
    case "$1" in
        --iso) ISO="$2"; shift 2 ;;
        --edition) EDITION_ARG="$2"; shift 2 ;;
        --shared-gb) SHARED_GB="$2"; shift 2 ;;
        --help|-h) sed -n '2,55p' "$0"; exit 0 ;;
        /dev/*) DEV="$1"; shift ;;
        *) echo "unknown argument: $1"; exit 1 ;;
    esac
done
[ -n "$DEV" ] || { echo "usage: sudo ./make-stick.sh /dev/sdX --iso Tab-Open.iso [--shared-gb 8]"; exit 1; }
[ "$(id -u)" = "0" ] || { echo "run with sudo"; exit 1; }
[ -b "$DEV" ] || { echo "$DEV is not a block device"; exit 1; }
case "$SHARED_GB" in ''|*[!0-9]*) echo "--shared-gb must be a whole GB number"; exit 1;; esac
if [ "$SHARED_GB" != "0" ] && { [ "$SHARED_GB" -lt 4 ] || [ "$SHARED_GB" -gt 16 ]; }; then
    echo "--shared-gb must be 0 or 4-16"; exit 1
fi
case "$EDITION_ARG" in ''|private|open) ;; *) echo "--edition must be private or open"; exit 1;; esac
for tool in parted cryptsetup mkfs.ext4 mkfs.exfat blkid lsblk wipefs partprobe; do
    command -v "$tool" >/dev/null 2>&1 || { echo "missing tool: $tool (install parted cryptsetup e2fsprogs exfatprogs util-linux)"; exit 1; }
done
DEVTYPE=$(lsblk -dnpo TYPE "$DEV" 2>/dev/null | tr -d ' ' || true)
[ "$DEVTYPE" = "disk" ] || { echo "Refusing: $DEV is a $DEVTYPE, not a whole disk. Give the stick device itself (e.g. /dev/sdb)."; exit 1; }

# --- Safety gates -----------------------------------------------------------
BASE=$(basename "$DEV")
RM=$(cat "/sys/block/${BASE}/removable" 2>/dev/null || echo "?")
TRAN=$(lsblk -dnpo TRAN "$DEV" 2>/dev/null | tr -d ' ' || echo "?")
if [ "$RM" != "1" ] && [ "$TRAN" != "usb" ]; then
    echo "Refusing: $DEV is not a removable USB device (removable=$RM transport=$TRAN)."
    echo "Tab setup only ever writes to the USB stick. Internal disks are never touched."
    exit 1
fi
ROOTSRC=$(findmnt -n -o SOURCE / 2>/dev/null || true)
case "$ROOTSRC" in
    "$DEV"*) echo "Refusing: $DEV hosts the running system ($ROOTSRC)"; exit 1 ;;
esac

part_num() {  # /dev/sdb3 -> 3 ; /dev/mmcblk0p2 -> 2
    local b; b=$(basename "$1")
    if [[ "$b" =~ p([0-9]+)$ ]]; then echo "${BASH_REMATCH[1]}";
    elif [[ "$b" =~ ([0-9]+)$ ]]; then echo "${BASH_REMATCH[1]}";
    else echo ""; fi
}

# --- Edition from the stick's ISO label (refuse mismatch) -------------------
mapfile -t ALL_PARTS < <(lsblk -lnpo NAME "$DEV" | tail -n +2)
ALL_BLKID=$( { blkid "$DEV" 2>/dev/null || true; for p in "${ALL_PARTS[@]}"; do blkid "$p" 2>/dev/null || true; done; } )
HAS_PRIVATE=0; HAS_OPEN=0; HAS_OLD=0; HAS_OLD_S26=0
grep -q 'TAB-PRIVATE' <<<"$ALL_BLKID" && HAS_PRIVATE=1
grep -q 'TAB-OPEN' <<<"$ALL_BLKID" && HAS_OPEN=1
grep -q 'S26LIVE' <<<"$ALL_BLKID" && HAS_OLD=1
grep -qE 'S26-PRIVATE|S26-OPEN' <<<"$ALL_BLKID" && HAS_OLD_S26=1
if [ "$HAS_OLD" = "1" ]; then
    echo "Refusing: this stick carries the old combined S26LIVE image."
    echo "Write Tab-Open.iso or Tab-Private.iso to the stick first (Muse guides you), then re-run setup."
    exit 1
fi
if [ "$HAS_OLD_S26" = "1" ] && [ "$HAS_PRIVATE" = "0" ] && [ "$HAS_OPEN" = "0" ]; then
    echo "Refusing: this stick carries an old S26 edition ISO (S26-PRIVATE/S26-OPEN)."
    echo "The stick was re-based to Tab software: write Tab-Open.iso or Tab-Private.iso"
    echo "to the stick first (Muse guides you), then re-run setup. Back up any S26"
    echo "data first with s26-persistence-backup.sh — it restores into Tab."
    exit 1
fi
if [ "$HAS_PRIVATE" = "1" ] && [ "$HAS_OPEN" = "1" ]; then
    echo "Refusing: stick shows BOTH TAB-PRIVATE and TAB-OPEN labels — that is not a clean edition write."
    echo "Rewrite one edition ISO to the stick, then re-run setup."
    exit 1
fi
if [ "$HAS_PRIVATE" = "1" ]; then EDITION=private; ISO_VOLUME=TAB-PRIVATE; PERSIST_LABEL=tabpriv; EDITION_TITLE=Private;
elif [ "$HAS_OPEN" = "1" ]; then EDITION=open; ISO_VOLUME=TAB-OPEN; PERSIST_LABEL=tabopen; EDITION_TITLE=Open;
else
    echo "Refusing: $DEV does not look like a Tab edition stick (no TAB-PRIVATE / TAB-OPEN label)."
    echo "Write Tab-Open.iso or Tab-Private.iso to the stick first, then run this script."
    exit 1
fi
if [ -n "$EDITION_ARG" ] && [ "$EDITION_ARG" != "$EDITION" ]; then
    echo "Refusing: edition mismatch — you asked for '$EDITION_ARG' but the stick carries $ISO_VOLUME ($EDITION)."
    echo "Write the $EDITION_ARG edition ISO to the stick first, or re-run without --edition."
    exit 1
fi

ISO_SHA256=""
if [ -n "$ISO" ]; then
    [ -f "$ISO" ] || { echo "ISO file not found: $ISO"; exit 1; }
    ISO_LABEL=$(blkid -s LABEL -o value "$ISO" 2>/dev/null || true)
    if [ -n "$ISO_LABEL" ] && [ "$ISO_LABEL" != "$ISO_VOLUME" ]; then
        echo "Refusing: ISO mismatch — $ISO is labelled '$ISO_LABEL' but the stick carries $ISO_VOLUME."
        echo "Use the ISO file that matches the stick, or rewrite the stick with $ISO first."
        exit 1
    fi
    [ -n "$ISO_LABEL" ] || echo "Note: could not read a volume label from $ISO; relying on the stick label ($ISO_VOLUME)."
    case "$(basename "$ISO")" in
        *Private*|*PRIVATE*) [ "$EDITION" = "private" ] || echo "WARNING: ISO filename says Private but the stick label is $ISO_VOLUME. Trust the label; stop and ask Muse if unsure." ;;
        *Open*|*OPEN*)       [ "$EDITION" = "open" ]    || echo "WARNING: ISO filename says Open but the stick label is $ISO_VOLUME. Trust the label; stop and ask Muse if unsure." ;;
    esac
    ISO_SHA256=$(sha256sum "$ISO" | awk '{print $1}')
    if [ -f "${ISO}.sha256" ]; then
        echo "Verifying $ISO against ${ISO}.sha256 ..."
        ( cd "$(dirname "$ISO")" && sha256sum -c "$(basename "$ISO").sha256" ) || {
            echo "Refusing: ISO sha256 does not match ${ISO}.sha256. Do not use this ISO file; ask Muse for a fresh copy."
            exit 1
        }
    fi
fi

# --- Inventory existing partitions -------------------------------------------
# Core ISO partitions are kept. Recognised old Tab/S26 partitions (either
# edition's persistence, TAB-SHARED) are handled by the switching
# rules below. Anything unknown stops setup — unknown data is never
# deleted.
declare -A PART_FLAGS=()
while IFS=: read -r num _s _e _z _fs _name flags _rest; do
    case "$num" in ''|*[!0-9]*) continue;; esac
    PART_FLAGS["$num"]="$flags"
done < <(parted -sm "$DEV" unit MiB print 2>/dev/null | tail -n +3)

OLD_PERSIST=()      # "num:dev:kind"  kind=private-luks|open-plain|private-plain
OLD_SHARED=""       # "num:dev"
UNKNOWN=()
for pname in "${ALL_PARTS[@]}"; do
    num=$(part_num "$pname"); [ -n "$num" ] || continue
    flags="${PART_FLAGS[$num]:-}"
    psize=$(lsblk -bdno SIZE "$pname" 2>/dev/null | tr -d ' ' || echo 0)
    size_mib=$(( ${psize:-0} / 1048576 ))
    pfstype=$(blkid -s TYPE -o value "$pname" 2>/dev/null || true)
    plabel=$(blkid -s LABEL -o value "$pname" 2>/dev/null || true)
    ppartlabel=$(lsblk -dno PARTLABEL "$pname" 2>/dev/null | sed 's/^ *//;s/ *$//' || true)
    # ESP proof by content (definitive): a vfat partition holding
    # EFI/BOOT is the ISO's EFI system partition, whatever its size.
    is_esp=0
    if [ "$pfstype" = "vfat" ] && [ "$plabel" != "TAB-SHARED" ] && [ "$plabel" != "S26-SHARED" ]; then
        ESP_MNT=$(mktemp -d)
        if mount -o ro "$pname" "$ESP_MNT" 2>/dev/null; then
            [ -d "$ESP_MNT/EFI/BOOT" ] && is_esp=1
            umount "$ESP_MNT" 2>/dev/null || true
        fi
        rmdir "$ESP_MNT" 2>/dev/null || true
    fi
    if [ "$pfstype" = "iso9660" ] || [ "$plabel" = "$ISO_VOLUME" ] || [[ "$flags" == *esp* ]] \
       || [ "$is_esp" = "1" ] \
       || { [ "$pfstype" = "vfat" ] && [ "$size_mib" -le 512 ] && [ "$num" -le 3 ]; } \
       || [ "$ppartlabel" = "EFI System Partition" ]; then
        continue  # ISO core / ESP: keep
    elif [ "$pfstype" = "crypto_LUKS" ] || [ "$ppartlabel" = "tabpriv" ] || [ "$ppartlabel" = "s26priv" ]; then
        OLD_PERSIST+=("${num}:${pname}:private-luks")
    elif [ "$plabel" = "tabpriv" ] || [ "$plabel" = "s26priv" ]; then
        OLD_PERSIST+=("${num}:${pname}:private-plain")
    elif [ "$plabel" = "tabopen" ] || [ "$ppartlabel" = "tabopen" ] || [ "$plabel" = "s26open" ] || [ "$ppartlabel" = "s26open" ]; then
        OLD_PERSIST+=("${num}:${pname}:open-plain")
    elif [ "$plabel" = "TAB-SHARED" ] || [ "$ppartlabel" = "TAB-SHARED" ] || [ "$plabel" = "S26-SHARED" ] || [ "$ppartlabel" = "S26-SHARED" ]; then
        OLD_SHARED="${num}:${pname}"
    else
        UNKNOWN+=("${pname} (type=${pfstype:-none} label=${plabel:-none} size=${size_mib}MiB)")
    fi
done

if [ "${#UNKNOWN[@]}" -gt 0 ]; then
    echo "Refusing: unrecognised partition(s) on $DEV — setup never deletes unknown data:"
    printf '  %s\n' "${UNKNOWN[@]}"
    echo "If these hold anything you need, back them up first. Then ask Muse before continuing."
    exit 1
fi

echo "=== Tab stick setup — $EDITION_TITLE edition ($ISO_VOLUME) ==="
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,TRAN,RM "$DEV"
echo
if [ "$EDITION" = "open" ]; then
    cat <<'EON'
Tab Open: NO password. Anyone holding this stick can read its data.
Use TEST accounts only in Open. Switch to Tab Private before signing
in your real accounts (backup -> write Private ISO -> setup -> restore).
EON
else
    cat <<'EON'
Tab Private: encrypted. You will set your passphrase in this terminal
(it is never logged or sent anywhere) and store a recovery passphrase
offline. Forgotten passphrase + lost recovery = data gone, no reset.
EON
fi
echo
echo "Plan: ONE $EDITION_TITLE data partition using nearly all free space"
echo "(about 48 GB on a 64 GB stick), plus an ${SHARED_GB} GB TAB-SHARED bridge"
echo "(readable from Windows; NOT private)."
if [ "${#OLD_PERSIST[@]}" -gt 0 ]; then
    echo "Existing Tab data partition(s) found — switching/re-setup detected:"
    printf '  %s\n' "${OLD_PERSIST[@]}"
    echo "Persistence is ALWAYS recreated cleanly: the old data partition(s)"
    echo "above will be removed so no orphan from another edition remains."
    echo "Make sure you have a backup (s26-persistence-backup.sh) before continuing."
fi
echo
printf 'Step 1 of 3 — type the device name (%s) to confirm this is the Tab stick: ' "$DEV"
read -r CONFIRM
[ "$CONFIRM" = "$DEV" ] || { echo "confirmation mismatch; nothing changed"; exit 1; }

# Shared keep/recreate decision (only when a shared partition exists).
KEEP_SHARED=0
SHARED_PART=""
if [ -n "$OLD_SHARED" ]; then
    SHARED_PART="${OLD_SHARED#*:}"
    echo
    echo "An existing TAB-SHARED partition was found on $SHARED_PART."
    echo "  K) Keep shared files — preserve this partition and its content"
    echo "  R) Recreate — erase it and make a fresh empty ${SHARED_GB} GB shared area"
    printf 'Step 2 of 3 — keep shared files? [K/r]: '
    read -r SHARED_CHOICE
    case "${SHARED_CHOICE:-K}" in
        K|k|keep|KEEP) KEEP_SHARED=1; echo "Keeping TAB-SHARED content on $SHARED_PART." ;;
        R|r|recreate|RECREATE) KEEP_SHARED=0; echo "TAB-SHARED will be recreated empty." ;;
        *) echo "unrecognised choice; nothing changed"; exit 1 ;;
    esac
else
    echo
    echo "Step 2 of 3 — no existing TAB-SHARED partition found; a fresh"
    echo "${SHARED_GB} GB shared area will be created. (If you rewrote the ISO,"
    echo "the old partition table was replaced — shared files from before"
    echo "the rewrite are not preserved; copy them from your PC backup.)"
fi

echo
cat <<'EON'
WARNING: the Tab data partition will now be created fresh and empty.
Anything in the stick's free space — including an old Tab data area
from a previous edition — will be erased. This cannot be undone.
If you still need data from the old edition, stop now (Ctrl+C), boot
it, and back up with s26-persistence-backup.sh first.
EON
printf 'Step 3 of 3 — type ERASE to continue: '
read -r ERASE_CONFIRM
[ "$ERASE_CONFIRM" = "ERASE" ] || { echo "not confirmed; nothing changed"; exit 1; }

# --- Delete old persistence (always) and shared (if recreating) --------------
delete_part() {  # num
    echo "Removing old partition $1 on $DEV"
    parted -s "$DEV" rm "$1"
    partprobe "$DEV" || true
    sleep 1
}
# Delete in descending number order so numbers stay meaningful.
DEL_NUMS=()
for e in "${OLD_PERSIST[@]}"; do DEL_NUMS+=("${e%%:*}"); done
if [ -n "$OLD_SHARED" ] && [ "$KEEP_SHARED" = "0" ]; then DEL_NUMS+=("${OLD_SHARED%%:*}"); fi
if [ "${#DEL_NUMS[@]}" -gt 0 ]; then
    mapfile -t DEL_NUMS < <(printf '%s\n' "${DEL_NUMS[@]}" | sort -rn)
    for n in "${DEL_NUMS[@]}"; do delete_part "$n"; done
fi

# --- Layout: persistence fills the largest free region (minus shared) --------
read -r FREE_SIZE FREE_START FREE_END < <(
    parted -sm "$DEV" unit MiB print free 2>/dev/null | awk -F: '
        $5 ~ /^free/ { s=$2; e=$3; z=$4; gsub(/[^0-9.]/,"",s); gsub(/[^0-9.]/,"",e); gsub(/[^0-9.]/,"",z);
                       print int(z), int(s), int(e) }' | sort -rn | head -1
) || true
[ -n "${FREE_SIZE:-}" ] && [ "$FREE_SIZE" -gt 0 ] || { echo "no free space found on $DEV"; exit 1; }
if [ "$KEEP_SHARED" = "1" ]; then
    PERSIST_MB="$FREE_SIZE"
    SHARED_MB=0
else
    SHARED_MB=$((SHARED_GB * 1024))
    PERSIST_MB=$((FREE_SIZE - SHARED_MB))
fi
[ "$PERSIST_MB" -ge 8192 ] || { echo "not enough free space for persistence: ${PERSIST_MB}MiB (need at least 8192MiB). Use a 64 GB stick or a smaller --shared-gb."; exit 1; }
PERSIST_END=$((FREE_START + PERSIST_MB))
echo "Free region: ${FREE_START}MiB-${FREE_END}MiB (${FREE_SIZE}MiB)"
echo "$EDITION_TITLE persistence: ${PERSIST_MB}MiB (~$((PERSIST_MB / 1024)) GB)"
[ "$KEEP_SHARED" = "1" ] && echo "Shared: keeping existing TAB-SHARED partition" || echo "Shared: ${SHARED_MB}MiB new TAB-SHARED"

list_parts() { lsblk -lnpo NAME "$DEV" | tail -n +2; }
new_part_since() {  # $1 = newline list before
    local before="$1" p
    while read -r p; do
        grep -qx "$p" <<<"$before" || { echo "$p"; return 0; }
    done < <(list_parts)
    return 1
}

BEFORE=$(list_parts)
echo "Creating $EDITION_TITLE persistence partition ${FREE_START}MiB-${PERSIST_END}MiB"
parted -s "$DEV" mkpart primary ext4 "${FREE_START}MiB" "${PERSIST_END}MiB"
partprobe "$DEV" || true; sleep 2
PERS_PART=$(new_part_since "$BEFORE") || { echo "persistence partition creation failed"; exit 1; }
parted -s "$DEV" name "$(part_num "$PERS_PART")" "$PERSIST_LABEL" 2>/dev/null || true
wipefs -a "$PERS_PART" >/dev/null 2>&1 || true

if [ "$KEEP_SHARED" = "0" ] && [ "$SHARED_GB" != "0" ]; then
    BEFORE=$(list_parts)
    echo "Creating shared partition ${PERSIST_END}MiB-${FREE_END}MiB"
    parted -s "$DEV" mkpart primary fat32 "${PERSIST_END}MiB" "${FREE_END}MiB"
    partprobe "$DEV" || true; sleep 2
    SHARED_PART=$(new_part_since "$BEFORE") || { echo "shared partition creation failed"; exit 1; }
    parted -s "$DEV" name "$(part_num "$SHARED_PART")" "TAB-SHARED" 2>/dev/null || true
    wipefs -a "$SHARED_PART" >/dev/null 2>&1 || true
fi

write_persistence_conf() {
    # Tailored persistence: only these survive reboot. Caches, logs and
    # apt state are deliberately NOT persisted (flash wear + speed).
    cat > "$1/persistence.conf" <<'EOF'
# Tab tailored persistence (live-boot persistence.conf syntax:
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
REC_FILE=""
cleanup() {
    mountpoint -q "$MNT" && umount "$MNT" || true
    cryptsetup close s26-persistence 2>/dev/null || true
    [ -n "$REC_FILE" ] && { shred -u "$REC_FILE" 2>/dev/null || rm -f "$REC_FILE"; }
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

if [ "$EDITION" = "private" ]; then
    # --- Tab Private (LUKS2) ------------------------------------------------
    cat <<'EOG'

--- Set your Tab Private passphrase ---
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
        echo "Do not use this stick yet; re-run setup or ask Muse for help."
        exit 1
    }
    SLOTS=$(cryptsetup luksDump "$PERS_PART" | grep -c 'Keyslot [0-9]*: ENABLED' || true)
    echo "Enabled LUKS key slots: $SLOTS (need 2: yours + recovery)"
    [ "$SLOTS" -ge 2 ] || { echo "ERROR: fewer than 2 key slots enabled. Setup NOT finished."; exit 1; }

    echo "Opening volume to create the filesystem (enter your passphrase)..."
    cryptsetup open "$PERS_PART" s26-persistence
    mkfs.ext4 -q -L tabpriv /dev/mapper/s26-persistence
    [ "$(blkid -s LABEL -o value /dev/mapper/s26-persistence)" = "tabpriv" ] || { echo "ERROR: inner label is not tabpriv. Setup NOT finished."; exit 1; }
    mount /dev/mapper/s26-persistence "$MNT"
    write_persistence_conf "$MNT"
    cat > "$MNT/README-PRIVATE.txt" <<'EOF'
This is Tab Private: encrypted. Your passphrase (set during setup)
unlocks it at boot; your recovery passphrase is the only other way in.
Keep the recovery passphrase offline. Forgotten passphrase + lost
recovery = this data is gone. There is no reset.
EOF
    umount "$MNT"
    cryptsetup close s26-persistence

    echo
    echo "================================================================"
    echo "  YOUR TAB RECOVERY PASSPHRASE (shown once, stored nowhere):"
    echo
    echo "      $RECOVERY"
    echo
    echo "  Write it on paper, or save it in your phone / password"
    echo "  manager now. If you forget your passphrase, this recovery"
    echo "  passphrase is the only way back into your Tab data."
    echo "================================================================"
    # Refuse to finish until the user proves the recovery passphrase
    # was saved correctly by typing it back.
    while true; do
        printf 'Type the recovery passphrase back to confirm you saved it (or type ABORT): '
        read -r CHECK
        if [ "$CHECK" = "$RECOVERY" ]; then
            echo "Recovery passphrase confirmed."
            break
        elif [ "$CHECK" = "ABORT" ]; then
            echo "Setup NOT finished: recovery passphrase was not confirmed."
            echo "The encrypted partition exists, but do not put data on it yet."
            echo "Re-run setup (it recreates the partition cleanly) when you can save the recovery passphrase."
            unset RECOVERY CHECK
            exit 1
        else
            echo "That does not match. Check what you saved and type it again."
        fi
    done
    shred -u "$REC_FILE" 2>/dev/null || rm -f "$REC_FILE"
    REC_FILE=""
    unset RECOVERY CHECK
else
    # --- Tab Open (plain, no password) --------------------------------------
    echo "Formatting Tab Open on $PERS_PART (no password; readable by anyone with the stick)"
    mkfs.ext4 -q -L tabopen "$PERS_PART"
    [ "$(blkid -s LABEL -o value "$PERS_PART")" = "tabopen" ] || { echo "ERROR: label is not tabopen. Setup NOT finished."; exit 1; }
    mount "$PERS_PART" "$MNT"
    write_persistence_conf "$MNT"
    cat > "$MNT/README-OPEN.txt" <<'EOF'
This is Tab Open: no password. Anyone holding this stick can read
everything in Open. Use TEST accounts only here. Switch to Tab
Private (backup -> write Private ISO -> setup -> restore) before
signing in your real accounts.
EOF
    umount "$MNT"
fi

# --- Shared exFAT partition ---------------------------------------------------
if [ -n "$SHARED_PART" ]; then
    if [ "$KEEP_SHARED" = "1" ]; then
        echo "Keeping TAB-SHARED content on $SHARED_PART (refreshing its README only)"
        # A legacy S26-SHARED label is renamed to TAB-SHARED when the
        # tool is available (content untouched); Tab also mounts the
        # legacy label, so this is cosmetic.
        if [ "$(blkid -s LABEL -o value "$SHARED_PART" 2>/dev/null || true)" = "S26-SHARED" ] && command -v exfatlabel >/dev/null 2>&1; then
            exfatlabel "$SHARED_PART" TAB-SHARED >/dev/null 2>&1 && echo "Shared label updated: S26-SHARED -> TAB-SHARED" || true
        fi
        mount "$SHARED_PART" "$MNT"
        # A stale grubenv from the retired combined-image design must
        # not linger; edition GRUB menus do not read it.
        rm -f "$MNT/grubenv"
    else
        echo "Formatting shared partition $SHARED_PART (exFAT, TAB-SHARED)"
        mkfs.exfat -L TAB-SHARED "$SHARED_PART" >/dev/null
        mount "$SHARED_PART" "$MNT"
    fi
    cat > "$MNT/README-NOT-PRIVATE.txt" <<EOF
This TAB-SHARED area is NOT private and NOT encrypted.
Any computer this stick is plugged into can read everything here.
It is the bridge between Tab ($EDITION_TITLE edition) and Windows:
use it only for moving photos and documents. Keep private files
inside Tab Private (the encrypted edition), never here.
When switching editions, setup asks whether to keep this area's
files. Writing an ISO with dd/Rufus replaces the partition table,
so copy important shared files to your PC before rewriting the ISO.
EOF
    umount "$MNT"
fi

# --- Final verification --------------------------------------------------------
echo
echo "Verifying final layout..."
FINAL_LABELS=$( { for p in $(list_parts); do blkid "$p" 2>/dev/null || true; done; } )
PERSIST_COUNT=$(grep -cE 'crypto_LUKS|LABEL="tabpriv"|LABEL="tabopen"' <<<"$FINAL_LABELS" || true)
grep -qE 'LABEL="s26priv"|LABEL="s26open"' <<<"$FINAL_LABELS" && { echo "ERROR: a legacy S26 persistence partition remains. Setup NOT finished."; exit 1; }
if [ "$EDITION" = "private" ]; then
    grep -q 'crypto_LUKS' <<<"$FINAL_LABELS" || { echo "ERROR: no LUKS volume found after setup. Setup NOT finished."; exit 1; }
    grep -q 'LABEL="tabopen"' <<<"$FINAL_LABELS" && { echo "ERROR: an Open partition remains. Setup NOT finished."; exit 1; }
else
    grep -q 'LABEL="tabopen"' <<<"$FINAL_LABELS" || { echo "ERROR: no tabopen volume found after setup. Setup NOT finished."; exit 1; }
    grep -q 'crypto_LUKS' <<<"$FINAL_LABELS" && { echo "ERROR: a LUKS (Private) partition remains. Setup NOT finished."; exit 1; }
fi
[ "$PERSIST_COUNT" = "1" ] || { echo "ERROR: expected exactly 1 persistence partition, found $PERSIST_COUNT. Setup NOT finished."; exit 1; }
echo "Exactly one $EDITION_TITLE persistence partition present; no orphan from the other edition."

trap - EXIT
cleanup

echo
echo "=== Stick layout ==="
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL "$DEV"
echo "Edition: $EDITION_TITLE ($ISO_VOLUME), persistence label: $PERSIST_LABEL"
if [ -n "$ISO" ]; then
    echo "ISO sha256: $ISO_SHA256  ($ISO)"
else
    echo "ISO sha256: not computed (re-run with --iso <file> to record it)"
fi

if [ "$EDITION" = "open" ]; then
cat <<'EON'

Done. Next steps (your Dell test checklist):
1. Before judging sound or speed: finish the Windows audio fix
   (Steps 1-5, separate pack) and the USB speed check — your chosen
   order. This setup did not touch Windows.
2. Shut Windows down fully. Put the stick in a USB-A port (both
   USB-C ports stay free for charging/display). Power on.
3. At the rabbit splash press ESC -> Boot Menu -> USB stick, then
   pick "Tab Open (kiosk, no password)". No password prompt should
   appear. First boot is the slowest — time it.
4. Use TEST accounts only. Work the checklists (Works / Fails /
   Partly), then the persistence test: wallpaper + note + Wi-Fi,
   shut down properly, boot again — they must still be there.
5. Always shut down fully before removing the stick. Never pull it
   out while Tab is running.
6. Report back to Muse: photo of the Tab home screen, checklist
   marks, first-boot time, anything that looked wrong.
7. After a pass: back up inside Open, write Tab-Private.iso, run its
   setup, restore — then sign in your real accounts in Private.
EON
else
cat <<'EON'

Done. Next steps:
1. Shut Windows down fully. Put the stick in a USB-A port (both
   USB-C ports stay free for charging/display). Power on.
2. At the rabbit splash press ESC -> Boot Menu -> USB stick, then
   pick "Tab Private (kiosk)" and type your passphrase.
3. Test: a wrong passphrase must NOT unlock; your correct passphrase
   must. Repeat the persistence test (wallpaper/note/Wi-Fi survive a
   proper shutdown and reboot).
4. Restore your Open backup if you have one (s26-persistence-backup.sh
   restore), then sign in your real accounts here in Private.
5. Always shut down fully before removing the stick. Keep the
   recovery passphrase offline and safe.
6. In Windows, run DUALOS-WINDOWS-PREP.ps1 once (after the audio fix)
   so the clock and Fast Startup settings agree with Tab.
EON
fi
