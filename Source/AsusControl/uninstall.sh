#!/bin/bash
# Remove ASUS Control from this Mac: the login agent, its launchd job, the
# saved settings and the preference pane. AsusSMC.kext is not touched; it
# lives in EFI and must be removed there deliberately.
set -euo pipefail

LABEL="com.samuelnotfound.AsusControl.Agent"
MEDIA_LABEL="com.samuelnotfound.AsusControl.MediaKeys"
PANE_NAME="ASUS Control.prefPane"

KEEP_SETTINGS=0
ASSUME_YES=0
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: bash uninstall.sh [options]

Removes the ASUS Control preference pane, its login agent and saved settings.

Options:
  -y, --yes           Do not ask for confirmation (for scripted use).
      --keep-settings Keep settings.json in Application Support.
      --dry-run       Show what would be removed, change nothing.
  -h, --help          Show this help.

The installed AsusSMC.kext is never modified.
EOF
}

die() { printf 'uninstall.sh: %s\n' "$*" >&2; exit 1; }
note() { printf '%s\n' "$*"; }

for argument in "$@"; do
    case "$argument" in
        -y|--yes) ASSUME_YES=1 ;;
        --keep-settings) KEEP_SETTINGS=1 ;;
        --dry-run) DRY_RUN=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $argument" ;;
    esac
done

# Work with the invoking user even when the script itself runs through sudo.
if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
    TARGET_USER="$SUDO_USER"
    TARGET_HOME="$(dscl . -read "/Users/$SUDO_USER" NFSHomeDirectory | awk '{print $2}')"
else
    TARGET_USER="$(id -un)"
    TARGET_HOME="$HOME"
fi
TARGET_UID="$(id -u "$TARGET_USER")"
[ -n "$TARGET_HOME" ] && [ -d "$TARGET_HOME" ] || die "cannot resolve the home directory for $TARGET_USER"

SYSTEM_PANE="/Library/PreferencePanes/$PANE_NAME"
USER_PANE="$TARGET_HOME/Library/PreferencePanes/$PANE_NAME"
SUPPORT="$TARGET_HOME/Library/Application Support/AsusControl"
AGENT_PLIST="$TARGET_HOME/Library/LaunchAgents/$LABEL.plist"
MEDIA_PLIST="$TARGET_HOME/Library/LaunchAgents/$MEDIA_LABEL.plist"
DOMAIN="gui/$TARGET_UID"
SERVICE="$DOMAIN/$LABEL"
MEDIA_SERVICE="$DOMAIN/$MEDIA_LABEL"

ASUSCTL=""
for candidate in "$SYSTEM_PANE" "$USER_PANE"; do
    if [ -x "$candidate/Contents/Helpers/asusctl" ]; then
        ASUSCTL="$candidate/Contents/Helpers/asusctl"
        break
    fi
done

note "This will remove, for user $TARGET_USER:"
if [ -e "$SYSTEM_PANE" ]; then note "  pane     $SYSTEM_PANE"; fi
if [ -e "$USER_PANE" ]; then note "  pane     $USER_PANE"; fi
if [ -e "$AGENT_PLIST" ]; then note "  agent    $AGENT_PLIST"; fi
if [ -e "$MEDIA_PLIST" ]; then note "  media    $MEDIA_PLIST"; fi
if [ -e "$SUPPORT" ]; then note "  data     $SUPPORT"; fi
if [ ! -e "$SYSTEM_PANE" ] && [ ! -e "$USER_PANE" ] && [ ! -e "$AGENT_PLIST" ] && [ ! -e "$MEDIA_PLIST" ] && [ ! -e "$SUPPORT" ]; then
    note "Nothing is installed; nothing to do."
    exit 0
fi
note "AsusSMC.kext in EFI is not touched."

if [ "$ASSUME_YES" -eq 0 ] && [ "$DRY_RUN" -eq 0 ]; then
    [ -t 0 ] || die "refusing to remove without a terminal; re-run with --yes"
    printf 'Continue? [y/N] '
    read -r reply
    case "$reply" in y|Y|yes|YES) ;; *) note "Cancelled."; exit 0 ;; esac
fi

# The system pane needs root; ask once, before doing any work.
if [ -e "$SYSTEM_PANE" ] && [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
    if [ "$ASSUME_YES" -eq 1 ]; then
        sudo -n true 2>/dev/null || die "root is required to remove $SYSTEM_PANE; run sudo -v first"
    else
        sudo -v || die "root is required to remove $SYSTEM_PANE"
    fi
fi

run_root() {
    if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

remove_path() { # path, needs-root
    local path="$1" root="${2:-0}"
    [ -e "$path" ] || return 0
    if [ "$DRY_RUN" -eq 1 ]; then
        note "Would remove $path"
        return 0
    fi
    if [ "$root" -eq 1 ]; then run_root rm -rf -- "$path"; else rm -rf -- "$path"; fi
    note "Removed $path"
}

# The bundled utility restores a dimmed keyboard backlight and unloads the job.
if [ -n "$ASUSCTL" ] && [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -eq "$TARGET_UID" ]; then
    "$ASUSCTL" service remove >/dev/null 2>&1 || true
fi

for pair in "$SERVICE|$AGENT_PLIST|asuscontrol-agent" "$MEDIA_SERVICE|$MEDIA_PLIST|asuscontrol-mediakeys"; do
    IFS='|' read -r service plist process <<<"$pair"
    if launchctl print "$service" >/dev/null 2>&1; then
        if [ "$DRY_RUN" -eq 1 ]; then
            note "Would unload $service"
        else
            launchctl bootout "$service" >/dev/null 2>&1 || launchctl bootout "$DOMAIN" "$plist" >/dev/null 2>&1 || true
            if launchctl print "$service" >/dev/null 2>&1; then
                note "warning: the launchd job is still loaded; log out to finish"
            else
                note "Unloaded $service"
            fi
        fi
    fi
done

# A booted-out job stops on its own; clean up an orphan from an older build.
if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
    for process in asuscontrol-agent asuscontrol-mediakeys; do
        if pgrep -x "$process" >/dev/null 2>&1; then
            pkill -x "$process" >/dev/null 2>&1 || true
            note "Stopped a running $process"
        fi
    done
fi

remove_path "$AGENT_PLIST" 0
remove_path "$MEDIA_PLIST" 0

if [ -e "$SUPPORT" ]; then
    if [ "$KEEP_SETTINGS" -eq 1 ]; then
        if [ "$DRY_RUN" -eq 1 ]; then
            note "Would remove everything in $SUPPORT except settings.json"
        else
            find "$SUPPORT" -mindepth 1 -maxdepth 1 ! -name settings.json -exec rm -rf -- {} +
            note "Removed agent files from $SUPPORT (settings kept)"
        fi
    else
        remove_path "$SUPPORT" 0
    fi
fi

remove_path "$USER_PANE" 0
remove_path "$SYSTEM_PANE" 1

failures=0
if [ "$DRY_RUN" -eq 0 ]; then
    if [ -e "$AGENT_PLIST" ]; then note "warning: $AGENT_PLIST still exists"; failures=1; fi
    if [ -e "$MEDIA_PLIST" ]; then note "warning: $MEDIA_PLIST still exists"; failures=1; fi
    if [ -e "$USER_PANE" ]; then note "warning: $USER_PANE still exists"; failures=1; fi
    if [ -e "$SYSTEM_PANE" ]; then note "warning: $SYSTEM_PANE still exists"; failures=1; fi
    if [ "$KEEP_SETTINGS" -eq 0 ] && [ -e "$SUPPORT" ]; then
        note "warning: $SUPPORT still exists"; failures=1
    fi
    if launchctl print "$SERVICE" >/dev/null 2>&1; then
        note "warning: $SERVICE is still loaded"; failures=1
    fi
    if launchctl print "$MEDIA_SERVICE" >/dev/null 2>&1; then
        note "warning: $MEDIA_SERVICE is still loaded"; failures=1
    fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
    note "Dry run complete; nothing was changed."
elif [ "$failures" -ne 0 ]; then
    die "uninstall did not finish cleanly; review the warnings above"
else
    note "ASUS Control was removed. Quit System Settings if the pane is still visible."
    note "AsusSMC.kext was not touched; remove it from EFI separately if desired."
fi
