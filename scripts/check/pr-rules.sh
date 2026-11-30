#!/bin/bash
# Rules a pull request must meet before it merges. Squash merges use the PR title as the commit message, so the
# title is what the history and the release tooling see.
#   scripts/check/pr-rules.sh <title> [changed-file ...]   check one PR (PR_LABELS: space-separated labels)
#   scripts/check/pr-rules.sh --self-test                   check the rules themselves
# Rules:
#   1. The title is a Conventional Commit: type(scope)?: summary, with a known type.
#   2. The title does not use project-management words (task, sprint, story, epic, ticket, issue).
#   3. A feat, fix or perf change touches CHANGELOG.md (its Unreleased section), unless the PR has the
#      `no-changelog` label for a change users cannot notice.
set -euo pipefail

types="feat|fix|perf|refactor|docs|test|build|ci|chore|revert"
visible="feat|fix|perf"
banned='task|sprint|story|epic|ticket|issue'

# Prints the reason and returns 1 when the PR breaks a rule.
check() {
    local title="$1"; shift
    local labels="${PR_LABELS:-}"
    if ! [[ "$title" =~ ^(${types})(\([a-z0-9-]+\))?!?:\ .+ ]]; then
        echo "title: \"$title\" is not a Conventional Commit (<type>(<scope>): <summary>; types: ${types//|/, })" >&2
        return 1
    fi
    local type="${BASH_REMATCH[1]}"
    if printf '%s' "$title" | grep -Eiq "\\b(${banned})s?\\b"; then
        echo "title: \"$title\" uses a project-management word (${banned//|/, }); describe the change instead" >&2
        return 1
    fi
    if [[ "$type" =~ ^(${visible})$ ]] && [[ " $labels " != *" no-changelog "* ]]; then
        local file
        for file in "$@"; do [[ "$file" == "CHANGELOG.md" ]] && return 0; done
        echo "changelog: a $type change must add a line to the Unreleased section of CHANGELOG.md" >&2
        echo "           (or carry the no-changelog label when users cannot notice it)" >&2
        return 1
    fi
    return 0
}

self_test() {
    local failures=0
    expect() { # expect <pass|fail> <labels> <title> [files...]
        local want="$1" labels="$2" title="$3"; shift 3
        local got=pass
        PR_LABELS="$labels" check "$title" "$@" 2>/dev/null || got=fail
        if [[ "$got" != "$want" ]]; then echo "self-test: expected $want for \"$title\" [$labels] ($*), got $got" >&2; failures=$((failures + 1)); fi
    }
    expect pass "" "fix(disk-cleaner): stop suggesting access" CHANGELOG.md Sources/A.swift
    expect fail "" "fix(disk-cleaner): stop suggesting access" Sources/A.swift
    expect pass "no-changelog" "fix(ci): pin the runner image" .github/workflows/ci.yml
    expect pass "" "test(power): compare the streamed events" Tests/A.swift
    expect pass "" "docs: explain the release steps" docs/a.md
    expect pass "" "refactor(core)!: rename the scanner" Sources/A.swift
    expect fail "" "feat: add a page" Sources/A.swift
    expect fail "" "Fix the scanner" Sources/A.swift
    expect fail "" "fix: sprint-5 task cleanup" CHANGELOG.md
    expect fail "" "chore: close the issue" docs/a.md
    expect pass "" "chore: bump actions" .github/dependabot.yml
    expect pass "" "chore: tissue paper icons" Resources/a.png
    [[ $failures -eq 0 ]] && echo "pr-rules: self-test passed"
    return $((failures > 0))
}

if [[ "${1:-}" == "--self-test" ]]; then self_test; exit $?; fi
[[ $# -ge 1 ]] || { echo "usage: pr-rules.sh <title> [changed-file ...]" >&2; exit 2; }
check "$@"
