#!/bin/bash
# Sourced by the scripts that build shipped binaries (build-app.sh, embed-widget.sh, embed-network-filter.sh).
#
# SwiftPM records the deployment target as the SDK version in each binary's build version. macOS turns behavior
# that depends on the SDK an app was built with on or off by that value, so a macOS 26 deployment target would make
# macOS 27 treat MacPocket as built with the macOS 26 SDK. Recording the SDK actually used keeps every binary on
# its real SDK's behavior; the minimum stays LSMinimumSystemVersion.
macpocket_minimum_macos="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$(dirname "${BASH_SOURCE[0]}")/../../Resources/Info.plist")"
macpocket_sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
# shellcheck disable=SC2034 # read by the scripts that source this file
macpocket_link_flags=(-Xlinker -platform_version -Xlinker macos -Xlinker "$macpocket_minimum_macos" -Xlinker "$macpocket_sdk_version")
