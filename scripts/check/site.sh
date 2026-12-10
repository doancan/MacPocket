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

asset="MacPocket-macOS-arm64.dmg"
grep -q "$asset" .github/workflows/release.yml || { echo "site: release workflow no longer attaches $asset" >&2; exit 1; }
# Every page carries a download button in its ribbon (and the home pages in their hero), so every page is checked.
while IFS= read -r page; do
    grep -q "releases/latest/download/$asset" "$page" || { echo "site: $page does not link the latest $asset" >&2; exit 1; }
done < <(find site -name "*.html" ! -name "404.html" ! -path "site/assets/*" | sort)
echo "site: download link and changelog consistent"
