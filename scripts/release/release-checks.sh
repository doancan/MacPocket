#!/bin/bash
# Checks the release workflow runs before it spends minutes on signing, and after it has published.
#   release-checks.sh preflight <version> <tag>        before the build: the tag, the notes and the build number
#   release-checks.sh signing <app> <team-id>          after the build: every component carries the team's signature
#   release-checks.sh published <dir> <version> <build> <tag>   after publishing: checksums and appcast of the assets
#   release-checks.sh --self-test
#
# preflight fails when the tagged commit is not on origin/main, when CHANGELOG.md or CHANGELOG.tr.md has no entries
# for the version, when the two do not mirror each other (the app ships both as its release notes), or when
# CFBundleVersion does not go up from the previous tag.
# signing exists because the privileged helper falls back to trusting its bundle identifier alone when it has no
# signing team (Sources/MacPocketHelper/main.swift, ADR 0003); a release must never ship in that state.
# published fails when a checksum, the appcast version, the download URL, the archive size, the release notes in
# either language or the feed signature is wrong, so a broken release is noticed minutes after it ships, not when
# an update fails on someone's Mac. The app sets SURequireSignedFeed: a feed not signed by SUPublicEDKey's key
# stops every update.
set -euo pipefail

plist_buddy=/usr/libexec/PlistBuddy
scripts_dir="$(cd "$(dirname "$0")/.." && pwd)"
die() { echo "release-checks: $*" >&2; exit 1; }

# --- preflight ------------------------------------------------------------------------------------------------

changelog_entries() { # <changelog> <version>: prints the number of entries of that version's section
    python3 -I - "$1" "$2" <<'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(r"^## " + re.escape(sys.argv[2]) + r" —[^\n]*\n(.*?)(?=^## |\Z)", text, re.M | re.S)
print(len(re.findall(r"^- ", match.group(1), re.M)) if match else 0)
PY
}

build_number() { # <plist file>
    "$plist_buddy" -c 'Print :CFBundleVersion' "$1"
}

preflight() { # <version> <tag>
    local version="$1" tag="$2"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version \"$version\" is not X.Y.Z"
    [[ "$tag" == "v$version" ]] || die "tag $tag is not v$version"

    git rev-parse -q --verify refs/remotes/origin/main >/dev/null || die "origin/main is not available; check out with fetch-depth 0"
    git merge-base --is-ancestor HEAD refs/remotes/origin/main \
        || die "the tagged commit is not on main; release from a commit that went through a pull request and CI"

    local changelog
    for changelog in CHANGELOG.md CHANGELOG.tr.md; do
        [[ -f "$changelog" && "$(changelog_entries "$changelog" "$version")" -gt 0 ]] \
            || die "$changelog has no section with entries for $version (run scripts/release/prepare.sh)"
    done
    python3 -I "$scripts_dir/site/build-changelog.py" --parity CHANGELOG.md CHANGELOG.tr.md >/dev/null \
        || die "CHANGELOG.tr.md does not mirror CHANGELOG.md (the reason is printed above)"

    local current previous tmp
    current="$(build_number Resources/Info.plist)"
    [[ "$current" =~ ^[0-9]+$ ]] || die "CFBundleVersion \"$current\" is not a whole number"
    previous="$(git tag --list 'v[0-9]*' --sort=-v:refname | grep -vx "$tag" | head -1 || true)"
    if [[ -n "$previous" ]]; then
        tmp="$(mktemp)"
        git show "$previous:Resources/Info.plist" >"$tmp"
        local before
        before="$(build_number "$tmp")"
        rm -f "$tmp"
        [[ "$current" -gt "$before" ]] || die "CFBundleVersion $current must be greater than $before of $previous (Sparkle compares it)"
    fi
    echo "release-checks: $tag is on main, has release notes and build $current"
}

# --- signing --------------------------------------------------------------------------------------------------

# True when `codesign -dv` output (stdin) names exactly this team.
signed_by() { # <team>
    grep -qx "TeamIdentifier=$1"
}

signing() { # <app> <team>
    local app="$1" team="$2" component output
    [[ -d "$app" ]] || die "$app not found"
    [[ -n "$team" ]] || die "no team identifier given"
    local components=("$app" "$app/Contents/MacOS/MacPocketFanHelper")
    while IFS= read -r component; do components+=("$component"); done < <(
        find "$app/Contents/PlugIns" "$app/Contents/Library/SystemExtensions" -maxdepth 1 \( -name '*.appex' -o -name '*.systemextension' \) 2>/dev/null)
    for component in "${components[@]}"; do
        [[ -e "$component" ]] || die "$component is missing from the bundle"
        output="$(codesign -dv --verbose=4 "$component" 2>&1)" || die "$component is not signed"
        printf '%s\n' "$output" | signed_by "$team" || die "$component is not signed by team $team (a build without a team makes the helper trust its identifier alone)"
    done
    echo "release-checks: ${#components[@]} components signed by team $team"
}

# --- published ------------------------------------------------------------------------------------------------

check_appcast() { # <appcast> <version> <build> <tag> <zip>
    python3 -I - "$@" <<'PY'
import os, re, sys
appcast, version, build, tag, zip_path = sys.argv[1:]
text = open(appcast, encoding="utf-8").read()

def field(pattern, label):
    match = re.search(pattern, text, re.S)
    if not match:
        sys.exit(f"release-checks: appcast has no {label}")
    return match.group(1)

if field(r"<sparkle:version>([^<]*)</sparkle:version>", "sparkle:version") != build:
    sys.exit(f"release-checks: appcast build is not {build}")
if field(r"<sparkle:shortVersionString>([^<]*)</sparkle:shortVersionString>", "short version") != version:
    sys.exit(f"release-checks: appcast version is not {version}")
url = field(r'<enclosure url="([^"]*)"', "enclosure URL")
if f"/releases/download/{tag}/" not in url or not url.endswith(os.path.basename(zip_path)):
    sys.exit(f"release-checks: appcast URL {url} does not point at {tag}/{os.path.basename(zip_path)}")
if not re.search(r'sparkle:edSignature="[^"]+"', text):
    sys.exit("release-checks: appcast enclosure has no edSignature")
length = int(field(r'length="(\d+)"', "length"))
if length != os.path.getsize(zip_path):
    sys.exit(f"release-checks: appcast length {length} is not the archive size {os.path.getsize(zip_path)}")
for lang in ("en", "tr"):
    if not re.search(rf'<description xml:lang="{lang}"><!\[CDATA\[\s*<h3>', text):
        sys.exit(f"release-checks: appcast has no {lang} release notes")
PY
}

check_feed_signature() { # <appcast> <public key>
    swift "$scripts_dir/release/verify-feed-signature.swift" "$1" "$2" >/dev/null \
        || die "the appcast is not signed by the app's key (SUPublicEDKey); the app refuses an unsigned or foreign feed"
}

published() { # <dir> <version> <build> <tag>
    local dir="$1" version="$2" build="$3" tag="$4"
    local zip="$dir/MacPocket-$version-macOS-arm64.zip" dmg="$dir/MacPocket-$version-macOS-arm64.dmg"
    local file
    for file in "$zip" "$dmg" "$dir/MacPocket-macOS-arm64.dmg" "$dir/SHA256SUMS" "$dir/appcast.xml"; do
        [[ -s "$file" ]] || die "release asset $(basename "$file") is missing or empty"
    done
    (cd "$dir" && shasum -a 256 -c SHA256SUMS >/dev/null) || die "SHA256SUMS does not match the downloaded assets"
    cmp -s "$dmg" "$dir/MacPocket-macOS-arm64.dmg" || die "the version-less dmg (the website's download link) differs from the versioned one"
    check_appcast "$dir/appcast.xml" "$version" "$build" "$tag" "$zip"
    if [[ "$(uname)" == Darwin ]]; then
        check_feed_signature "$dir/appcast.xml" "$("$plist_buddy" -c 'Print :SUPublicEDKey' Resources/Info.plist)"
        xcrun stapler validate "$dmg" >/dev/null || die "the dmg has no valid notarization ticket"
        spctl --assess --type open --context context:primary-signature "$dmg" 2>/dev/null || die "Gatekeeper rejects the dmg"
    fi
    echo "release-checks: $tag assets verified (checksums, appcast, feed signature, notarization)"
}

# --- self test ------------------------------------------------------------------------------------------------

self_test() {
    local scratch failures=0
    scratch="$(mktemp -d)"
    trap 'rm -rf "$scratch"' RETURN
    fail() { echo "self-test: $*" >&2; failures=$((failures + 1)); }
    # expect <pass|fail> <description> <command...>
    expect() {
        local want="$1" label="$2"; shift 2
        local got=pass
        ("$@") >/dev/null 2>&1 || got=fail
        [[ "$got" == "$want" ]] || fail "$label: expected $want, got $got"
    }

    # signed_by
    expect pass "team matches" bash -c "$(declare -f signed_by); printf 'Identifier=x\nTeamIdentifier=ABC123\n' | signed_by ABC123"
    expect fail "other team" bash -c "$(declare -f signed_by); printf 'TeamIdentifier=ZZZ999\n' | signed_by ABC123"
    expect fail "no team (ad hoc build)" bash -c "$(declare -f signed_by); printf 'TeamIdentifier=not set\n' | signed_by ABC123"
    expect fail "team as a prefix" bash -c "$(declare -f signed_by); printf 'TeamIdentifier=ABC1234\n' | signed_by ABC123"

    # preflight in a throwaway repository
    local repo="$scratch/repo" script
    script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
    mkdir -p "$repo/Resources" && cd "$repo"
    git init -q -b main . && git config user.email t@t && git config user.name t
    write_plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>%s</string><key>CFBundleVersion</key><string>%s</string></dict></plist>\n' "$1" "$2" >Resources/Info.plist; }
    write_plist 1.0.0 1
    printf '# Changelog\n\n## 1.0.0 — January 1, 2026\n\n### Features\n- **A:** first.\n' >CHANGELOG.md
    cp CHANGELOG.md CHANGELOG.tr.md
    git add -A && git commit -q -m one && git tag -a v1.0.0 -m 1.0.0
    git update-ref refs/remotes/origin/main HEAD

    write_plist 1.1.0 2
    printf '# Changelog\n\n## 1.1.0 — February 1, 2026\n\n### Fixed\n- **A:** fixed.\n\n## 1.0.0 — January 1, 2026\n\n### Features\n- **A:** first.\n' >CHANGELOG.md
    printf '# Changelog\n\n## 1.1.0 — February 1, 2026\n\n### Fixed\n- **A:** düzeltildi.\n\n## 1.0.0 — January 1, 2026\n\n### Features\n- **A:** ilk.\n' >CHANGELOG.tr.md
    git add -A && git commit -q -m two && git update-ref refs/remotes/origin/main HEAD
    expect pass "preflight ok" "$script" preflight 1.1.0 v1.1.0
    mv CHANGELOG.tr.md tr.saved
    expect fail "no Turkish changelog" "$script" preflight 1.1.0 v1.1.0
    printf '# Changelog\n\n## 1.1.0 — February 1, 2026\n\n## 1.0.0 — January 1, 2026\n\n### Features\n- **A:** ilk.\n' >CHANGELOG.tr.md
    expect fail "no Turkish entries for the version" "$script" preflight 1.1.0 v1.1.0
    printf '# Changelog\n\n## 1.1.0 — February 1, 2026\n\n### Fixed\n- **A:** düzeltildi.\n- **A:** fazladan.\n\n## 1.0.0 — January 1, 2026\n\n### Features\n- **A:** ilk.\n' >CHANGELOG.tr.md
    expect fail "Turkish entries differ" "$script" preflight 1.1.0 v1.1.0
    mv tr.saved CHANGELOG.tr.md
    expect pass "Turkish changelog restored" "$script" preflight 1.1.0 v1.1.0
    expect fail "tag does not match version" "$script" preflight 1.1.0 v1.2.0
    expect fail "bad version" "$script" preflight 1.1 v1.1
    expect fail "no section for the version" "$script" preflight 1.2.0 v1.2.0

    write_plist 1.1.0 1
    git commit -qam three && git update-ref refs/remotes/origin/main HEAD
    expect fail "build number not increased" "$script" preflight 1.1.0 v1.1.0

    write_plist 1.1.0 5
    git commit -qam four
    expect fail "commit not on main" "$script" preflight 1.1.0 v1.1.0
    git update-ref refs/remotes/origin/main HEAD
    expect pass "back on main" "$script" preflight 1.1.0 v1.1.0

    printf '# Changelog\n\n## 1.1.0 — February 1, 2026\n\n## 1.0.0 — January 1, 2026\n\n### Features\n- **A:** first.\n' >CHANGELOG.md
    expect fail "empty section" "$script" preflight 1.1.0 v1.1.0

    # published: a consistent set of assets, then one broken at a time
    local assets="$scratch/assets"
    mkdir -p "$assets" && cd "$assets"
    printf 'zip-bytes' >MacPocket-1.1.0-macOS-arm64.zip
    printf 'dmg-bytes' >MacPocket-1.1.0-macOS-arm64.dmg
    cp MacPocket-1.1.0-macOS-arm64.dmg MacPocket-macOS-arm64.dmg
    shasum -a 256 ./*.zip ./*.dmg | sed 's# \./# #' >SHA256SUMS
    appcast() { # <build> <version> <length> [<release notes languages>]
        local notes="" lang
        for lang in ${4-en tr}; do notes+="<description xml:lang=\"$lang\"><![CDATA[<h3>Fixed</h3><ul><li>x</li></ul>]]></description>"; done
        printf '<rss><channel><item><sparkle:version>%s</sparkle:version><sparkle:shortVersionString>%s</sparkle:shortVersionString>%s<enclosure url="https://github.com/o/r/releases/download/v1.1.0/MacPocket-1.1.0-macOS-arm64.zip" type="application/octet-stream" sparkle:edSignature="abc" length="%s" /></item></channel></rss>\n' "$1" "$2" "$notes" "$3" >appcast.xml
    }
    appcast 5 1.1.0 9
    appcast_check() { bash -c "$(declare -f check_appcast); check_appcast \"\$@\"" _ "$@"; }
    expect pass "appcast ok" appcast_check appcast.xml 1.1.0 5 v1.1.0 MacPocket-1.1.0-macOS-arm64.zip
    appcast 4 1.1.0 9; expect fail "appcast build" appcast_check appcast.xml 1.1.0 5 v1.1.0 MacPocket-1.1.0-macOS-arm64.zip
    appcast 5 1.0.9 9; expect fail "appcast version" appcast_check appcast.xml 1.1.0 5 v1.1.0 MacPocket-1.1.0-macOS-arm64.zip
    appcast 5 1.1.0 8; expect fail "appcast length" appcast_check appcast.xml 1.1.0 5 v1.1.0 MacPocket-1.1.0-macOS-arm64.zip
    appcast 5 1.1.0 9; expect fail "appcast tag" appcast_check appcast.xml 1.1.0 5 v1.2.0 MacPocket-1.1.0-macOS-arm64.zip
    appcast 5 1.1.0 9 en; expect fail "appcast without Turkish notes" appcast_check appcast.xml 1.1.0 5 v1.1.0 MacPocket-1.1.0-macOS-arm64.zip
    appcast 5 1.1.0 9 tr; expect fail "appcast without English notes" appcast_check appcast.xml 1.1.0 5 v1.1.0 MacPocket-1.1.0-macOS-arm64.zip

    # The feed signature check (CryptoKit, so macOS only); published() runs it on the downloaded appcast.
    if [[ "$(uname)" == Darwin ]]; then
        swift "$scripts_dir/release/verify-feed-signature.swift" --self-test >/dev/null || fail "verify-feed-signature self-test"
        appcast 5 1.1.0 9
        expect fail "unsigned feed" bash -c "scripts_dir='$scripts_dir'; $(declare -f die check_feed_signature); check_feed_signature appcast.xml MuuM3vPVr12fsO7/rZ9i1YZ5AAGXUu+f2Vmb4YFaApo="
    fi

    [[ $failures -eq 0 ]] && echo "release-checks: self-test passed"
    return $((failures > 0))
}

case "${1:-}" in
    --self-test) self_test; exit $? ;;
    preflight) [[ $# -eq 3 ]] || die "usage: preflight <version> <tag>"; preflight "$2" "$3" ;;
    signing) [[ $# -eq 3 ]] || die "usage: signing <app> <team-id>"; signing "$2" "$3" ;;
    published) [[ $# -eq 5 ]] || die "usage: published <dir> <version> <build> <tag>"; published "$2" "$3" "$4" "$5" ;;
    *) die "usage: release-checks.sh preflight|signing|published ... | --self-test" ;;
esac
