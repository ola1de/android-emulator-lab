#!/usr/bin/env bash
# s26-persistence-backup.sh — back up / restore the S26 persistence data.
#
# One stick is one point of failure: back up regularly.
#
# Backup:  the persistence volume must be UNLOCKED and mounted (run this
#          inside S26, or unlock on another Linux machine first). The
#          backup is a tar of the persistence content plus a sha256
#          manifest, so restore can verify every file.
# Restore: the target volume is unlocked FIRST (you enter the
#          passphrase), checksums are verified, then files are restored.
#          Restore refuses a device that is not an S26 persistence volume.
#
# Usage:
#   sudo ./s26-persistence-backup.sh backup  /path/to/backup-dir
#   sudo ./s26-persistence-backup.sh restore /path/to/backup-dir /dev/sdXn
#
# The backup itself is NOT encrypted by this script — store it somewhere
# private (it contains your S26 data). Encrypt the backup file yourself
# if it leaves your hands.
set -euo pipefail

CMD="${1:-}"
case "$CMD" in backup|restore) ;; *)
    sed -n '2,25p' "$0"; exit 1 ;;
esac
[ "$(id -u)" = "0" ] || { echo "run with sudo"; exit 1; }

find_persistence_mount() {
    # Inside S26, live-boot mounts persistence volumes under /live/persistence.
    for d in /live/persistence/*; do
        [ -d "$d" ] && [ -f "$d/persistence.conf" ] && { echo "$d"; return 0; }
    done
    return 1
}

if [ "$CMD" = "backup" ]; then
    OUT="${2:?usage: backup /path/to/backup-dir}"
    SRC=$(find_persistence_mount) || {
        echo "No unlocked persistence volume found."
        echo "Run this inside S26, or unlock the volume first:"
        echo "  sudo cryptsetup open /dev/sdXn s26-persistence"
        echo "  sudo mount /dev/mapper/s26-persistence /mnt && rerun with S26_PERSIST_MOUNT=/mnt"
        SRC="${S26_PERSIST_MOUNT:-}"
        [ -n "$SRC" ] && [ -f "$SRC/persistence.conf" ] || exit 1
    }
    # Tag the backup with its version (s26priv / s26open) so restore can
    # refuse cross-version restores.
    SRCSRC=$(findmnt -n -o SOURCE "$SRC" 2>/dev/null || true)
    VLABEL=$(blkid -s LABEL -o value "$SRCSRC" 2>/dev/null || echo unknown)
    mkdir -p "$OUT"
    STAMP=$(date +%Y%m%d-%H%M%S)
    TAR="$OUT/s26-persistence-${VLABEL}-$STAMP.tar"
    echo "Backing up $SRC -> $TAR"
    tar -C "$SRC" -cf "$TAR" .
    ( cd "$SRC" && find . -type f -exec sha256sum {} + ) > "$OUT/s26-persistence-${VLABEL}-$STAMP.sha256"
    sha256sum "$TAR" > "$TAR.sha256"
    echo "Backup complete:"
    ls -lh "$TAR" "$OUT/s26-persistence-${VLABEL}-$STAMP.sha256"
    echo "Store this backup somewhere private — it is not encrypted."
    exit 0
fi

# --- restore ------------------------------------------------------------------
DIR="${2:?usage: restore /path/to/backup-dir /dev/sdXn}"
DEV="${3:?usage: restore /path/to/backup-dir /dev/sdXn}"
[ -b "$DEV" ] || { echo "$DEV is not a block device"; exit 1; }
TAR=$(ls -t "$DIR"/s26-persistence-*.tar 2>/dev/null | head -1)
[ -n "$TAR" ] || { echo "no s26-persistence-*.tar in $DIR"; exit 1; }
echo "Verifying backup archive checksum..."
( cd "$DIR" && sha256sum -c "$(basename "$TAR").sha256" ) || {
    echo "ERROR: backup archive checksum failed. Nothing restored."; exit 1; }

MNT=$(mktemp -d)
OPENED=0
cleanup() {
    mountpoint -q "$MNT" && umount "$MNT" || true
    [ "$OPENED" = "1" ] && cryptsetup close s26-restore 2>/dev/null || true
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

if cryptsetup isLuks "$DEV" 2>/dev/null; then
    echo "Unlocking $DEV (enter the S26 passphrase)..."
    cryptsetup open "$DEV" s26-restore
    OPENED=1
    TARGET=/dev/mapper/s26-restore
else
    TARGET="$DEV"
fi
LABEL=$(blkid -s LABEL -o value "$TARGET" 2>/dev/null || true)
case "$LABEL" in
    s26priv) echo "Target: S26 Private volume" ;;
    s26open) echo "Target: S26 Open volume" ;;
    *) echo "Refusing: $DEV does not hold an S26 volume (label: ${LABEL:-none})."
       echo "Restore only ever writes to 's26priv' (Private) or 's26open' (Open)."
       exit 1 ;;
esac
# A Private backup must never land on Open (and vice versa): the tar
# filename carries the version tag written at backup time.
case "$TAR" in
    *"-${LABEL}-"*) ;;
    *) echo "Refusing: backup $(basename "$TAR") is not tagged for volume '$LABEL'."
       echo "Backups are per-version; pick the matching backup file."
       exit 1 ;;
esac
mount "$TARGET" "$MNT"
[ -f "$MNT/persistence.conf" ] || { echo "Refusing: no persistence.conf on target volume"; exit 1; }

echo "Restoring $TAR -> $DEV (existing S26 data on the target will be overwritten)"
printf 'Type RESTORE to continue: '
read -r CONFIRM
[ "$CONFIRM" = "RESTORE" ] || { echo "cancelled; nothing changed"; exit 1; }
tar -C "$MNT" -xf "$TAR"
MANIFEST=$(ls -t "$DIR"/s26-persistence-*.sha256 | grep -v '\.tar\.sha256' | head -1)
if [ -n "$MANIFEST" ]; then
    echo "Verifying restored files against manifest..."
    ( cd "$MNT" && sha256sum -c "$MANIFEST" >/dev/null ) && echo "All files verified." || {
        echo "WARNING: some files failed verification; see output above."; }
fi
sync
echo "Restore complete. Boot 'S26 Universal (kiosk)' and unlock as usual."
