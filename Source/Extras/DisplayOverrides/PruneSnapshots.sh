#!/bin/bash
# PruneSnapshots.sh - delete old com.apple.bless.* APFS snapshots
#
#   ./PruneSnapshots.sh             -> list only (deletes nothing)
#   sudo ./PruneSnapshots.sh -y     -> actually delete
#   sudo ./PruneSnapshots.sh -y 3   -> keep the 3 newest snapshots
#
# The snapshot currently used for boot is NEVER deleted.
#
# Why the system volume is mounted:
#   `diskutil apfs deleteSnapshot` refuses to work while the volume is mounted
#   as a snapshot ("Error: -69529: Unable to delete the given APFS Snapshot").
#   The volume behind the snapshot must be mounted, so this script mounts
#   /dev/diskXsY at /System/Volumes/Update/mnt1, deletes there, then unmounts.

N=${2:-2}
MNT="/System/Volumes/Update/mnt1"

case "$N" in
    ''|*[!0-9]*) echo "ERROR: count must be a number, e.g.: -y 3"; exit 1 ;;
esac

MOUNTED_BY_US=0
cleanup() {
    if [ "$MOUNTED_BY_US" = "1" ]; then
        umount "$MNT" 2>/dev/null && echo "unmounted $MNT"
    fi
}
trap cleanup EXIT

# volume behind the boot snapshot: disk1s5s1 -> disk1s5
ROOT_ID=$(diskutil info -plist / | plutil -extract DeviceIdentifier raw - 2>/dev/null)
case "$ROOT_ID" in
    *s[0-9]s[0-9]) ROOT_ID=${ROOT_ID%??} ;;
esac
[ -n "$ROOT_ID" ] || { echo "ERROR: cannot determine the root volume."; exit 1; }

SNAPS=$(diskutil apfs listsnapshots /)

ACTIVE=$(printf '%s\n' "$SNAPS" | awk '
    /^\+-- / {u=$2}
    /Will root to/ {print u; exit}')
[ -n "$ACTIVE" ] || { echo "ERROR: cannot read the active snapshot, aborting."; exit 1; }

# three columns: uuid, xid, name - only com.apple.bless.*, newest first
LIST=$(printf '%s\n' "$SNAPS" | awk '
    function flush() { if (u != "" && n ~ /^com\.apple\.bless\./) print u "\t" x "\t" n }
    /^\+-- / { flush(); sub(/^\+-- /,""); u=$1; x=""; n=""; next }
    /Name:/  { sub(/^[| ]*Name:[ \t]*/,""); n=$0; sub(/[ \t]+$/,"",n); next }
    /XID:/   { sub(/^[| ]*XID:[ \t]*/,""); x=$0; sub(/[ \t].*/,"",x); next }
    END { flush() }
' | sort -t"	" -k2,2nr)

[ -n "$LIST" ] || { echo "No bless snapshots found."; exit 0; }

DELETE=$(printf '%s\n' "$LIST" | tail -n +$((N+1)) | grep -v "$ACTIVE")

echo "Active boot snapshot: $ACTIVE"
echo
echo "Kept (${N} newest):"
printf '%s\n' "$LIST" | head -n "$N" | awk -F"\t" '{printf "  %s  %s\n", $1, $3}'
echo
if [ -z "$DELETE" ]; then
    echo "Nothing to delete."
    exit 0
fi
echo "Will be deleted:"
printf '%s\n' "$DELETE" | awk -F"\t" '{printf "  %s  %s\n", $1, $3}'
echo

[ "$1" = "-y" ] || { echo "(dry run - add -y to delete)"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "ERROR: root required: sudo $0 -y"; exit 1; }

# mount the underlying volume, otherwise deleteSnapshot refuses (-69529)
if mount | grep -q " on $MNT "; then
    echo "==> $MNT already mounted, reusing it"
else
    echo "==> mounting $ROOT_ID at $MNT"
    mkdir -p "$MNT" || { echo "ERROR: cannot create $MNT"; exit 1; }
    if ! mount -o nobrowse -t apfs "/dev/$ROOT_ID" "$MNT"; then
        echo "ERROR: failed to mount /dev/$ROOT_ID"
        exit 1
    fi
    MOUNTED_BY_US=1
fi

OK=0
FAIL=0
printf '%s\n' "$DELETE" | awk -F"\t" '{print $1}' | while read -r u; do
    if diskutil apfs deleteSnapshot "$MNT" -uuid "$u" >/dev/null 2>&1; then
        echo "deleted: $u"
    else
        echo "FAILED : $u"
        diskutil apfs deleteSnapshot "$MNT" -uuid "$u" 2>&1 | tail -1
    fi
done

echo
echo "Remaining snapshots:"
diskutil apfs listsnapshots / | grep -c '^+--'
