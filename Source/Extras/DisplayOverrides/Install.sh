#!/bin/bash
#
# Install.sh - Install Display Overrides into the APFS system volume
#
# Usage:
#   sudo ./Install.sh              # ask Internal/External, into /System
#   sudo ./Install.sh --display=internal   # N140JCA-ELK built-in panel
#   sudo ./Install.sh --display=external   # POLYTRON TV on HDMI
#   sudo ./Install.sh --display=all        # both
#   sudo ./Install.sh --yes        # no prompt (all if --display is omitted)
#   sudo ./Install.sh --library    # into /Library, no mount, no snapshot
#   sudo ./Install.sh --temp       # force /System/Volumes/Update/mnt1
#   sudo ./Install.sh --mnt=/private/var/tmp/wxe-mnt   # custom mountpoint
#
# --library writes to /Library/Displays/Contents/Resources/Overrides instead of
# the sealed system volume. It needs no mount, no bless and no new snapshot.
# Whether macOS prefers that location over /System is exactly what this mode
# exists to settle: put a DIFFERENT ppmm in /Library, reboot, and measure.
#
# Mountpoint:
#   default         /System/Volumes/Update/mnt1
#                   (APFS "Update" volume, tmpfs-like, gone after reboot)
#   fallback        <this folder>/.mnt
#                   (used automatically if /System/Volumes/Update is not
#                   writable for the current user)
#
# How this works on Big Sur+ (macOS 11 .. 26):
#   / is booted from an APFS snapshot and cannot be remounted read-write.
#   `mount -uw /` fails with "Permission denied" (errno 66).
#   Instead we mount the underlying system volume (diskXsY), write there, then
#   `bless --create-snapshot` so the new snapshot becomes the next boot root.
#
# Safety:
#   - validates every plist before touching the system
#   - never leaves the system volume mounted read-write on failure
#   - verifies the new snapshot (mounted read-only) really contains the files
#   - prints rollback instructions with the previous snapshot UUID if anything
#     after the snapshot step goes wrong
#
# The script is written for bash and re-executes itself under bash when it is
# started with sh/sh-c or zsh, so "sudo sh Install.sh" also works.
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
# /System/Volumes/Update is tmpfs-like: mnt1 disappears on reboot, which is
# what we want. If it is not writable we fall back to a folder in the project.
TEMP_MNT="/System/Volumes/Update/mnt1"
PROJECT_MNT="${SRC_DIR}/.mnt"
MNT="${PROJECT_MNT}"
MNT_OVERRIDE=""
OVR_REL="System/Library/Displays/Contents/Resources/Overrides"

ASSUME_YES=0
USE_LIBRARY=0
DISPLAY_CHOICE=""
for arg in "$@"; do
    case "${arg}" in
        --yes|-y) ASSUME_YES=1 ;;
        --library) USE_LIBRARY=1 ;;
        --display=*) DISPLAY_CHOICE="${arg#--display=}" ;;
        --mnt=*) MNT_OVERRIDE="${arg#--mnt=}" ;;
        --temp) MNT_OVERRIDE="${TEMP_MNT}" ;;
        --help|-h) sed -n '2,42p' "${BASH_SOURCE[0]}"; exit 0 ;;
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
        echo "${RED}--- INSTALL STOPPED AFTER THE SYSTEM WAS TOUCHED ---${NC}"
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
[[ "$(id -u)" -eq 0 ]] || die "must be run as root. Use: sudo ./Install.sh"

if [[ -z "${BASH_VERSION:-}" ]]; then
    die "this script uses bash features. Do not run it with sh/ash.
     Use:  sudo ./Install.sh        (or)  sudo bash ./Install.sh"
fi

# `sh script.sh` on macOS runs bash in posix mode, which silently disables
# here-strings, arrays and process substitution. Refuse to run that way.
if shopt -oq posix 2>/dev/null; then
    die "running in POSIX mode (e.g. 'sh ./Install.sh'). Use: sudo ./Install.sh"
fi

# bless lives in /usr/sbin on macOS 26 (Tahoe); /sbin/bless does not exist
for tool in /usr/sbin/bless /usr/sbin/diskutil /sbin/mount /sbin/umount /usr/bin/plutil; do
    [[ -x "${tool}" ]] || die "required tool missing: ${tool}"
done

csrutil status 2>/dev/null | grep -q 'Filesystem Protections: disabled' \
    || die "SIP filesystem protections are enabled. Disable them first (csrutil disable, then reboot from recovery)."

# `csrutil status` does NOT print Authenticated Root on macOS 26 (Tahoe), so it
# must be queried with its own subcommand instead of being grepped out of the
# main status output.
csrutil authenticated-root status 2>/dev/null | grep -q 'status: disabled' \
    || die "Authenticated Root is enabled ('$(csrutil authenticated-root status 2>&1)'). Run 'csrutil authenticated-root disable' in Recovery and reboot."

# --------------------------------------------------------------- display ---
if [[ -z "${DISPLAY_CHOICE}" ]]; then
    if [[ ${ASSUME_YES} -eq 1 || ! -t 0 ]]; then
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

# ------------------------------------------------------------- validation ---
info "Validating override files"
for vendor in "${VENDOR_DIRS[@]}"; do
    vname="$(basename "${vendor}")"
    vhex="${vname#DisplayVendorID-}"
    [[ "${vhex}" =~ ^[0-9a-fA-F]+$ ]] || die "${vname}: folder name is not DisplayVendorID-<hex>"

    shopt -s nullglob
    files=("${vendor}"/DisplayProductID-*)
    shopt -u nullglob
    [[ ${#files[@]} -gt 0 ]] || die "${vname}: contains no DisplayProductID-* files"

    for f in "${files[@]}"; do
        fname="$(basename "${f}")"
        phex="${fname#DisplayProductID-}"
        [[ "${phex}" =~ ^[0-9a-fA-F]+$ ]] || die "${fname}: file name is not DisplayProductID-<hex>"
        plutil -lint "${f}" >/dev/null || die "${f}: invalid plist"
        vid=$(/usr/libexec/PlistBuddy -c 'Print :DisplayVendorID' "${f}" 2>/dev/null)
        pid=$(/usr/libexec/PlistBuddy -c 'Print :DisplayProductID' "${f}" 2>/dev/null)
        [[ "${vid}" == "$((16#${vhex}))" ]] \
            || die "${fname}: DisplayVendorID=${vid} does not match folder ${vname} ($((16#${vhex})))"
        [[ "${pid}" == "$((16#${phex}))" ]] \
            || die "${fname}: DisplayProductID=${pid} does not match filename ($((16#${phex})))"
        echo "      ${vname}/${fname}: vendor=${vid} product=${pid} plist OK"
    done
done
ok "all override files are valid"

# --------------------------------------------------------------- library mode --
# IOKit is reported to search /Library before /System. Writing there needs no
# mount of the sealed volume and no snapshot, so a mismatch between the two
# locations can be measured directly.
if [[ ${USE_LIBRARY} -eq 1 ]]; then
    LIB_ROOT="/Library/Displays/Contents/Resources/Overrides"

    echo
    echo "Install plan (/Library mode - no mount, no snapshot):"
    for vendor in "${VENDOR_DIRS[@]}"; do
        echo "  ${vendor}/  ->  ${LIB_ROOT}/$(basename "${vendor}")/"
    done
    echo "  /System is NOT modified by this mode"
    if [[ ${ASSUME_YES} -eq 0 ]]; then
        read -r -p "Continue? [y/N] " answer
        case "${answer}" in y|Y|yes|YES) ;; *) echo "Aborted."; exit 1 ;; esac
    fi

    mkdir -p "${LIB_ROOT}" || die "cannot create ${LIB_ROOT}"
    chown root:wheel "${LIB_ROOT}" 2>/dev/null || true
    chmod 755 "${LIB_ROOT}"

    for vendor in "${VENDOR_DIRS[@]}"; do
        vname="$(basename "${vendor}")"
        info "installing ${vname} into ${LIB_ROOT}"
        mkdir -p "${LIB_ROOT}/${vname}" || die "cannot create ${LIB_ROOT}/${vname}"
        cp -R "${vendor}/." "${LIB_ROOT}/${vname}/" || die "copy of ${vname} failed"
        find "${LIB_ROOT}/${vname}" -name '.DS_Store' -delete 2>/dev/null || true
        chown -R root:wheel "${LIB_ROOT}/${vname}" || die "chown failed"
        find "${LIB_ROOT}/${vname}" -type d -exec chmod 755 {} + || die "chmod 755 failed"
        find "${LIB_ROOT}/${vname}" -type f -exec chmod 644 {} + || die "chmod 644 failed"
        xattr -cr "${LIB_ROOT}/${vname}" 2>/dev/null || true

        shopt -s nullglob
        for f in "${LIB_ROOT}/${vname}"/DisplayProductID-*; do
            plutil -lint "${f}" >/dev/null || die "${f} is invalid after copy"
            echo "      $(basename "${f}"): ppmm=$(plutil -extract target-default-ppmm raw "${f}" 2>/dev/null || echo none)"
        done
        shopt -u nullglob
    done

    echo
    ok "installed into ${LIB_ROOT}"
    echo "   /System copy, if present, is unchanged. Compare the two:"
    for vendor in "${VENDOR_DIRS[@]}"; do
        vname="$(basename "${vendor}")"
        for f in "${vendor}"/DisplayProductID-*; do
            fname="$(basename "${f}")"
            lib_v=$(plutil -extract target-default-ppmm raw "${LIB_ROOT}/${vname}/${fname}" 2>/dev/null || echo none)
            sys_v=$(plutil -extract target-default-ppmm raw "/System/Library/Displays/Contents/Resources/Overrides/${vname}/${fname}" 2>/dev/null || echo none)
            echo "     ${vname}/${fname}:"
            echo "       /Library ppmm = ${lib_v}"
            echo "       /System  ppmm = ${sys_v}"
        done
    done
    echo
    echo "   Reboot, then measure which value macOS actually used:"
    echo "     ./SetPpm.py --measure <the /Library value>"
    exit 0
fi

# ------------------------------------------------------------- root volume --
ROOT_ID="$(/usr/sbin/diskutil info -plist / | /usr/bin/plutil -extract DeviceIdentifier raw - 2>/dev/null)"
[[ -n "${ROOT_ID}" ]] || die "cannot determine root volume identifier"
if [[ "${ROOT_ID}" =~ s[0-9]+s[0-9]+$ ]]; then
    ROOT_ID="${ROOT_ID%??}"     # disk1s5s1 -> disk1s5 (booted from snapshot)
fi
info "root system volume: ${ROOT_ID}"

OLD_SNAPSHOT_NAME="$(/usr/sbin/diskutil info -plist / | /usr/bin/plutil -extract APFSSnapshotName raw - 2>/dev/null)"
OLD_SNAPSHOT_UUID="$(/usr/sbin/diskutil info -plist / | /usr/bin/plutil -extract APFSSnapshotUUID raw - 2>/dev/null)"
[[ -n "${OLD_SNAPSHOT_NAME}" ]] || die "cannot determine current root snapshot - refusing to continue"
info "current root snapshot: ${OLD_SNAPSHOT_NAME}"
[[ -n "${OLD_SNAPSHOT_UUID}" ]] && info "current snapshot UUID:  ${OLD_SNAPSHOT_UUID}"

echo
echo "Install plan:"
for vendor in "${VENDOR_DIRS[@]}"; do
    echo "  ${vendor}/  ->  /${OVR_REL}/$(basename "${vendor}")/"
done
echo "  mountpoint: ${MNT}"
echo "  then: bless --create-snapshot  (new snapshot becomes next boot root)"
if [[ ${ASSUME_YES} -eq 0 ]]; then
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

# -------------------------------------------------------------------- copy --
# no backup copy is kept: the source of truth is this project folder
for vendor in "${VENDOR_DIRS[@]}"; do
    vname="$(basename "${vendor}")"
    info "installing ${vname}"
    mkdir -p "${TARGET}/${vname}" || die "cannot create ${TARGET}/${vname}"
    cp -R "${vendor}/." "${TARGET}/${vname}/" || die "copy of ${vname} failed"
    find "${TARGET}/${vname}" -name '.DS_Store' -delete

    # ownership / permissions only on our own folder, never on Apple's
    chown -R root:wheel "${TARGET}/${vname}" || die "chown failed on ${vname}"
    find "${TARGET}/${vname}" -type d -exec chmod 755 {} + || die "chmod 755 failed on ${vname}"
    find "${TARGET}/${vname}" -type f -exec chmod 644 {} + || die "chmod 644 failed on ${vname}"
    xattr -cr "${TARGET}/${vname}" 2>/dev/null || true

    # re-validate what actually landed on the system volume
    shopt -s nullglob
    for f in "${TARGET}/${vname}"/DisplayProductID-*; do
        plutil -lint "${f}" >/dev/null || die "${f} is invalid after copy"
    done
    shopt -u nullglob
done
ok "files copied and validated on the system volume"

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

SNAPSHOTS_BEFORE="$(/usr/sbin/diskutil apfs listsnapshots / | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | sort -u)"

info "creating APFS snapshot (this can take a few seconds)"
if ! /usr/sbin/bless --folder "${MNT}/System/Library/CoreServices" --bootefi --create-snapshot; then
    warn "files are on the system volume, but the snapshot was NOT created"
    warn "=> nothing changes after reboot unless ./Install.sh succeeds"
    die "bless --create-snapshot failed (old snapshot is untouched)"
fi
SNAPSHOT_DONE=1

SNAPSHOTS_AFTER="$(/usr/sbin/diskutil apfs listsnapshots / | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | sort -u)"
read -r NEW_UUID NEW_NAME <<< "$(root_snapshot)"

if [[ -z "${NEW_UUID}" ]]; then
    warn "cannot read the 'Will root to' snapshot; listing the tail of the snapshot table"
    /usr/sbin/diskutil apfs listsnapshots / | tail -6
    die "the boot snapshot could not be confirmed - do not reboot blindly"
fi
if [[ "${NEW_UUID}" == "${OLD_SNAPSHOT_UUID}" ]]; then
    die "bless reported success but the boot snapshot is still ${OLD_SNAPSHOT_NAME}"
fi
if ! grep -qx "${NEW_UUID}" <<< "${SNAPSHOTS_AFTER}"; then
    die "bless reported a snapshot that does not exist: ${NEW_UUID}"
fi
if grep -qx "${NEW_UUID}" <<< "${SNAPSHOTS_BEFORE}"; then
    warn "the boot snapshot ${NEW_UUID} already existed before this run"
fi
ok "new boot snapshot: ${NEW_NAME:-<unknown name>} ${NEW_UUID}"

# --------------------------------------------------------- verify snapshot --
# `/` still shows the OLD snapshot until reboot, so the only honest check is to
# mount the freshly created snapshot read-only and look inside it.
VERIFY_MNT="/private/var/tmp/wxe-verify"
info "mounting the new snapshot read-only to verify its contents"
mkdir -p "${VERIFY_MNT}"
SNAP_MOUNTED=0
if [[ -n "${NEW_NAME}" ]]; then
    if /sbin/mount_apfs -o ro -s "${NEW_NAME}" "/dev/${ROOT_ID}" "${VERIFY_MNT}" 2>/dev/null; then
        SNAP_MOUNTED=1
    elif /sbin/mount -t apfs -o ro -s "${NEW_NAME}" "/dev/${ROOT_ID}" "${VERIFY_MNT}" 2>/dev/null; then
        SNAP_MOUNTED=1
    fi
fi

if [[ ${SNAP_MOUNTED} -eq 1 ]]; then
    for vendor in "${VENDOR_DIRS[@]}"; do
        vname="$(basename "${vendor}")"
        if [[ -d "${VERIFY_MNT}/${OVR_REL}/${vname}" ]]; then
            ok "${vname} is present inside the new snapshot"
        else
            /sbin/umount "${VERIFY_MNT}" 2>/dev/null || true
            rmdir "${VERIFY_MNT}" 2>/dev/null || true
            die "${vname} is missing from the new snapshot ${NEW_NAME}.
     Do not reboot. The old snapshot ${OLD_SNAPSHOT_NAME} is still intact;
     select it again with:
       sudo bless --folder <mount>/System/Library/CoreServices --bootefi --snapshotname ${OLD_SNAPSHOT_NAME} --create-snapshot"
        fi
    done
    /sbin/umount "${VERIFY_MNT}" 2>/dev/null || warn "could not unmount ${VERIFY_MNT}"
else
    warn "could not mount the new snapshot read-only - skipping the content check"
fi
rmdir "${VERIFY_MNT}" 2>/dev/null || true

# ------------------------------------------------------------- unmount root --
info "unmounting ${MNT}"
/sbin/umount "${MNT}" || die "failed to unmount ${MNT}"
WE_MOUNTED=0

mount | grep -q ' on / (apfs, sealed' \
    || warn "/ is no longer the sealed read-only snapshot - check 'mount | grep \" on / \"'"

echo
ok "Install complete. Reboot to apply the display overrides."
echo "   (until reboot, / still shows the previous snapshot - that is expected)"
echo "   rollback if the display is broken after reboot:"
echo "     sudo ./Uninstall.sh --force"
