#!/bin/bash
# Decides which CI jobs a change needs. Reads the changed file paths from standard input, one per line, and prints
#   none     nothing reads these files
#   checks   the package tests and script checks read some of them; the app, its tests and its text do not
#   all      the app job reads some of them too
#   git -c core.quotePath=false diff --name-only --no-renames origin/main...HEAD | scripts/ci/needs-build.sh
#   scripts/ci/needs-build.sh --self-test
#
# A path is listed under `none` or `checks` only after looking for its readers: Sources, Tests, Makefile,
# scripts/check, scripts/site. What matters is what the app job reads outside Sources, Tests, Packages and Resources:
# WhatsNewTests reads CHANGELOG.md, so that file is `all`. The fragments, CHANGELOG.tr.md and the site are read by the
# site check alone; the app's release notes are built from the changelogs by scripts/build/build-app.sh, which no CI
# job runs. The site check also reads the images in docs/assets and the disk image name in release.yml. scripts/ci and
# scripts/check/localizations.sh run in the app job.
# An unknown path means `all`, and so does an empty list: not knowing what changed is not a reason to skip.
set -euo pipefail

part_reading() {
    case "$1" in
        docs/assets/*) echo checks ;;
        docs/*|.github/ISSUE_TEMPLATE/*|.github/pull_request_template.md|.github/CODEOWNERS|LICENSE) echo none ;;
        site/*|site-src/*|changelog.d/*|CHANGELOG.tr.md) echo checks ;;
        scripts/ci/*|scripts/check/localizations.sh) echo all ;;
        scripts/*) echo checks ;;
        .github/workflows/release.yml|.github/workflows/pr-rules.yml|.github/dependabot.yml) echo checks ;;
        CHANGELOG.md|*/*) echo all ;;  # any other nested path may be read by the build, even a .md
        *.md) echo none ;;             # README.md, CONTRIBUTING.md, SUPPORT.md, SECURITY.md at the root
        *) echo all ;;
    esac
}

decide() {
    local answer="" path
    # `read` fails on a last line without a newline although it has read it.
    while IFS= read -r path || [[ -n "$path" ]]; do
        [[ -n "$path" ]] || continue
        case "$(part_reading "$path")" in
            all) echo all; return ;;
            checks) answer=checks ;;
            none) answer="${answer:-none}" ;;
        esac
    done
    echo "${answer:-all}"
}

self_test() {
    local failures=0
    expect() { # expect <none|checks|all> <paths...>
        local want="$1"; shift
        local got
        got="$(printf '%s\n' "$@" | decide)"
        if [[ "$got" != "$want" ]]; then echo "self-test: expected $want for: $*  (got $got)" >&2; failures=$((failures + 1)); fi
    }
    expect none docs/development/releasing.md
    expect none README.md CONTRIBUTING.md SUPPORT.md docs/README.md
    expect none .github/pull_request_template.md .github/CODEOWNERS LICENSE
    expect checks docs/assets/space-map.webp
    expect checks changelog.d/fix-disk-cleaner-trash.md
    expect checks docs/README.md changelog.d/README.md
    expect checks changelog.d/README.md docs/README.md
    expect checks CHANGELOG.tr.md
    expect checks site/index.html site-src/site.json
    expect checks scripts/check/pr-rules.sh scripts/release/prepare.sh scripts/site/pages.py
    expect checks .github/workflows/release.yml .github/workflows/pr-rules.yml
    expect checks .github/dependabot.yml
    expect all CHANGELOG.md
    expect all docs/README.md CHANGELOG.md
    expect all site/index.html Sources/MacPocketCore/StorageScanning.swift
    expect all Sources/MacPocketCore/StorageScanning.swift docs/a.md
    expect all Resources/en.lproj/Localizable.strings
    expect all Resources/Info.plist
    expect all Packages/SSHConfigKit/Package.swift
    expect all scripts/ci/plan-jobs.py
    expect all scripts/check/localizations.sh
    expect all .github/workflows/ci.yml
    expect all .github/workflows/new.yml
    expect all Makefile Package.swift
    expect all Sources/Feature/NOTES.md
    expect all .gitignore
    expect all "a file with spaces"
    if [[ "$(printf '' | decide)" != all ]]; then echo "self-test: an empty list must need everything" >&2; failures=$((failures + 1)); fi
    if [[ "$(printf 'README.md\nSources/A.swift' | decide)" != all ]]; then
        echo "self-test: a last line without a newline must count" >&2; failures=$((failures + 1))
    fi
    if [[ "$(printf 'README.md' | decide)" != none ]]; then
        echo "self-test: a single line without a newline must count" >&2; failures=$((failures + 1))
    fi
    [[ $failures -eq 0 ]] && echo "needs-build: self-test passed"
    return $((failures > 0))
}

if [[ "${1:-}" == "--self-test" ]]; then self_test; exit $?; fi
decide
