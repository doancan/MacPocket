#!/bin/bash
# Prepares the files of a release in one step, so the checklist cannot be followed half-way:
#   scripts/release/prepare.sh <version> [--date "June 5, 2027"]   edit the files
#   scripts/release/prepare.sh <version> --check                    validate only, change nothing
#   scripts/release/prepare.sh --self-test                          check the script itself
#
# It sets CFBundleShortVersionString to <version> and raises CFBundleVersion by one, folds the pending fragments of
# changelog.d/ into the `## Unreleased` sections of CHANGELOG.md and CHANGELOG.tr.md and deletes them, turns those
# sections into `## <version> — <date>` (leaving a fresh empty Unreleased above each) and regenerates the public
# changelog pages. Both files, with the fragments folded in, are validated, and must mirror each other, before
# anything is changed. It stops before anything is committed, pushed or tagged: those stay a person's
# decision (docs/development/releasing.md).
set -euo pipefail

root="${MACPOCKET_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
plist_buddy=/usr/libexec/PlistBuddy
changelogs=(CHANGELOG.md CHANGELOG.tr.md)

die() { echo "prepare: $*" >&2; exit 1; }

# Prints "<short version> <build>" of the Info.plist under $1.
read_versions() {
    local plist="$1/Resources/Info.plist"
    [[ -f "$plist" ]] || die "$plist not found"
    echo "$("$plist_buddy" -c 'Print :CFBundleShortVersionString' "$plist") $("$plist_buddy" -c 'Print :CFBundleVersion' "$plist")"
}

# Validates the changelog and prints the new text (or nothing with CHECK_ONLY=1). Exits non-zero with a reason.
rewrite_changelog() { # <changelog> <version> <date> <write:0|1>
    python3 -I - "$@" <<'PY'
import pathlib, re, sys

path, version, date, write = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
name = pathlib.Path(path).name
text = pathlib.Path(path).read_text(encoding="utf-8")
order = ["Features", "Improved", "Changed", "Fixed", "Removed", "Security"]

def fail(message):
    sys.exit("prepare: " + message)

if len(re.findall(r"^## Unreleased[ \t]*$", text, re.M)) != 1:
    fail(f'{name} must have exactly one "## Unreleased" section')
match = re.search(r"^## Unreleased[ \t]*\n(.*?)(?=^## |\Z)", text, re.M | re.S)
body = match.group(1)
if not re.search(r"^- ", body, re.M):
    fail(f"the Unreleased section of {name} has no entries; there is nothing to release")
if re.search(r"^## " + re.escape(version) + r" —", text, re.M):
    fail(f"{name} already has a section for {version}")
headings = re.findall(r"^### (.+?)\s*$", body, re.M)
unknown = [h for h in headings if h not in order]
if unknown:
    fail(f"{name}: unknown subheading {unknown[0]!r}; use only {', '.join(order)}")
positions = [order.index(h) for h in headings]
if positions != sorted(positions) or len(set(positions)) != len(positions):
    fail(f"{name}: subheadings must follow the order {', '.join(order)}, each once")
if re.search(r"^- (?!\*\*[^*]+:\*\* )", body, re.M):
    fail(f"{name}: every entry must read '- **Area:** sentence' (see Changelog format in docs/development/releasing.md)")
if write:
    updated = text[:match.start()] + "## Unreleased\n\n" + f"## {version} — {date}\n" + body + text[match.end():]
    pathlib.Path(path).write_text(updated, encoding="utf-8")
PY
}

count_lines() { [[ -z "$1" ]] && echo 0 || wc -l <<<"$1" | tr -d ' '; }

# "June 5, 2027" for today, in English whatever the locale (the release tooling parses this shape).
today() {
    python3 -I -c 'import datetime; d = datetime.date.today(); m = ["January","February","March","April","May","June","July","August","September","October","November","December"][d.month - 1]; print(f"{m} {d.day}, {d.year}")'
}

prepare() { # <version> <date> <check:0|1>
    local version="$1" date="$2" check="$3"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must look like 1.2.0, got \"$version\""
    [[ "$date" =~ ^[A-Z][a-z]+\ [0-9]{1,2},\ [0-9]{4}$ ]] || die "date must look like \"June 5, 2027\", got \"$date\""
    local current build
    read -r current build <<<"$(read_versions "$root")"
    [[ "$build" =~ ^[0-9]+$ ]] || die "CFBundleVersion \"$build\" is not a whole number"
    python3 -I -c 'import sys; a, b = (tuple(map(int, v.split("."))) for v in sys.argv[1:3]); sys.exit(0 if b > a else 1)' "$current" "$version" \
        || die "$version is not newer than the current version $current"
    if git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
        git -C "$root" rev-parse -q --verify "refs/tags/v$version" >/dev/null && die "tag v$version already exists"
        if [[ "$check" == 0 && -n "$(git -C "$root" status --porcelain)" ]]; then
            die "the working tree has uncommitted changes; commit or stash them first so the release commit holds only the release"
        fi
    fi
    # The release is prepared on copies with the fragments folded in; the repository changes only once all of it
    # is valid.
    local fragments changelog
    folded="$(mktemp -d)"  # global: the exit trap runs after this function has returned
    trap 'rm -rf "$folded"' EXIT
    fragments="$(python3 -I "$root/scripts/site/build-changelog.py" --fold "$root/CHANGELOG.md" "$root/CHANGELOG.tr.md" "$folded")" \
        || die "the changelog fragments cannot be folded into the changelogs (the reason is printed above)"
    for changelog in "${changelogs[@]}"; do rewrite_changelog "$folded/$changelog" "$version" "$date" 0; done
    python3 -I "$root/scripts/site/build-changelog.py" --parity "$folded/CHANGELOG.md" "$folded/CHANGELOG.tr.md" >/dev/null \
        || die "CHANGELOG.tr.md must mirror CHANGELOG.md before a release (the reason is printed above)"
    if [[ "$check" == 1 ]]; then
        echo "prepare: ok to release $version (build $((build + 1))) dated $date with $(count_lines "$fragments") changelog fragments; nothing was changed"
        return 0
    fi
    for changelog in "${changelogs[@]}"; do rewrite_changelog "$folded/$changelog" "$version" "$date" 1; done
    for changelog in "${changelogs[@]}"; do cp "$folded/$changelog" "$root/$changelog"; done
    local fragment
    while IFS= read -r fragment; do
        [[ -z "$fragment" ]] || rm -- "$fragment"
    done <<<"$fragments"
    "$plist_buddy" -c "Set :CFBundleShortVersionString $version" "$root/Resources/Info.plist"
    "$plist_buddy" -c "Set :CFBundleVersion $((build + 1))" "$root/Resources/Info.plist"
    python3 -I "$root/scripts/site/build-changelog.py"
    cat <<EOF
prepare: $current (build $build) -> $version (build $((build + 1))), dated $date
next:
  1. git switch -c chore/release-$version && make verify
  2. git add -A (the folded changelog fragments are deleted), commit "chore(release): $version", open a pull
     request and merge it once CI is green
  3. on main: git tag -a v$version -m "MacPocket $version" && git push origin v$version
EOF
}

self_test() {
    local scratch failures=0
    scratch="$(mktemp -d)"
    trap 'rm -rf "$scratch"' RETURN
    local repo_root
    repo_root="$(cd "$(dirname "$0")/../.." && pwd)"

    fixture() { # <dir> <unreleased body> [<Turkish unreleased body, default: the same>]
        local dir="$1"
        mkdir -p "$dir/Resources" "$dir/scripts/site" "$dir/site/tr"
        cp "$repo_root/scripts/site/build-changelog.py" "$dir/scripts/site/"
        # The pages the script fills in: the landing pages carry markers, the sitemap carries the changelog's date.
        local landing='<!--release:version-->0<!--/release:version--> <!--release:date-->0<!--/release:date--><!--release:jsonld--><!--/release:jsonld-->'
        printf '<html>%s</html>\n' "$landing" >"$dir/site/index.html"
        printf '<html>%s</html>\n' "$landing" >"$dir/site/tr/index.html"
        printf '<urlset><!--release:lastmod--><lastmod>0</lastmod><!--/release:lastmod--></urlset>\n' >"$dir/site/sitemap.xml"
        cat >"$dir/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>1.1.0</string>
<key>CFBundleVersion</key><string>18</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
</dict></plist>
PLIST
        local body='# Changelog\n\nintro\n\n## Unreleased\n%s\n## 1.1.0 — November 30, 2026\n\n### Features\n- **Page:** First.\n'
        # shellcheck disable=SC2059 # the format is the fixture's own text
        printf "$body" "$2" >"$dir/CHANGELOG.md"
        # shellcheck disable=SC2059
        printf "$body" "${3-$2}" >"$dir/CHANGELOG.tr.md"
    }
    run() { MACPOCKET_ROOT="$1" "$0" "${@:2}"; }
    expect() { # <pass|fail> <description> <dir> <args...>
        local want="$1" label="$2" dir="$3"; shift 3
        local got=pass
        run "$dir" "$@" >/dev/null 2>&1 || got=fail
        if [[ "$got" != "$want" ]]; then echo "self-test: $label: expected $want, got $got" >&2; failures=$((failures + 1)); fi
    }
    hashes() { shasum "$1/CHANGELOG.md" "$1/CHANGELOG.tr.md" | cut -d' ' -f1 | tr '\n' ' '; }
    same() { # <label> <dir> <expected hashes> : both changelogs untouched
        [[ "$(hashes "$2")" == "$3" ]] || { echo "self-test: $1: a changelog changed" >&2; failures=$((failures + 1)); }
    }

    local good=$'\n### Fixed\n- **Disk Cleaner:** A fix.\n'
    local dir hash

    dir="$scratch/happy"; fixture "$dir" "$good"
    run "$dir" 1.2.0 --date "June 5, 2027" >/dev/null 2>&1 || { echo "self-test: happy path failed" >&2; failures=$((failures + 1)); }
    [[ "$(read_versions "$dir")" == "1.2.0 19" ]] || { echo "self-test: versions not updated: $(read_versions "$dir")" >&2; failures=$((failures + 1)); }
    local changelog
    for changelog in CHANGELOG.md CHANGELOG.tr.md; do
        grep -q '^## 1.2.0 — June 5, 2027$' "$dir/$changelog" || { echo "self-test: $changelog heading not renamed" >&2; failures=$((failures + 1)); }
        [[ "$(grep -n '^## ' "$dir/$changelog" | head -1 | cut -d: -f2)" == "## Unreleased" ]] || { echo "self-test: fresh Unreleased missing in $changelog" >&2; failures=$((failures + 1)); }
    done
    grep -q '1.2.0' "$dir/site/tr/changelog/index.html" || { echo "self-test: Turkish site page not regenerated" >&2; failures=$((failures + 1)); }
    grep -q '1.2.0' "$dir/site/changelog/index.html" || { echo "self-test: site page not regenerated" >&2; failures=$((failures + 1)); }
    grep -q '<!--release:version-->1.2.0<!--/release:version--> <!--release:date-->June 5, 2027' "$dir/site/index.html" || { echo "self-test: landing page version not updated" >&2; failures=$((failures + 1)); }
    grep -q '<!--release:date-->5 Haziran 2027' "$dir/site/tr/index.html" || { echo "self-test: Turkish landing page date not updated" >&2; failures=$((failures + 1)); }
    grep -q '<lastmod>2027-06-05</lastmod>' "$dir/site/sitemap.xml" || { echo "self-test: sitemap lastmod not updated" >&2; failures=$((failures + 1)); }

    dir="$scratch/check"; fixture "$dir" "$good"; hash="$(hashes "$dir")"
    expect pass "check ok" "$dir" 1.2.0 --check
    same "check leaves files" "$dir" "$hash"
    [[ "$(read_versions "$dir")" == "1.1.0 18" ]] || { echo "self-test: --check changed the plist" >&2; failures=$((failures + 1)); }

    dir="$scratch/empty"; fixture "$dir" $'\n'; hash="$(hashes "$dir")"
    expect fail "empty Unreleased" "$dir" 1.2.0
    same "empty Unreleased" "$dir" "$hash"
    [[ "$(read_versions "$dir")" == "1.1.0 18" ]] || { echo "self-test: failed run changed the plist" >&2; failures=$((failures + 1)); }

    dir="$scratch/untranslated"; fixture "$dir" "$good" $'\n'; hash="$(hashes "$dir")"
    expect fail "Turkish Unreleased empty" "$dir" 1.2.0
    same "Turkish Unreleased empty" "$dir" "$hash"
    dir="$scratch/drift"; fixture "$dir" "$good" $'\n### Fixed\n- **Disk Temizleyici:** Bir düzeltme.\n- **Disk Temizleyici:** Fazladan.\n'; hash="$(hashes "$dir")"
    expect fail "Turkish entries differ" "$dir" 1.2.0
    expect fail "Turkish entries differ (check)" "$dir" 1.2.0 --check
    same "Turkish entries differ" "$dir" "$hash"
    [[ "$(read_versions "$dir")" == "1.1.0 18" ]] || { echo "self-test: a refused release changed the plist" >&2; failures=$((failures + 1)); }

    # Fragments: folded after the entries already in Unreleased, in name order, then deleted; README.md stays.
    fragment() { # <dir> <name> <English bullet> <Turkish bullet>
        mkdir -p "$1/changelog.d"
        printf '## en\n\n### Fixed\n- %s\n\n## tr\n\n### Fixed\n- %s\n' "$3" "$4" >"$1/changelog.d/$2"
    }
    dir="$scratch/fragments"; fixture "$dir" "$good"
    fragment "$dir" b-second.md "**Disk Cleaner:** Second." "**Disk Cleaner:** İkinci."
    fragment "$dir" a-first.md "**Disk Cleaner:** First." "**Disk Cleaner:** Birinci."
    echo "how to write one" >"$dir/changelog.d/README.md"
    hash="$(hashes "$dir")"
    expect pass "check with fragments" "$dir" 1.2.0 --check
    same "check with fragments leaves the changelogs" "$dir" "$hash"
    [[ -f "$dir/changelog.d/a-first.md" && -f "$dir/changelog.d/b-second.md" ]] || { echo "self-test: --check deleted a fragment" >&2; failures=$((failures + 1)); }
    expect pass "release with fragments" "$dir" 1.2.0 --date "June 5, 2027"
    local section
    section="$(sed -n '/^## 1.2.0 /,/^## 1.1.0 /p' "$dir/CHANGELOG.md" | grep '^- ' | tr '\n' '|')"
    [[ "$section" == "- **Disk Cleaner:** A fix.|- **Disk Cleaner:** First.|- **Disk Cleaner:** Second.|" ]] || { echo "self-test: folded English entries: $section" >&2; failures=$((failures + 1)); }
    section="$(sed -n '/^## 1.2.0 /,/^## 1.1.0 /p' "$dir/CHANGELOG.tr.md" | grep '^- ' | tr '\n' '|')"
    [[ "$section" == "- **Disk Cleaner:** A fix.|- **Disk Cleaner:** Birinci.|- **Disk Cleaner:** İkinci.|" ]] || { echo "self-test: folded Turkish entries: $section" >&2; failures=$((failures + 1)); }
    [[ "$(ls "$dir/changelog.d")" == "README.md" ]] || { echo "self-test: fragments left after the release: $(ls "$dir/changelog.d")" >&2; failures=$((failures + 1)); }

    dir="$scratch/only-fragments"; fixture "$dir" $'\n'
    fragment "$dir" fix-one.md "**Disk Cleaner:** Only." "**Disk Cleaner:** Tek."
    expect pass "empty Unreleased with a fragment" "$dir" 1.2.0 --check

    dir="$scratch/bad-fragment"; fixture "$dir" "$good"
    fragment "$dir" fix-one.md "**Disk Cleaner:** One." "**Disk Cleaner:** Bir."
    printf '## en\n\n### Fixed\n- **Disk Cleaner:** Untranslated.\n\n## tr\n' >"$dir/changelog.d/fix-two.md"
    hash="$(hashes "$dir")"
    expect fail "untranslated fragment" "$dir" 1.2.0
    same "untranslated fragment" "$dir" "$hash"
    [[ -f "$dir/changelog.d/fix-one.md" && -f "$dir/changelog.d/fix-two.md" ]] || { echo "self-test: a refused release deleted a fragment" >&2; failures=$((failures + 1)); }
    [[ "$(read_versions "$dir")" == "1.1.0 18" ]] || { echo "self-test: a refused release changed the plist" >&2; failures=$((failures + 1)); }

    dir="$scratch/old"; fixture "$dir" "$good"
    expect fail "same version" "$dir" 1.1.0
    expect fail "older version" "$dir" 1.0.9
    expect fail "bad version" "$dir" 1.2
    expect fail "bad date" "$dir" 1.2.0 --date "5 June 2027"

    dir="$scratch/order"; fixture "$dir" $'\n### Fixed\n- **A:** x.\n\n### Features\n- **B:** y.\n'
    expect fail "subheadings out of order" "$dir" 1.2.0
    dir="$scratch/unknown"; fixture "$dir" $'\n### Bugs\n- **A:** x.\n'
    expect fail "unknown subheading" "$dir" 1.2.0
    dir="$scratch/shape"; fixture "$dir" $'\n### Fixed\n- A fix without an area.\n'
    expect fail "entry without area" "$dir" 1.2.0
    dir="$scratch/missing"; fixture "$dir" "$good"; sed -i '' 's/^## Unreleased$/## Soon/' "$dir/CHANGELOG.md"
    expect fail "no Unreleased section" "$dir" 1.2.0

    [[ $failures -eq 0 ]] && echo "prepare: self-test passed"
    return $((failures > 0))
}

if [[ "${1:-}" == "--self-test" ]]; then self_test; exit $?; fi
[[ $# -ge 1 ]] || die "usage: prepare.sh <version> [--date \"June 5, 2027\"] [--check]"
version="$1"; shift
date=""; check=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --date) [[ $# -ge 2 ]] || die "--date needs a value"; date="$2"; shift ;;
        --check) check=1 ;;
        *) die "unknown option $1" ;;
    esac
    shift
done
prepare "$version" "${date:-$(today)}" "$check"
