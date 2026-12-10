#!/bin/bash
# Cuts the parts of the app renders that the site shows next to a feature, as listed in site-src/crops.tsv, into
# docs/assets/: <name>-<width>.avif at the display width and twice it, and <name>.png at the display width as the
# fallback for browsers without AVIF. The renders are drawn from made-up readings at 3x (SiteFeatureScreenshotTests);
# never crop a screenshot of a real Mac, it shows its owner's name and network.
# usage: scripts/site/crop-images.sh [<renders directory>]   (default: .tmp/site-redesign/shots)
set -euo pipefail
cd "$(dirname "$0")/../.."
renders="${1:-.tmp/site-redesign/shots}"
manifest=site-src/crops.tsv
avif_quality=62
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

even() { echo $(( ($1 + 1) / 2 * 2 )); }   # an odd height decodes as a blank image in Chromium

while IFS=$'\t' read -r name render x y width height display; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    source="$renders/$render"
    [[ -f "$source" ]] || { echo "crop-images: $source not found" >&2; exit 1; }
    sips -c "$height" "$width" --cropOffset "$y" "$x" "$source" --out "$work/$name.png" >/dev/null   # offset: top, left
    for scale in 1 2; do
        w=$((display * scale))
        h="$(even $((w * height / width)))"
        sips -s format avif -s formatOptions "$avif_quality" -z "$h" "$w" "$work/$name.png" --out "docs/assets/$name-$w.avif" >/dev/null
    done
    h="$(even $((display * height / width)))"
    sips -z "$h" "$display" "$work/$name.png" --out "docs/assets/$name.png" >/dev/null
    echo "$name: ${display}x$h"
done <"$manifest"
