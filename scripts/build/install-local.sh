#!/bin/bash
# Builds the app from the working tree and replaces the copy in ~/Applications, then relaunches it.
# The version in Resources/Info.plist is left alone; this is for trying changes before a release.
set -euo pipefail
macpocket_root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$macpocket_root"
macpocket_configuration="${1:-release}"
case "$macpocket_configuration" in debug|release) ;; *) echo "usage: install-local.sh [debug|release]" >&2; exit 1 ;; esac
# A debug build is MacPocket Dev (see build-app.sh) and installs next to the release app instead of over it.
if [ "$macpocket_configuration" = debug ]; then macpocket_variant="${MACPOCKET_VARIANT:-dev}"; else macpocket_variant="${MACPOCKET_VARIANT:-release}"; fi
export MACPOCKET_VARIANT="$macpocket_variant"
if [ "$macpocket_variant" = dev ]; then macpocket_bundle_id="com.doancan.MacPocket.dev"; macpocket_name="MacPocket Dev"
else macpocket_bundle_id="com.doancan.MacPocket"; macpocket_name="MacPocket"; fi
macpocket_target_dir="$HOME/Applications"
macpocket_target="$macpocket_target_dir/$macpocket_name.app"
macpocket_staging="$macpocket_target_dir/.$macpocket_name.app.installing"

./scripts/build/build-app.sh "$macpocket_configuration"

# Quit only a running copy of this variant: the other one (release or Dev) keeps running. "tell application id … to
# quit" would launch the app when it is not running, so ask whether it runs first.
macpocket_running() { [ "$(osascript -e "application id \"$macpocket_bundle_id\" is running" 2>/dev/null)" = true ]; }
if macpocket_running; then
    echo "quitting running $macpocket_name..." >&2
    osascript -e "tell application id \"$macpocket_bundle_id\" to quit"
    for _ in $(seq 1 50); do
        macpocket_running || break
        sleep 0.2
    done
    if macpocket_running; then
        echo "error: $macpocket_name did not quit within 10s; install aborted. Quit it manually and retry." >&2
        exit 1
    fi
fi

mkdir -p "$macpocket_target_dir"
rm -rf "$macpocket_staging"
ditto "$macpocket_root/.build/MacPocket.app" "$macpocket_staging"
codesign --verify --strict "$macpocket_staging"
rm -rf "$macpocket_target"
mv "$macpocket_staging" "$macpocket_target"
open "$macpocket_target"
echo "installed and launched: $macpocket_target ($(git rev-parse --short HEAD)$(git diff --quiet HEAD || echo '+dirty'))" >&2
