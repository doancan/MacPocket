#!/bin/bash
# Draws the app images of the public site from made-up readings (SiteScreenshotTests) into docs/assets/, once
# per interface language, light and dark: overview-<language>-<appearance>.png and tools-<language>-<appearance>.png.
# The English page uses the English images and the Turkish page the Turkish ones.
# usage: scripts/site/render-images.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swift build --build-tests >/dev/null
bundle=.build/debug/MacPocketAppTests.xctest

render() {
    local language="$1" locale="$2"
    MACPOCKET_RENDER_DIR="$out" MACPOCKET_SITE_LANGUAGE="$language" \
        xcrun xctest -AppleLanguages "($language)" -AppleLocale "$locale" \
        -XCTest MacPocketAppTests.SiteScreenshotTests/testWindowForTheSite "$bundle" >/dev/null 2>&1
}
render tr tr_TR
render en en_US

for image in "$out"/*.png; do
    sips -Z 2000 "$image" --out "docs/assets/$(basename "$image")" >/dev/null
done
ls docs/assets | grep -E '^(overview|tools)-' 
