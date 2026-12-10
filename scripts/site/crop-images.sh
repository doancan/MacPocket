#!/bin/bash
# Cuts the parts of the app renders that the site shows next to a feature into docs/assets/. The crop specs live in
# site-src/crops/*.tsv, one file per page; each row is: name, render, x, y, width, height, display width. The name and
# render columns may contain {lang} and {theme}: the row is cut for every language (en, tr) and theme (light, dark),
# and a combination whose render does not exist is skipped with a warning. Coordinates are in render pixels (the
# renders are drawn at 3x by SiteFeatureScreenshotTests; each tsv states the scale it assumes).
# Output per crop: <name>-<width>.avif at the display width and at twice it (even heights), and <name>.png at the
# display width as the fallback for browsers without AVIF. Renders are drawn from made-up readings; never crop a
# screenshot of a real Mac, it shows its owner's name and network.
# usage: scripts/site/crop-images.sh [<renders directory>]   (default: .tmp/site-redesign/shots)
set -euo pipefail
cd "$(dirname "$0")/../.."
renders="${1:-.tmp/site-redesign/shots}"
avif_quality=62
languages=(en tr)
themes=(light dark)
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

even() { echo $(( ($1 + 1) / 2 * 2 )); }   # an odd height decodes as a blank image in Chromium

cut_crop() {
    local name="$1" source="$2" x="$3" y="$4" width="$5" height="$6" display="$7" scale w h
    sips -c "$height" "$width" --cropOffset "$y" "$x" "$source" --out "$work/$name.png" >/dev/null   # offset: top, left
    for scale in 1 2; do
        w=$((display * scale))
        h="$(even $((w * height / width)))"
        sips -s format avif -s formatOptions "$avif_quality" -z "$h" "$w" "$work/$name.png" --out "docs/assets/$name-$w.avif" >/dev/null
    done
    h="$(even $((display * height / width)))"
    sips -z "$h" "$display" "$work/$name.png" --out "docs/assets/$name.png" >/dev/null
    echo "$name: ${display}x$h"
}

for manifest in site-src/crops/*.tsv; do
    while IFS=$'\t' read -r name_template render_template x y width height display; do
        [[ -z "$name_template" || "$name_template" == \#* ]] && continue
        for lang in "${languages[@]}"; do
            for theme in "${themes[@]}"; do
                name="${name_template//\{lang\}/$lang}"; name="${name//\{theme\}/$theme}"
                render="${render_template//\{lang\}/$lang}"; render="${render//\{theme\}/$theme}"
                if [[ ! -f "$renders/$render" ]]; then
                    echo "crop-images: $renders/$render not found, skipping $name" >&2
                    continue
                fi
                cut_crop "$name" "$renders/$render" "$x" "$y" "$width" "$height" "$display"
            done
        done
    done <"$manifest"
done
