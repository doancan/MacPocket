#!/bin/bash
set -euo pipefail
macpocket_root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$macpocket_root"
macpocket_configuration="${1:-debug}"
case "$macpocket_configuration" in debug|release) ;; *) echo "usage: build-app.sh [debug|release]" >&2; exit 1 ;; esac
# Variant: "dev" packages MacPocket Dev (own bundle identifier, preferences, Application Support folder, privacy
# grants and helper; black icon with a DEV badge; no auto-update), so it runs next to the installed release app.
# Debug builds are dev and release builds are release unless MACPOCKET_VARIANT says otherwise.
if [ "$macpocket_configuration" = debug ]; then macpocket_variant="${MACPOCKET_VARIANT:-dev}"; else macpocket_variant="${MACPOCKET_VARIANT:-release}"; fi
case "$macpocket_variant" in dev|release) ;; *) echo "error: MACPOCKET_VARIANT must be dev or release" >&2; exit 1 ;; esac
if [ "$macpocket_variant" = dev ]; then
    macpocket_bundle_id="com.doancan.MacPocket.dev"
    macpocket_display_name="MacPocket Dev"
    macpocket_icon="Resources/AppIconDev.icns"
else
    macpocket_bundle_id="com.doancan.MacPocket"
    macpocket_display_name="MacPocket"
    macpocket_icon="Resources/AppIcon.icns"
fi
macpocket_helper_label="$macpocket_bundle_id.FanHelper"
echo "variant: $macpocket_variant ($macpocket_bundle_id)" >&2
# Optional, for release signing: MACPOCKET_SIGN_IDENTITY="Developer ID Application: ..."
# Optional, for notarization: MACPOCKET_NOTARY_PROFILE=<profile name from xcrun notarytool store-credentials>
# Without an explicit identity, prefer a valid Developer ID / Apple Development certificate: macOS ties
# Accessibility and Screen Recording grants to the signing identity, while ad-hoc grants reset on every build.
if [ -z "${MACPOCKET_SIGN_IDENTITY:-}" ]; then
    macpocket_valid_identities="$(security find-identity -v -p codesigning 2>/dev/null | grep -v REVOKED || true)"
    MACPOCKET_SIGN_IDENTITY="$( { grep '"Developer ID Application:' <<<"$macpocket_valid_identities"; grep '"Apple Development:' <<<"$macpocket_valid_identities"; } | head -1 | awk '{print $2}' || true)"
fi
macpocket_identity="${MACPOCKET_SIGN_IDENTITY:--}"
echo "signing identity: $macpocket_identity" >&2
# shellcheck source=scripts/build/link-flags.sh
source "$macpocket_root/scripts/build/link-flags.sh"
swift build -c "$macpocket_configuration" --product MacPocket "${macpocket_link_flags[@]}"
swift build -c "$macpocket_configuration" --product MacPocketHelper "${macpocket_link_flags[@]}"
macpocket_binary_dir="$(swift build -c "$macpocket_configuration" --show-bin-path)"
macpocket_app_dir="$macpocket_root/.build/MacPocket.app"
rm -rf "$macpocket_app_dir"
mkdir -p "$macpocket_app_dir/Contents/MacOS"
mkdir -p "$macpocket_app_dir/Contents/Resources"
install -m 755 "$macpocket_binary_dir/MacPocket" "$macpocket_app_dir/Contents/MacOS/MacPocket"
# Keep the installed executable and daemon identities used by the original setup wizard.
install -m 755 "$macpocket_binary_dir/MacPocketHelper" "$macpocket_app_dir/Contents/MacOS/MacPocketFanHelper"
# Release executables ship without their debug map and local symbols (about 60 % of the app's size, which every
# update downloads). The symbols go to .build/dSYMs first, for symbolicating crash reports.
if [ "$macpocket_configuration" = release ]; then
    macpocket_dsyms="$macpocket_root/.build/dSYMs"
    rm -rf "$macpocket_dsyms"
    mkdir -p "$macpocket_dsyms"
    dsymutil "$macpocket_binary_dir/MacPocket" -o "$macpocket_dsyms/MacPocket.dSYM"
    dsymutil "$macpocket_binary_dir/MacPocketHelper" -o "$macpocket_dsyms/MacPocketFanHelper.dSYM"
    strip -rSTx "$macpocket_app_dir/Contents/MacOS/MacPocket" "$macpocket_app_dir/Contents/MacOS/MacPocketFanHelper"
fi
mkdir -p "$macpocket_app_dir/Contents/Library/LaunchDaemons"
# The daemon's label, Mach service and owning app follow the variant (PocketIdentity.helperServiceName).
macpocket_daemon_plist="$macpocket_app_dir/Contents/Library/LaunchDaemons/$macpocket_helper_label.plist"
sed -e "s/com\.doancan\.MacPocket\.FanHelper/$macpocket_helper_label/g" \
    -e "s/<string>com\.doancan\.MacPocket<\/string>/<string>$macpocket_bundle_id<\/string>/" \
    Resources/Daemons/com.doancan.MacPocket.FanHelper.plist > "$macpocket_daemon_plist"
chmod 644 "$macpocket_daemon_plist"
plutil -lint "$macpocket_daemon_plist" >/dev/null
install -m 644 Resources/Info.plist "$macpocket_app_dir/Contents/Info.plist"
if [ "$macpocket_variant" = dev ]; then
    macpocket_info="$macpocket_app_dir/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $macpocket_bundle_id" \
        -c "Set :CFBundleName $macpocket_display_name" -c "Set :CFBundleDisplayName $macpocket_display_name" \
        -c "Delete :SUFeedURL" -c "Set :SUEnableAutomaticChecks false" \
        -c "Set :NSServices:0:NSPortName $macpocket_display_name" \
        -c "Set :NSServices:0:NSMenuItem:default Extract Archive ($macpocket_display_name)" "$macpocket_info"
    # Only the release app opens RAR archives, so the two never compete for the type. MACPOCKET_DEV_OPENS_RAR=1 lets a
    # Dev build open them too, to try a double-click.
    if [ "${MACPOCKET_DEV_OPENS_RAR:-0}" != 1 ]; then
        /usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$macpocket_info"
    fi
fi
# Sparkle (auto-update) ships as a framework next to the binary; the app loads it from Contents/Frameworks.
mkdir -p "$macpocket_app_dir/Contents/Frameworks"
ditto "$macpocket_binary_dir/Sparkle.framework" "$macpocket_app_dir/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$macpocket_app_dir/Contents/MacOS/MacPocket"
install -m 644 "$macpocket_icon" "$macpocket_app_dir/Contents/Resources/AppIcon.icns"
install -m 644 Resources/SSHManagerIcon.icns "$macpocket_app_dir/Contents/Resources/SSHManagerIcon.icns"
install -m 644 Resources/AIProviderClaude.png "$macpocket_app_dir/Contents/Resources/AIProviderClaude.png"
install -m 644 Resources/AIProviderOpenAI.png "$macpocket_app_dir/Contents/Resources/AIProviderOpenAI.png"
mkdir -p "$macpocket_app_dir/Contents/Resources/Licenses"
install -m 644 Packages/KeyboardShortcuts/license "$macpocket_app_dir/Contents/Resources/Licenses/KeyboardShortcuts.txt"
install -m 644 Packages/AIUsageKit/LICENSE "$macpocket_app_dir/Contents/Resources/Licenses/AIUsageKit.txt"
install -m 644 Sources/CCoreMark/LICENSE.md "$macpocket_app_dir/Contents/Resources/Licenses/CoreMark.txt"
install -m 644 LICENSE "$macpocket_app_dir/Contents/Resources/Licenses/MacPocket.txt"
# SwiftPM libraries can load their own resource bundles (for example the shortcut recorder's translations).
for macpocket_resource_bundle in "$macpocket_binary_dir"/*.bundle; do
    [ -d "$macpocket_resource_bundle" ] || continue
    ditto "$macpocket_resource_bundle" "$macpocket_app_dir/Contents/Resources/$(basename "$macpocket_resource_bundle")"
done
# Offline IEEE and MACLookup manufacturer databases (refresh: scripts/data/update-oui.sh and scripts/data/update-maclookup.sh).
install -m 644 Resources/oui.tsv.lzfse "$macpocket_app_dir/Contents/Resources/oui.tsv.lzfse"
install -m 644 Resources/maclookup.tsv.lzfse "$macpocket_app_dir/Contents/Resources/maclookup.tsv.lzfse"
for macpocket_lproj in Resources/*.lproj; do
    [ -d "$macpocket_lproj" ] || continue
    macpocket_lproj_dest="$macpocket_app_dir/Contents/Resources/$(basename "$macpocket_lproj")"
    mkdir -p "$macpocket_lproj_dest"
    for macpocket_table in "$macpocket_lproj"/*; do
        # Validate and ship tables in binary form, as Xcode does.
        plutil -lint "$macpocket_table" >/dev/null
        plutil -convert binary1 -o "$macpocket_lproj_dest/$(basename "$macpocket_table")" "$macpocket_table"
        chmod 644 "$macpocket_lproj_dest/$(basename "$macpocket_table")"
    done
done
# Release notes for What's New, generated from CHANGELOG.md and CHANGELOG.tr.md (which must mirror each other) into
# each language's folder. They are JSON, so they stay out of the table loop above, which converts plists.
macpocket_notes_work="$(mktemp -d)"
trap 'rm -rf "$macpocket_notes_work"' EXIT
python3 -I scripts/site/build-changelog.py --release-notes "$macpocket_notes_work" >&2
for macpocket_notes in "$macpocket_notes_work"/*.lproj/ReleaseNotes.json; do
    macpocket_notes_lproj="$(basename "$(dirname "$macpocket_notes")")"
    mkdir -p "$macpocket_app_dir/Contents/Resources/$macpocket_notes_lproj"
    install -m 644 "$macpocket_notes" "$macpocket_app_dir/Contents/Resources/$macpocket_notes_lproj/ReleaseNotes.json"
done
plutil -lint "$macpocket_app_dir/Contents/Info.plist" >/dev/null
# App Intents (Shortcuts actions): SwiftPM does not run Xcode's metadata step, so run the processor on the constant
# values the build already produced. The app would still run without them, but with no Shortcuts actions, so a bundle
# without its actions fails the build instead of shipping quietly.
if [ "$macpocket_configuration" = release ]; then macpocket_intents_config=Release; else macpocket_intents_config=Debug; fi
# The intents live in the MacPocketApp library target; the MacPocket executable target holds only the entry point.
macpocket_intents_objects="$macpocket_root/.build/out/Intermediates.noindex/MacPocket.build/$macpocket_intents_config/MacPocketApp-t.build/Objects-normal/arm64"
if ls "$macpocket_intents_objects"/*.swiftconstvalues >/dev/null 2>&1; then
    macpocket_intents_work="$(mktemp -d)"
    ls "$macpocket_intents_objects"/*.swiftconstvalues > "$macpocket_intents_work/consts.txt"
    find "$macpocket_root/Sources/MacPocketApp" -name "*.swift" | sort > "$macpocket_intents_work/sources.txt"
    : > "$macpocket_intents_work/none.txt"
    xcrun appintentsmetadataprocessor --output "$macpocket_app_dir/Contents/Resources" \
        --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" --module-name MacPocketApp \
        --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
        --platform-family macOS --deployment-target "$macpocket_minimum_macos" --target-triple "arm64-apple-macos$macpocket_minimum_macos" \
        --source-file-list "$macpocket_intents_work/sources.txt" --swift-const-vals-list "$macpocket_intents_work/consts.txt" \
        --metadata-file-list "$macpocket_intents_work/none.txt" --static-metadata-file-list "$macpocket_intents_work/none.txt" --force >&2
    rm -rf "$macpocket_intents_work"
    macpocket_actions="$macpocket_app_dir/Contents/Resources/Metadata.appintents/extract.actionsdata"
    if ! python3 -I -c 'import json, sys; sys.exit(0 if json.load(open(sys.argv[1])).get("actions") else 1)' "$macpocket_actions" 2>/dev/null; then
        echo "error: App Intents metadata has no Shortcuts actions: $macpocket_actions" >&2
        exit 1
    fi
else
    echo "error: App Intents const-value files not found in $macpocket_intents_objects; Shortcuts actions would be missing" >&2
    exit 1
fi
# The helper is signed on its own, before the app seals it into the bundle.
macpocket_helper_flags=(--force --identifier "$macpocket_helper_label" --sign "$macpocket_identity")
if [ "$macpocket_configuration" = release ]; then macpocket_helper_flags+=(--options runtime); fi
if [ "$macpocket_configuration" = release ] && [ "$macpocket_identity" != "-" ]; then macpocket_helper_flags+=(--timestamp); fi
codesign "${macpocket_helper_flags[@]}" "$macpocket_app_dir/Contents/MacOS/MacPocketFanHelper"
# Sparkle's nested code is signed inside out, as its documentation describes, before the app seals it.
macpocket_sparkle="$macpocket_app_dir/Contents/Frameworks/Sparkle.framework"
macpocket_sparkle_flags=(--force --sign "$macpocket_identity")
if [ "$macpocket_configuration" = release ]; then macpocket_sparkle_flags+=(--options runtime); fi
if [ "$macpocket_configuration" = release ] && [ "$macpocket_identity" != "-" ]; then macpocket_sparkle_flags+=(--timestamp); fi
codesign "${macpocket_sparkle_flags[@]}" "$macpocket_sparkle/Versions/B/XPCServices/Installer.xpc"
codesign "${macpocket_sparkle_flags[@]}" --preserve-metadata=entitlements "$macpocket_sparkle/Versions/B/XPCServices/Downloader.xpc"
codesign "${macpocket_sparkle_flags[@]}" "$macpocket_sparkle/Versions/B/Autoupdate"
codesign "${macpocket_sparkle_flags[@]}" "$macpocket_sparkle/Versions/B/Updater.app"
codesign "${macpocket_sparkle_flags[@]}" "$macpocket_sparkle"
# The Disk Röntgeni widget (WidgetKit extension), signed before the app seals it. The app works without it.
if ! ./scripts/build/embed-widget.sh "$macpocket_app_dir" "$macpocket_configuration" "$macpocket_identity" "$macpocket_variant"; then
    echo "warning: widget extension failed to embed; packaging the app without it" >&2
    rm -rf "$macpocket_app_dir/Contents/PlugIns/MacPocketWidget.appex"
fi
macpocket_app_entitlements="Resources/MacPocket.entitlements"
if [ "$macpocket_configuration" = release ]; then macpocket_app_entitlements="Resources/MacPocketRelease.entitlements"; fi
# The network filter's provisioning profiles name the release identifiers, so MacPocket Dev ships without it.
if [ "$macpocket_variant" = release ] && [ -n "${MACPOCKET_FILTER_HOST_PROFILE:-}${MACPOCKET_FILTER_PROVIDER_PROFILE:-}" ]; then
    ./scripts/build/embed-network-filter.sh "$macpocket_app_dir" "$macpocket_configuration" "$macpocket_identity" "$macpocket_app_entitlements"
    macpocket_app_entitlements="$macpocket_root/.build/network-filter-$macpocket_configuration/host.entitlements"
fi
if [ "$macpocket_configuration" = debug ]; then
    codesign --force --sign "$macpocket_identity" --entitlements "$macpocket_app_entitlements" "$macpocket_app_dir"
else
    # Hardened runtime is required for notarization; it needs no extra entitlements for this app.
    # Hardened runtime blocks Apple events to other apps (Finder, System Events) without this entitlement.
    macpocket_sign_flags=(--force --options runtime --entitlements "$macpocket_app_entitlements" --sign "$macpocket_identity")
    if [ "$macpocket_identity" != "-" ]; then macpocket_sign_flags+=(--timestamp); fi
    codesign "${macpocket_sign_flags[@]}" "$macpocket_app_dir"
fi
codesign --verify --strict --verbose=1 "$macpocket_app_dir"
if [ "$macpocket_configuration" = release ] && [ "$macpocket_variant" = release ]; then
    macpocket_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
    macpocket_zip="$macpocket_root/.build/MacPocket-$macpocket_version-$(uname -m).zip"
    rm -f "$macpocket_zip"
    ditto -c -k --keepParent "$macpocket_app_dir" "$macpocket_zip"
    if [ -n "${MACPOCKET_NOTARY_PROFILE:-}" ]; then
        if [ "$macpocket_identity" = "-" ]; then echo "error: notarization requires MACPOCKET_SIGN_IDENTITY" >&2; exit 1; fi
        xcrun notarytool submit "$macpocket_zip" --keychain-profile "$MACPOCKET_NOTARY_PROFILE" --wait
        xcrun stapler staple "$macpocket_app_dir"
        rm -f "$macpocket_zip"
        ditto -c -k --keepParent "$macpocket_app_dir" "$macpocket_zip"
    fi
    echo "$macpocket_zip"
fi
echo "$macpocket_app_dir"
