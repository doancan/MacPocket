#!/bin/bash
# Writes the App Intents metadata of one module into a bundle's Resources folder. SwiftPM does not run Xcode's
# metadata step, so the processor runs on the constant values the build already produced. Without the metadata the
# app has no Shortcuts actions and a widget no Edit Widget, with no error anywhere, so a missing piece fails here.
#   app-intents-metadata.sh <debug|release> <module> <Resources folder> <type> [<type> ...]
# Every <type> is an intent that has to be in the result.
set -euo pipefail
macpocket_root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$macpocket_root"
macpocket_intents_module="$2"
macpocket_intents_output="$3"
if [ "$1" = release ]; then macpocket_intents_config=Release; else macpocket_intents_config=Debug; fi
shift 3
# shellcheck source=scripts/build/link-flags.sh
source "$macpocket_root/scripts/build/link-flags.sh"
macpocket_intents_objects="$macpocket_root/.build/out/Intermediates.noindex/MacPocket.build/$macpocket_intents_config/$macpocket_intents_module-t.build/Objects-normal/arm64"
if ! ls "$macpocket_intents_objects"/*.swiftconstvalues >/dev/null 2>&1; then
    echo "error: App Intents const-value files not found in $macpocket_intents_objects" >&2
    exit 1
fi
macpocket_intents_work="$(mktemp -d)"
trap 'rm -rf "$macpocket_intents_work"' EXIT
ls "$macpocket_intents_objects"/*.swiftconstvalues > "$macpocket_intents_work/consts.txt"
find "$macpocket_root/Sources/$macpocket_intents_module" -name "*.swift" | sort > "$macpocket_intents_work/sources.txt"
: > "$macpocket_intents_work/none.txt"
xcrun appintentsmetadataprocessor --output "$macpocket_intents_output" \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" --module-name "$macpocket_intents_module" \
    --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --platform-family macOS --deployment-target "$macpocket_minimum_macos" --target-triple "arm64-apple-macos$macpocket_minimum_macos" \
    --source-file-list "$macpocket_intents_work/sources.txt" --swift-const-vals-list "$macpocket_intents_work/consts.txt" \
    --metadata-file-list "$macpocket_intents_work/none.txt" --static-metadata-file-list "$macpocket_intents_work/none.txt" --force >&2
python3 -I - "$macpocket_intents_output/Metadata.appintents/extract.actionsdata" "$@" <<'PY'
import json, sys
path, expected = sys.argv[1], sys.argv[2:]
try:
    actions = json.load(open(path)).get("actions") or {}
except (OSError, ValueError) as error:
    sys.exit(f"error: App Intents metadata cannot be read: {error}")
missing = [name for name in expected if name not in actions]
if missing or not actions:
    sys.exit(f"error: App Intents metadata lacks {', '.join(missing) or 'every intent'}: {path}")
PY
