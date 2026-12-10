#!/bin/bash
# The public site must agree with the sources it mirrors: the generated changelog pages, version and release
# highlights match CHANGELOG.md and CHANGELOG.tr.md (which must mirror each other), search-engine essentials hold,
# and the download button names the disk image the release workflow actually attaches.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
python3 -I scripts/site/build-changelog.py --self-test
python3 -I scripts/site/build-changelog.py --check
python3 -I scripts/check/site-seo.py --self-test
python3 -I scripts/check/site-seo.py
python3 -I scripts/check/site-classes.py --self-test
python3 -I scripts/check/site-classes.py

asset="MacPocket-macOS-arm64.dmg"
grep -q "$asset" .github/workflows/release.yml || { echo "site: release workflow no longer attaches $asset" >&2; exit 1; }
# The single source of the link is "download" in site-src/site.json: it must name that asset, and every disk image
# a page links must be exactly it (no stale or versioned file names). Pages link the Download page once it is
# published, which in turn links the file; the generator resolves both from site.json.
link="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["download"])' site-src/site.json)"
[[ "$link" == */releases/latest/download/$asset ]] || { echo "site: site.json download is not the latest $asset" >&2; exit 1; }
grep -rlo --include="*.html" "$link" site >/dev/null || { echo "site: no page links $link" >&2; exit 1; }
if stray="$(grep -rhoE --include="*.html" 'https://[^"]*\.dmg' site | grep -vxF "$link")"; then
    echo "site: pages link another disk image: $stray" >&2; exit 1
fi
echo "site: download link and changelog consistent"
