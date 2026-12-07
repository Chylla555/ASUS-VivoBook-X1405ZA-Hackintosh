#!/bin/bash
#
# Uninstall.sh - Remove Display Overrides from the APFS system volume
#
# Usage:
#   sudo ./Uninstall.sh                                     # interactive
#   sudo ./Uninstall.sh --display=internal                  # internal panel
#   sudo ./Uninstall.sh --display=external                  # HDMI TV
#   sudo ./Uninstall.sh --display=all                       # both
#   sudo ./Uninstall.sh --force                             # no prompt
#   sudo ./Uninstall.sh --temp                              # force mnt1
#   sudo ./Uninstall.sh --mnt=/private/var/tmp/wxe-mnt      # custom mountpoint
#
# Mountpoint: /System/Volumes/Update/mnt1 by default (gone after reboot),
# falls back to <this folder>/.mnt when that path is not writable.
# See Install.sh for the full explanation of the snapshot scheme.
#
# The script is written for bash and re-executes itself under bash when it is
# started with sh/sh-c or zsh, so "sudo sh Uninstall.sh" also works.
#
set -uo pipefail

# ------------------------------------------------------------------- reexec --
# zsh does not know BASH_SOURCE, and `sh script.sh` runs bash in POSIX mode
# where process substitution is a syntax error. Restart under real bash.
if [ -z "${BASH_VERSION:-}" ] || shopt -oq posix 2>/dev/null; then
    case "$(basename "${BASH:-}")" in
        bash) ;;
        *)
            for _bash in /bin/bash /usr/local/bin/bash /opt/homebrew/bin/bash; do
                [ -x "${_bash}" ] || continue
                exec "${_bash}" "$0" "$@"
            done
            echo "ERROR: this script needs bash. Run: sudo /bin/bash $0 $*" >&2
            exit 1
            ;;
    esac
fi
unset _bash 2>/dev/null || true

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
TEMP_MNT="/System/Volumes/Update/mnt1"
PROJECT_MNT="${SRC_DIR}/.mnt"
MNT="${PROJECT_MNT}"
MNT_OVERRIDE=""
OVR_REL="System/Library/Displays/Contents/Resources/Overrides"

FORCE=0
DISPLAY_CHOICE=""
for arg in "$@"; do
    case "${arg}" in
        --force|-f|--yes|-y) FORCE=1 ;;
        --display=*) DISPLAY_CHOICE="${arg#--display=}" ;;
        --mnt=*) MNT_OVERRIDE="${arg#--mnt=}" ;;
        --temp) MNT_OVERRIDE="${TEMP_MNT}" ;;
        --help|-h) sed -n '2,21p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) echo "ERROR: unknown option '${arg}'" >&2; exit 1 ;;
    esac
done

# pick the mountpoint: explicit --mnt wins, otherwise /System/Volumes/Update/mnt1
if [[ -n "${MNT_OVERRIDE}" ]]; then
    MNT="${MNT_OVERRIDE}"
elif [[ -d "$(dirname "${TEMP_MNT}")" && -w "$(dirname "${TEMP_MNT}")" ]]; then
    MNT="${TEMP_MNT}"
fi

# keep the mountpoint off the Desktop and out of anything read-only
case "${MNT}" in
    "${SRC_DIR}"/*|/System/Volumes/*|/private/var/*|/private/tmp/*|/tmp/*) ;;
    *) echo "ERROR: mountpoint '${MNT}' must be inside ${SRC_DIR}, /System/Volumes, /private/var or /private/tmp" >&2; exit 1 ;;
esac

RED=''; YEL=''; GRN=''; NC=''
if [[ -t 1 ]]; then RED=$'\033[31m'; YEL=$'\033[33m'; GRN=$'\033[32m'; NC=$'\033[0m'; fi

# No log file is written: this script must leave nothing behind.
info() { printf '%s\n' "==> $*"; }
warn() { printf '%s\n' "${YEL}WARN:${NC} $*" >&2; }
die()  { printf '%s\n' "${RED}ERROR:${NC} $*" >&2; exit 1; }
ok()   { printf '%s\n' "${GRN}OK:${NC} $*"; }

WE_MOUNTED=0
SNAPSHOT_DONE=0
OLD_SNAPSHOT_NAME=""
OLD_SNAPSHOT_UUID=""

cleanup() {
    rc=$?
    if [[ ${WE_MOUNTED} -eq 1 ]]; then
        /sbin/umount "${MNT}" 2>/dev/null && info "unmounted ${MNT}"
        WE_MOUNTED=0
    fi
    # only remove a mountpoint we created ourselves inside the project
    if [[ -d "${MNT}" && "${MNT}" == "${PROJECT_MNT}" ]] && ! mount | grep -q " on ${MNT} "; then
        /bin/rmdir "${MNT}" 2>/dev/null || true
    fi
    if [[ ${rc} -ne 0 && ( ${WE_MOUNTED} -eq 1 || ${SNAPSHOT_DONE} -eq 1 ) ]]; then
        echo
        echo "${RED}--- UNINSTALL STOPPED AFTER THE SYSTEM WAS TOUCHED ---${NC}"
        echo "  1) ${MNT} unmounted?  mount | grep '${MNT}'"
        echo "  2) / read-only?        mount | grep ' on / '"
        if [[ -n "${OLD_SNAPSHOT_NAME}" ]]; then
            echo "  3) previous working snapshot: ${OLD_SNAPSHOT_NAME} ${OLD_SNAPSHOT_UUID}"
            echo "     if the machine boots into a broken snapshot, recreate the old one with:"
            echo "       sudo bless --folder <mount>/System/Library/CoreServices --bootefi \\"
            echo "            --snapshotname ${OLD_SNAPSHOT_NAME} --create-snapshot"
        fi
    fi
}
trap cleanup EXIT

# ---------------------------------------------------------------- preflight --
[[ "$(id -u)" -eq 0 ]] || die "must be run as root. Use: sudo ./Uninstall.sh"

if [[ -z "${BASH_VERSION:-}" ]]; then
    die "this script uses bash features. Do not run it with sh/ash.
     Use:  sudo ./Uninstall.sh      (or)  sudo bash ./Uninstall.sh"
fi

# `sh script.sh` on macOS runs bash in posix mode, which silently disables
# here-strings, arrays and process substitution. Refuse to run that way.
if shopt -oq posix 2>/dev/null; then
    die "running in POSIX mode (e.g. 'sh ./Uninstall.sh'). Use: sudo ./Uninstall.sh"
fi

# bless lives in /usr/sbin on macOS 26 (Tahoe); /sbin/bless does not exist
for tool in /usr/sbin/bless /usr/sbin/diskutil /sbin/mount /sbin/umount; do
    [[ -x "${tool}" ]] || die "required tool missing: ${tool}"
done

csrutil status 2>/dev/null | grep -q 'Filesystem Protections: disabled' \
    || die "SIP filesystem protections are enabled. Disable them first."

# `csrutil status` does NOT print Authenticated Root on macOS 26 (Tahoe), so it
# must be queried with its own subcommand instead of being grepped out of the
# main status output.
csrutil authenticated-root status 2>/dev/null | grep -q 'status: disabled' \
    || die "Authenticated Root is enabled ('$(csrutil authenticated-root status 2>&1)'). Run 'csrutil authenticated-root disable' in Recovery and reboot."

# --------------------------------------------------------------- display ---
if [[ -z "${DISPLAY_CHOICE}" ]]; then
    if [[ ${FORCE} -eq 1 || ! -t 0 ]]; then
        DISPLAY_CHOICE=all
        info "no --display given, using every display"
    else
        echo
        echo "Which display?"
        echo "  1. Internal  built-in panel"
        echo "  2. External  HDMI"
        echo "  3. Both"
        while true; do
            read -r -p "number: " answer
            case "${answer}" in
                1) DISPLAY_CHOICE=internal; break ;;
                2) DISPLAY_CHOICE=external; break ;;
                3) DISPLAY_CHOICE=all; break ;;
                *) echo "  enter 1, 2 or 3" ;;
            esac
        done
    fi
fi

case "${DISPLAY_CHOICE}" in
    internal|dae) VENDOR_DIRS=("${SRC_DIR}/DisplayVendorID-dae") ;;
    external|4194|hdmi) VENDOR_DIRS=("${SRC_DIR}/DisplayVendorID-4194") ;;
    all|both) VENDOR_DIRS=("${SRC_DIR}"/DisplayVendorID-*) ;;
    *) die "unknown display '${DISPLAY_CHOICE}' (use internal, external or all)" ;;
esac
[[ ${#VENDOR_DIRS[@]} -gt 0 ]] || die "selected display folder not found in ${SRC_DIR}"
for vendor in "${VENDOR_DIRS[@]}"; do
    [[ -d "${vendor}" ]] || die "selected display folder does not exist: ${vendor}"
done

ROOT_ID="$(/usr/sbin/diskutil info -plist / | /usr/bin/plutil -extract DeviceIdentifier raw - 2>/dev/null)"
[[ -n "${ROOT_ID}" ]] || die "cannot determine root volume identifier"
if [[ "${ROOT_ID}" =~ s[0-9]+s[0-9]+$ ]]; then
    ROOT_ID="${ROOT_ID%??}"     # disk1s5s1 -> disk1s5
fi

OLD_SNAPSHOT_NAME="$(/usr/sbin/diskutil info -plist / | /usr/bin/plutil -extract APFSSnapshotName raw - 2>/dev/null)"
OLD_SNAPSHOT_UUID="$(/usr/sbin/diskutil info -plist / | /usr/bin/plutil -extract APFSSnapshotUUID raw - 2>/dev/null)"
[[ -n "${OLD_SNAPSHOT_NAME}" ]] || die "cannot determine current root snapshot - refusing to continue"

echo "Removal plan (system volume ${ROOT_ID}, snapshot ${OLD_SNAPSHOT_NAME}):"
for vendor in "${VENDOR_DIRS[@]}"; do
    echo "  /${OVR_REL}/$(basename "${vendor}")"
done
echo "  mountpoint: ${MNT}"

if [[ ${FORCE} -eq 0 ]]; then
    read -r -p "Continue? [y/N] " answer
    case "${answer}" in y|Y|yes|YES) ;; *) echo "Aborted."; exit 1 ;; esac
fi

# --------------------------------------------------------------- mount rw ---
if mount | grep -q " on ${MNT} "; then
    info "${MNT} already mounted, reusing it"
else
    info "mounting ${ROOT_ID} at ${MNT}"
    [[ -d "${MNT}" ]] || mkdir -p "${MNT}" || die "cannot create ${MNT}"
    /sbin/mount -o nobrowse -t apfs "/dev/${ROOT_ID}" "${MNT}" \
        || die "failed to mount /dev/${ROOT_ID} at ${MNT} (is SIP really disabled?)"
    WE_MOUNTED=1
fi
[[ -f "${MNT}/System/Library/CoreServices/SystemVersion.plist" ]] \
    || die "${MNT} does not contain a macOS system"

TARGET="${MNT}/${OVR_REL}"
[[ -d "${TARGET}" ]] || die "${TARGET} does not exist"

# ----------------------------------------------------------------- remove ---
# no backup copy is kept: the override folder lives in this project, so it can
# always be reinstalled with ./Install.sh
for vendor in "${VENDOR_DIRS[@]}"; do
    vname="$(basename "${vendor}")"
    if [[ -d "${TARGET}/${vname}" ]]; then
        rm -rf "${TARGET:?}/${vname}" || die "failed to remove ${TARGET}/${vname}"
        info "removed ${vname}"
    else
        warn "${vname} is not installed, skipping"
    fi
done

# ---------------------------------------------------------------- snapshot --
# prints "<uuid> <name>" of the snapshot marked "Will root to" (empty if none)
root_snapshot() {
    /usr/sbin/diskutil apfs listsnapshots / | awk '
        function isuuid(s, t, n) { t = s; n = gsub(/-/, "-", t); return (n == 4 && length(t) == 36) }
        /-- / { u = $2; sub(/^.*-- /, "", $0); u = $0; name = "" }
        { for (i = 1; i <= NF; i++) if (isuuid($i)) u = $i }
        /Name:/ { name = $2 }
        /Will root to/ { print u, name; exit }'
}

info "creating APFS snapshot (this can take a few seconds)"
/usr/sbin/bless --folder "${MNT}/System/Library/CoreServices" --bootefi --create-snapshot \
    || die "bless --create-snapshot failed (old snapshot untouched, but files were removed from the system volume)"
SNAPSHOT_DONE=1

read -r NEW_UUID NEW_NAME <<< "$(root_snapshot)"
if [[ -z "${NEW_UUID}" ]]; then
    warn "cannot read the 'Will root to' snapshot; listing the tail of the snapshot table"
    /usr/sbin/diskutil apfs listsnapshots / | tail -6
    die "the boot snapshot could not be confirmed - do not reboot blindly"
fi
if [[ "${NEW_UUID}" == "${OLD_SNAPSHOT_UUID}" ]]; then
    die "bless reported success but the boot snapshot is still ${OLD_SNAPSHOT_NAME}"
fi
ok "new boot snapshot: ${NEW_NAME:-<unknown name>} ${NEW_UUID}"

# ------------------------------------------------------------- verify live --
info "unmounting ${MNT}"
/sbin/umount "${MNT}" || die "failed to unmount ${MNT}"
WE_MOUNTED=0

mount | grep -q ' on / (apfs, sealed' \
    || warn "/ is no longer the sealed read-only snapshot - check 'mount | grep \" on / \"'"

for vendor in "${VENDOR_DIRS[@]}"; do
    vname="$(basename "${vendor}")"
    if [[ -d "/${OVR_REL}/${vname}" ]]; then
        warn "${vname} is still visible under / - expected, / runs the OLD snapshot until reboot"
    else
        ok "${vname} is already gone from the live root"
    fi
done

echo
ok "Uninstall complete. Reboot to apply."
