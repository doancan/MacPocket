#!/bin/bash
# Draws the app images of the public site from made-up readings (SiteScreenshotTests) into docs/assets/, once
# per interface language, light and dark: overview-<language>-<appearance>.png and tools-<language>-<appearance>.png.
# The English page uses the English images and the Turkish page the Turkish ones. Each image also gets AVIF copies at
# the widths the pages offer in srcset (<name>-<width>.avif); the PNG stays as the fallback and the social preview.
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

widths=(800 1200 1600 2000)
avif_quality=70
for image in "$out"/*.png; do
    name="$(basename "$image" .png)"
    sips -Z 2000 "$image" --out "docs/assets/$name.png" >/dev/null
    source_width="$(sips -g pixelWidth "docs/assets/$name.png" | awk '/pixelWidth/ {print $2}')"
    source_height="$(sips -g pixelHeight "docs/assets/$name.png" | awk '/pixelHeight/ {print $2}')"
    for width in "${widths[@]}"; do
        # An odd height decodes as a blank image in Chromium, so round the height to an even number.
        height=$(( (width * source_height / source_width + 1) / 2 * 2 ))
        sips -s format avif -s formatOptions "$avif_quality" -z "$height" "$width" "docs/assets/$name.png" \
            --out "docs/assets/$name-$width.avif" >/dev/null
    done
done
ls docs/assets | grep -E '^(overview|tools)-' 
