#!/bin/bash
# Decides whether a pull request needs the build and test jobs. Reads the changed file paths from standard
# input, one per line, and prints `true` or `false`.
#   git diff --name-only origin/main...HEAD | scripts/ci/needs-build.sh
#   scripts/ci/needs-build.sh --self-test
#
# Only files that no build, test or check reads are skipped: documentation, contributor and issue templates,
# the licence. Everything else counts as code, including CHANGELOG.md, CHANGELOG.tr.md and the changelog
# fragments in changelog.d/ (the public changelog pages and the app's release notes are built from them), the
# site, scripts, resources and the workflows themselves, so a change to CI always runs on CI.
# An empty list also prints `true`: not knowing what changed is not a reason to skip.
set -euo pipefail

is_documentation() {
    case "$1" in
        CHANGELOG.md|CHANGELOG.tr.md) return 1 ;;
        docs/*|.github/ISSUE_TEMPLATE/*|.github/pull_request_template.md|.github/CODEOWNERS|LICENSE) return 0 ;;
        */*) return 1 ;;   # any other nested path may be read by the build, even a .md
        *.md) return 0 ;;  # README.md, CONTRIBUTING.md, SUPPORT.md, SECURITY.md at the root
        *) return 1 ;;
    esac
}

decide() {
    local seen=0 path
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        seen=1
        is_documentation "$path" || { echo true; return; }
    done
    [[ $seen -eq 1 ]] && echo false || echo true
}

self_test() {
    local failures=0
    expect() { # expect <true|false> <paths...>
        local want="$1"; shift
        local got
        got="$(printf '%s\n' "$@" | decide)"
        if [[ "$got" != "$want" ]]; then echo "self-test: expected $want for: $*  (got $got)" >&2; failures=$((failures + 1)); fi
    }
    expect false docs/development/releasing.md
    expect false README.md CONTRIBUTING.md SUPPORT.md docs/README.md
    expect false .github/pull_request_template.md .github/CODEOWNERS LICENSE
    expect true CHANGELOG.md
    expect true CHANGELOG.tr.md
    expect true docs/README.md CHANGELOG.md
    expect true changelog.d/fix-disk-cleaner-trash.md
    expect true docs/README.md changelog.d/README.md
    expect true Sources/MacPocketCore/StorageScanning.swift docs/a.md
    expect true Resources/en.lproj/Localizable.strings
    expect true site/index.html
    expect true scripts/check/pr-rules.sh
    expect true .github/workflows/ci.yml
    expect true Makefile Package.swift
    expect true Sources/Feature/NOTES.md
    expect true .github/dependabot.yml
    if [[ "$(printf '' | decide)" != true ]]; then echo "self-test: an empty list must need a build" >&2; failures=$((failures + 1)); fi
    [[ $failures -eq 0 ]] && echo "needs-build: self-test passed"
    return $((failures > 0))
}

if [[ "${1:-}" == "--self-test" ]]; then self_test; exit $?; fi
decide
