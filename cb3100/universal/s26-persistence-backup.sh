#!/usr/bin/env bash
# s26-persistence-backup.sh — back up / restore Tab persistence data,
# including migration between editions (Open -> Private is the planned
# path after the Dell test passes; Private -> Open is allowed with an
# explicit readable-data warning).
#
# One stick is one point of failure: back up regularly.
#
# Edition handling:
#   The edition is detected from the persistence volume's label
#   (tabpriv = Private, tabopen = Open; legacy s26priv/s26open volumes
#   from a pre-Tab stick can still be backed up, so their data can be
#   migrated into Tab). The backup is a tar of the
#   persistence CONTENT plus sha256 manifests — the format is
#   edition-agnostic on purpose, so a backup made in one edition
#   restores into the other. Encryption is a property of the target
#   volume, not of the tar: restoring an Open backup into Private
#   keeps it encrypted at rest from then on; restoring a Private
#   backup into Open makes that data readable by anyone holding the
#   stick, so restore demands an extra explicit confirmation there.
#
# Backup:  the persistence volume must be UNLOCKED and mounted (run
#          this inside Tab, or unlock on another Linux machine first).
#          A locked Private volume cannot be backed up — by design.
# Restore: the target volume is unlocked FIRST (Private: you enter
#          the passphrase), checksums are verified, then files are
#          restored. Restore refuses devices that are not Tab
#          persistence volumes, refuses to overwrite the persistence
#          volume of the currently running Tab (boot the
#          no-persistence entry for restores), and verifies restored
#          files against the backup manifest.
#
# Switching editions, step by step (Muse guides you):
#   1. Inside the current edition:  sudo ./s26-persistence-backup.sh backup <dir>
#   2. Write the other edition's ISO to the stick; run make-stick.sh.
#   3. Boot the new edition's "No-persistence (fresh)" entry and run:
#        sudo ./s26-persistence-backup.sh restore <dir> /dev/sdXn
#      (the new stick's persistence partition; find it with lsblk —
#      label tabpriv inside LUKS, or tabopen plain).
#   4. Reboot into the normal entry; your apps/data are back. The
#      new edition's first-boot note appears once (Open warns
#      test-accounts-only; Private covers passphrase/recovery).
#
# Usage:
#   sudo ./s26-persistence-backup.sh backup  /path/to/backup-dir
#   sudo ./s26-persistence-backup.sh restore /path/to/backup-dir /dev/sdXn
#
# The backup itself is NOT encrypted by this script — store it
# somewhere private (it contains your Tab data). Encrypt the backup
# file yourself if it leaves your hands.
set -euo pipefail

CMD="${1:-}"
case "$CMD" in backup|restore) ;; *)
    sed -n '2,55p' "$0"; exit 1 ;;
esac
[ "$(id -u)" = "0" ] || { echo "run with sudo"; exit 1; }

edition_of_label() {
    case "$1" in
        tabpriv|s26priv) echo private ;;
        tabopen|s26open) echo open ;;
        *) echo unknown ;;
    esac
}

find_persistence_mount() {
    # Inside Tab, live-boot mounts persistence volumes under /live/persistence.
    local d
    for d in /live/persistence/*; do
        [ -d "$d" ] && [ -f "$d/persistence.conf" ] && { echo "$d"; return 0; }
    done
    return 1
}

if [ "$CMD" = "backup" ]; then
    OUT="${2:?usage: backup /path/to/backup-dir}"
    if SRC=$(find_persistence_mount); then
        :
    elif [ -n "${TAB_PERSIST_MOUNT:-${S26_PERSIST_MOUNT:-}}" ]; then
        SRC="${TAB_PERSIST_MOUNT:-$S26_PERSIST_MOUNT}"
        mountpoint -q "$SRC" || { echo "Refusing: TAB_PERSIST_MOUNT=$SRC is not a mount point. Unlock and mount the volume first."; exit 1; }
        [ -f "$SRC/persistence.conf" ] || { echo "Refusing: no persistence.conf at $SRC — not a Tab persistence volume."; exit 1; }
    else
        echo "No unlocked persistence volume found."
        echo "A Private backup is only possible while Private is unlocked."
        echo "Run this inside Tab, or unlock the volume first:"
        echo "  sudo cryptsetup open /dev/sdXn s26-persistence"
        echo "  sudo mount /dev/mapper/s26-persistence /mnt"
        echo "  sudo TAB_PERSIST_MOUNT=/mnt ./s26-persistence-backup.sh backup <dir>"
        exit 1
    fi
    SRCSRC=$(findmnt -n -o SOURCE "$SRC" 2>/dev/null || true)
    VLABEL=$(blkid -s LABEL -o value "$SRCSRC" 2>/dev/null || echo unknown)
    SRC_EDITION=$(edition_of_label "$VLABEL")
    if [ "$SRC_EDITION" = "unknown" ]; then
        echo "Refusing: mounted volume at $SRC has label '${VLABEL:-none}', not tabpriv/tabopen."
        echo "Backups only ever read Tab persistence volumes (legacy s26priv/s26open accepted for migration)."
        exit 1
    fi
    echo "Source edition: $SRC_EDITION (volume label $VLABEL, mounted at $SRC)"
    mkdir -p "$OUT"
    STAMP=$(date +%Y%m%d-%H%M%S)
    TAR="$OUT/tab-persistence-${VLABEL}-$STAMP.tar"
    echo "Backing up $SRC -> $TAR"
    tar -C "$SRC" -cf "$TAR" .
    ( cd "$SRC" && find . -type f -exec sha256sum {} + ) > "$OUT/tab-persistence-${VLABEL}-$STAMP.sha256"
    sha256sum "$TAR" > "$TAR.sha256"
    cat > "$OUT/tab-persistence-${VLABEL}-$STAMP.meta" <<EOF
# Tab persistence backup metadata
format=tab-persistence-tar-v1 (edition-agnostic content tar; legacy s26-persistence-tar-v1 backups restore too)
source_edition=$SRC_EDITION
source_label=$VLABEL
created=$(date -Is)
tar=$(basename "$TAR")
note=Restores into either edition. Encryption is a property of the target volume: Private target = encrypted at rest; Open target = readable by anyone with the stick.
EOF
    echo "Backup complete:"
    ls -lh "$TAR" "$OUT/tab-persistence-${VLABEL}-$STAMP.sha256" "$OUT/tab-persistence-${VLABEL}-$STAMP.meta"
    echo "Store this backup somewhere private — it is not encrypted."
    if [ "$SRC_EDITION" = "open" ]; then
        echo "Next for the Private switch: write Tab-Private.iso, run its setup,"
        echo "boot its No-persistence entry, then restore this backup into Private."
    fi
    exit 0
fi

# --- restore ------------------------------------------------------------------
DIR="${2:?usage: restore /path/to/backup-dir /dev/sdXn}"
DEV="${3:?usage: restore /path/to/backup-dir /dev/sdXn}"
[ -b "$DEV" ] || { echo "$DEV is not a block device"; exit 1; }
TAR=$(ls -t "$DIR"/tab-persistence-*.tar "$DIR"/s26-persistence-*.tar 2>/dev/null | head -1)
[ -n "$TAR" ] || { echo "no tab-persistence-*.tar (or legacy s26-persistence-*.tar) in $DIR"; exit 1; }
echo "Verifying backup archive checksum..."
( cd "$DIR" && sha256sum -c "$(basename "$TAR").sha256" ) || {
    echo "ERROR: backup archive checksum failed. Nothing restored."; exit 1; }

# Backup source edition: metadata file first, tar filename as fallback.
META="${TAR%.tar}.meta"
SRC_EDITION=""
if [ -f "$META" ]; then
    SRC_EDITION=$(sed -n 's/^source_edition=//p' "$META" | head -1)
fi
if [ -z "$SRC_EDITION" ]; then
    case "$(basename "$TAR")" in
        *"-tabpriv-"*|*"-s26priv-"*) SRC_EDITION=private ;;
        *"-tabopen-"*|*"-s26open-"*) SRC_EDITION=open ;;
        *) SRC_EDITION=unknown ;;
    esac
fi

MNT=$(mktemp -d)
OPENED=0
cleanup() {
    mountpoint -q "$MNT" && umount "$MNT" || true
    [ "$OPENED" = "1" ] && cryptsetup close s26-restore 2>/dev/null || true
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

if cryptsetup isLuks "$DEV" 2>/dev/null; then
    echo "Unlocking $DEV (enter the Tab Private passphrase)..."
    cryptsetup open "$DEV" s26-restore
    OPENED=1
    TARGET=/dev/mapper/s26-restore
else
    TARGET="$DEV"
fi
LABEL=$(blkid -s LABEL -o value "$TARGET" 2>/dev/null || true)
DST_EDITION=$(edition_of_label "$LABEL")
# Restore targets must be Tab volumes: a legacy s26priv/s26open target
# belongs to an old S26 stick whose ISO no longer matches this data.
case "$LABEL" in
    tabpriv) echo "Target: Tab Private volume (encrypted)" ;;
    tabopen) echo "Target: Tab Open volume (no password)" ;;
    s26priv|s26open) echo "Refusing: $DEV is a legacy S26 volume (label: $LABEL)."
       echo "Write the Tab edition ISO and run make-stick.sh first, then restore into tabpriv/tabopen."
       exit 1 ;;
    *) echo "Refusing: $DEV does not hold a Tab volume (label: ${LABEL:-none})."
       echo "Restore only ever writes to 'tabpriv' (Private) or 'tabopen' (Open)."
       echo "Run make-stick.sh for the target edition first."
       exit 1 ;;
esac

# Never overwrite the persistence volume of the running Tab.
RUNNING_SRC=$(findmnt -n -o SOURCE /live/persistence 2>/dev/null || true)
for d in /live/persistence/*; do
    [ -d "$d" ] || continue
    s=$(findmnt -n -o SOURCE "$d" 2>/dev/null || true)
    [ -n "$s" ] && RUNNING_SRC="$s"
done
if [ -n "$RUNNING_SRC" ] && { [ "$RUNNING_SRC" = "$TARGET" ] || [ "$RUNNING_SRC" = "$DEV" ]; }; then
    echo "Refusing: $DEV is the persistence volume of the Tab you are running now."
    echo "Reboot into the 'Tab No-persistence (fresh, unlocks nothing)' entry and run restore there."
    exit 1
fi

# Migration notice: same-edition restore is plain; cross-edition is a
# migration and is worded as such (required Open -> Private path).
echo "Backup edition: $SRC_EDITION -> target edition: $DST_EDITION"
if [ "$SRC_EDITION" = "open" ] && [ "$DST_EDITION" = "private" ]; then
    echo "Migration Open -> Private: your Open data will be encrypted at"
    echo "rest in Private. After restore, sign in your real accounts here."
elif [ "$SRC_EDITION" = "private" ] && [ "$DST_EDITION" = "open" ]; then
    cat <<'EOW'
WARNING — migration Private -> Open: this backup came from encrypted
Private storage. Restoring it into Open makes ALL of it readable by
anyone holding the stick. Only do this for testing with data you are
willing to expose.
EOW
    printf 'Type MAKE-OPEN to confirm you understand this data becomes readable: '
    read -r OPEN_CONFIRM
    [ "$OPEN_CONFIRM" = "MAKE-OPEN" ] || { echo "cancelled; nothing changed"; exit 1; }
elif [ "$SRC_EDITION" = "unknown" ]; then
    echo "Note: backup edition could not be determined from metadata/filename;"
    echo "proceeding on checksum + target-label checks only."
fi

mount "$TARGET" "$MNT"
[ -f "$MNT/persistence.conf" ] || { echo "Refusing: no persistence.conf on target volume (run make-stick.sh first)"; exit 1; }

echo "Restoring $TAR -> $DEV (existing Tab data on the target will be overwritten)"
printf 'Type RESTORE to continue: '
read -r CONFIRM
[ "$CONFIRM" = "RESTORE" ] || { echo "cancelled; nothing changed"; exit 1; }
tar -C "$MNT" -xf "$TAR"
MANIFEST="${TAR%.tar}.sha256"
if [ -f "$MANIFEST" ]; then
    echo "Verifying restored files against manifest..."
    if ( cd "$MNT" && sha256sum -c "$MANIFEST" >/dev/null ); then
        echo "All files verified."
    else
        echo "WARNING: some files failed verification; check the backup before relying on this restore."
        ( cd "$MNT" && sha256sum -c "$MANIFEST" 2>&1 | grep -v ': OK$' | head -20 ) || true
    fi
else
    echo "Note: no per-file manifest ($MANIFEST); archive checksum was verified."
fi
sync
echo "Restore complete."
if [ "$DST_EDITION" = "private" ]; then
    echo "Reboot and pick 'Tab Private (kiosk)'; unlock with your passphrase."
    echo "Quick test: a wrong passphrase must not unlock; the correct one must."
else
    echo "Reboot and pick 'Tab Open (kiosk, no password)'. Remember: test"
    echo "accounts only in Open — anyone with the stick can read it."
fi
