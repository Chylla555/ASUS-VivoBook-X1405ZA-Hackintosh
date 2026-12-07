#!/bin/bash
# Install ASUS Control for the current user and enable its per-user login
# helpers. The preference pane is not an application, so macOS "Open at Login"
# cannot launch it; a LaunchAgent provides the equivalent background behavior.
# AsusSMC.kext lives in EFI and is never touched.
set -euo pipefail
cd "$(dirname "$0")"

PANE_NAME="ASUS Control.prefPane"
BUILT="build/$PANE_NAME"
SYSTEM=0

usage() {
    cat <<'EOF'
Usage: bash install.sh [--system]

Installs the built preference pane and starts its per-user background helpers.
They run again at every login and apply the saved settings without opening
System Settings.

Options:
      --system   Install in /Library/PreferencePanes for all users (asks for
                 administrator rights). Helpers are still configured for the
                 user running this script.
  -h, --help     Show this help.

Run bash build.sh first. AsusSMC.kext is never installed or modified here.
EOF
}

for argument in "$@"; do
    case "$argument" in
        --system) SYSTEM=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; echo "install.sh: unknown option: $argument" >&2; exit 2 ;;
    esac
done

if [ "$(id -u)" -eq 0 ]; then
    echo "install.sh: run this as your normal user, not with sudo." >&2
    echo "The pane copy will ask for administrator rights when needed." >&2
    exit 1
fi

[ -d "$BUILT" ] || { echo "install.sh: $BUILT is missing; run bash build.sh first." >&2; exit 1; }
[ -x "$BUILT/Contents/Helpers/asusctl" ] || { echo "install.sh: the built pane has no asusctl helper." >&2; exit 1; }

if [ "$SYSTEM" -eq 1 ]; then
    DEST="/Library/PreferencePanes"
    sudo mkdir -p "$DEST"
    sudo rm -rf "$DEST/$PANE_NAME"
    sudo ditto "$BUILT" "$DEST/$PANE_NAME"
    INSTALLED="$DEST/$PANE_NAME"
else
    DEST="$HOME/Library/PreferencePanes"
    mkdir -p "$DEST"
    rm -rf "$DEST/$PANE_NAME"
    ditto "$BUILT" "$DEST/$PANE_NAME"
    INSTALLED="$DEST/$PANE_NAME"
fi

# Configure the user's LaunchAgents through the pane's own CLI. This is the
# same path the pane uses, so a later pane update stays synchronized.
"$INSTALLED/Contents/Helpers/asusctl" activate

cat <<EOF

Installed: $INSTALLED

The helpers run in your login session, not before anyone logs in. macOS shows
them under System Settings > General > Login Items & Extensions, where they can
be disabled. Open ASUS Control once to choose settings; saved settings are then
re-applied at every login without opening System Settings.
EOF
