#!/bin/bash
# Builds and signs the Sparkle appcast for one release zip.
# Usage: scripts/release/make-appcast.sh <zip> <output appcast.xml>
# The EdDSA private key comes from SPARKLE_ED_PRIVATE_KEY (CI, passed on stdin, never written to disk) or, when that
# is unset, from the login keychain entry created by `generate_keys --account MacPocket` (local runs).
#
# The same key signs the zip (the enclosure's edSignature) and then the feed itself (a signing block appended by
# sign_update): the app sets SURequireSignedFeed, so it refuses a feed that is unsigned or signed by another key.
# The finished feed is checked against SUPublicEDKey before the script succeeds. The release notes come from
# CHANGELOG.md and CHANGELOG.tr.md, one <description> per language; Sparkle shows the one matching the app's language.
set -euo pipefail
macpocket_root="$(cd "$(dirname "$0")/../.." && pwd)"
zip="$1"
output="$2"
[ -f "$zip" ] || { echo "error: zip not found: $zip" >&2; exit 1; }
sign_update="$macpocket_root/.build/artifacts/sparkle/Sparkle/bin/sign_update"
[ -x "$sign_update" ] || (cd "$macpocket_root" && swift package resolve >/dev/null) \
    || { echo "error: could not resolve the Sparkle package that provides sign_update" >&2; exit 1; }
[ -x "$sign_update" ] || { echo "error: sign_update not found at $sign_update" >&2; exit 1; }
info="$macpocket_root/Resources/Info.plist"
# plist_value <key>: a value from Info.plist; names the key when it is missing (set -e would exit without a word).
plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$1" "$info" || { echo "error: could not read $1 from Resources/Info.plist" >&2; return 1; }
}
version="$(plist_value CFBundleShortVersionString)" || exit 1
build="$(plist_value CFBundleVersion)" || exit 1
minimum="$(plist_value LSMinimumSystemVersion)" || exit 1
feed="$(plist_value SUFeedURL)" || exit 1
public_key="$(plist_value SUPublicEDKey)" || exit 1
repository="${feed%/releases/*}"

# sign_update <file> [options...]: the key source is the same for the archive and the feed.
sign() {
    local file="$1"; shift
    if [ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
        printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$sign_update" --ed-key-file - "$@" "$file"
    else
        "$sign_update" --account MacPocket "$@" "$file"
    fi
}

signature="$(sign "$zip")" || { echo "error: signing $(basename "$zip") failed; is the EdDSA key (SPARKLE_ED_PRIVATE_KEY or the MacPocket keychain entry) available and valid?" >&2; exit 1; }
# sign_update prints: sparkle:edSignature="…" length="…"
[[ "$signature" == *'sparkle:edSignature="'*'length="'* ]] || { echo "error: sign_update returned no signature" >&2; exit 1; }

notes="$(python3 -I "$macpocket_root/scripts/site/build-changelog.py" --appcast-notes "$version" "$repository")" \
    || { echo "error: no release notes for $version" >&2; exit 1; }

python3 -I - "$version" "$build" "$minimum" "$repository" "$(basename "$zip")" "$signature" "$output" "$notes" <<'PY'
import html, json, sys
from email.utils import formatdate
version, build, minimum, repository, zip_name, signature, output, notes = sys.argv[1:]
notes = json.loads(notes)
descriptions = "\n".join(f'      <description xml:lang="{lang}"><![CDATA[{notes[lang]}]]></description>' for lang in ("en", "tr"))
url = f"{repository}/releases/download/v{version}/{zip_name}"
xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MacPocket</title>
    <link>{repository}</link>
    <item>
      <title>MacPocket {html.escape(version)}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{html.escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{html.escape(minimum)}</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>{repository}/releases/tag/v{html.escape(version)}</sparkle:fullReleaseNotesLink>
{descriptions}
      <enclosure url="{html.escape(url)}" type="application/octet-stream" {signature} />
    </item>
  </channel>
</rss>
"""
if "]]>" in notes["en"] + notes["tr"]:
    sys.exit("error: release notes contain ]]>, which would end the CDATA section")
open(output, "w", encoding="utf-8").write(xml)
PY
xmllint --noout "$output" || { echo "error: the generated appcast is not well-formed XML" >&2; exit 1; }
# Signing appends the signing block to the file; it is the last write, and nothing may change the file afterwards.
# --disable-signing-warning keeps the bytes as generated (the warning would re-serialize the XML).
sign "$output" --disable-signing-warning >/dev/null \
    || { echo "error: signing the appcast failed; is the EdDSA key (SPARKLE_ED_PRIVATE_KEY or the MacPocket keychain entry) available and valid?" >&2; exit 1; }
xmllint --noout "$output" || { echo "error: the signed appcast is not well-formed XML" >&2; exit 1; }
swift "$macpocket_root/scripts/release/verify-feed-signature.swift" "$output" "$public_key" >&2 \
    || { echo "error: the signed appcast does not verify against SUPublicEDKey in Info.plist; is the signing key the app's?" >&2; exit 1; }
echo "$output"
