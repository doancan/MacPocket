#!/bin/bash
# Called by build-app.sh before the app is signed. Builds the System Data and Mac Status widgets and embeds them as one
# WidgetKit extension. It is sandboxed and can only read the two files the app writes for it, so it needs no
# provisioning profile.
set -euo pipefail
macpocket_root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$macpocket_root"
macpocket_widget_app="$1"
macpocket_widget_configuration="$2"
macpocket_widget_identity="$3"
macpocket_widget_variant="${4:-release}"
# shellcheck source=scripts/build/link-flags.sh
source "$macpocket_root/scripts/build/link-flags.sh"
swift build -c "$macpocket_widget_configuration" --product MacPocketWidget "${macpocket_link_flags[@]}"
macpocket_widget_bin="$(swift build -c "$macpocket_widget_configuration" --show-bin-path)"
macpocket_widget_bundle="$macpocket_widget_app/Contents/PlugIns/MacPocketWidget.appex"
rm -rf "$macpocket_widget_bundle"
mkdir -p "$macpocket_widget_bundle/Contents/MacOS" "$macpocket_widget_bundle/Contents/Resources"
install -m 755 "$macpocket_widget_bin/MacPocketWidget" "$macpocket_widget_bundle/Contents/MacOS/MacPocketWidget"
macpocket_widget_entitlements="$macpocket_root/.build/widget-$macpocket_widget_variant.entitlements"
python3 - "$macpocket_widget_bundle/Contents/Info.plist" "$macpocket_widget_variant" "$macpocket_widget_entitlements" <<'PY'
import pathlib, plistlib, sys
info = plistlib.loads(pathlib.Path('Resources/Widget/Info.plist').read_bytes())
host = plistlib.loads(pathlib.Path('Resources/Info.plist').read_bytes())
for key in ('CFBundleVersion', 'CFBundleShortVersionString'):
    info[key] = host[key]
entitlements = pathlib.Path('Resources/Widget/MacPocketWidget.entitlements').read_text()
if sys.argv[2] == 'dev':
    # An extension's identifier must start with its app's; its readable file sits in MacPocket Dev's folder.
    info['CFBundleIdentifier'] = info['CFBundleIdentifier'].replace('com.doancan.MacPocket', 'com.doancan.MacPocket.dev', 1)
    entitlements = entitlements.replace('/Application Support/MacPocket/', '/Application Support/MacPocket Dev/')
pathlib.Path(sys.argv[1]).write_bytes(plistlib.dumps(info))
pathlib.Path(sys.argv[3]).write_text(entitlements)
PY
for macpocket_widget_lproj in Resources/Widget/*.lproj; do
    [ -d "$macpocket_widget_lproj" ] || continue
    macpocket_widget_lproj_dest="$macpocket_widget_bundle/Contents/Resources/$(basename "$macpocket_widget_lproj")"
    mkdir -p "$macpocket_widget_lproj_dest"
    for macpocket_widget_table in "$macpocket_widget_lproj"/*; do
        plutil -lint "$macpocket_widget_table" >/dev/null
        plutil -convert binary1 -o "$macpocket_widget_lproj_dest/$(basename "$macpocket_widget_table")" "$macpocket_widget_table"
    done
done
# What Edit Widget offers comes from this metadata, including its localized names.
./scripts/build/app-intents-metadata.sh "$macpocket_widget_configuration" MacPocketWidgetUI "$macpocket_widget_bundle/Contents/Resources" \
    SystemStatusConfigurationIntent
python3 -I - "$macpocket_widget_bundle/Contents/Resources" <<'PY'
import json, pathlib, plistlib, sys
resources = pathlib.Path(sys.argv[1])
metadata = json.loads((resources / "Metadata.appintents/extract.actionsdata").read_text())
if not metadata["actions"]["SystemStatusConfigurationIntent"].get("parameters"):
    sys.exit("error: the Mac Status widget's configuration has no parameters")
def titles(node):
    if isinstance(node, dict):
        if isinstance(node.get("key"), str):
            yield node["key"]
        for value in node.values():
            yield from titles(value)
    elif isinstance(node, list):
        for value in node:
            yield from titles(value)
english = plistlib.loads((resources / "en.lproj/Localizable.strings").read_bytes())
untranslated = sorted({title for title in titles([metadata["actions"], metadata["enums"]]) if title and title not in english})
if untranslated:
    sys.exit("error: Edit Widget texts without an English translation: " + ", ".join(untranslated))
PY
macpocket_widget_flags=(--force --sign "$macpocket_widget_identity" --entitlements "$macpocket_widget_entitlements")
if [ "$macpocket_widget_configuration" = release ]; then macpocket_widget_flags+=(--options runtime); fi
if [ "$macpocket_widget_configuration" = release ] && [ "$macpocket_widget_identity" != "-" ]; then macpocket_widget_flags+=(--timestamp); fi
codesign "${macpocket_widget_flags[@]}" "$macpocket_widget_bundle"
codesign --verify --strict "$macpocket_widget_bundle"
