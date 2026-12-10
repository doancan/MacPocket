#!/bin/bash
# Rules a pull request must meet before it merges. Squash merges use the PR title as the commit message, so the
# title is what the history and the release tooling see.
#   scripts/check/pr-rules.sh <title> [changed-file ...]   check one PR (PR_LABELS: space-separated labels)
#   scripts/check/pr-rules.sh --self-test                   check the rules themselves
# Rules:
#   1. The title is a Conventional Commit: type(scope)?: summary, with a known type.
#   2. The title does not use project-management words (task, sprint, story, epic, ticket, issue).
#   3. A feat, fix or perf change adds a changelog fragment, changelog.d/<name>.md, with its entries in English and
#      Turkish, unless the PR has the `no-changelog` label for a change users cannot notice. That the fragment is
#      well formed and its two languages say the same is checked by `build-changelog.py --check` in `make verify`.
#   4. Only the release commit (`chore(release): …`) and a correction of published notes (`docs(changelog): …`)
#      edit CHANGELOG.md or CHANGELOG.tr.md. Every other PR writes a fragment, so open PRs never change the same
#      lines (docs/decisions/0015-changelog-fragments.md).
set -euo pipefail

types="feat|fix|perf|refactor|docs|test|build|ci|chore|revert"
visible="feat|fix|perf"
banned='task|sprint|story|epic|ticket|issue'
# AI attribution the owner never wants in the history: session trailers and AI co-author trailers (at the start of a
# line, so prose that names them passes), "Generated with Claude" footers and links to Claude Code sessions.
attribution='^[[:space:]]*(Claude-Session:|Co-authored-by:.*(claude|anthropic|openai|copilot|gpt))|Generated with \[?Claude|https?://(claude\.ai/code|claude\.com/claude-code)'

# Prints the reason and returns 1 when the PR breaks a rule.
check() {
    local title="$1"; shift
    local labels="${PR_LABELS:-}"
    if ! [[ "$title" =~ ^(${types})(\([a-z0-9-]+\))?!?:\ .+ ]]; then
        echo "title: \"$title\" is not a Conventional Commit (<type>(<scope>): <summary>; types: ${types//|/, })" >&2
        return 1
    fi
    local type="${BASH_REMATCH[1]}"
    if printf '%s\n%s' "$title" "${PR_TEXT:-}" | grep -Eiq "$attribution"; then
        echo "attribution: the title, description or a commit message carries an AI attribution line; remove it:" >&2
        printf '%s\n%s' "$title" "${PR_TEXT:-}" | grep -Ei "$attribution" | sed 's/^/           /' >&2
        return 1
    fi
    if printf '%s' "$title" | grep -Eiq "\\b(${banned})s?\\b"; then
        echo "title: \"$title\" uses a project-management word (${banned//|/, }); describe the change instead" >&2
        return 1
    fi
    local file fragment=0 changelog=""
    for file in "$@"; do
        [[ "$file" =~ ^changelog\.d/[a-z0-9][a-z0-9-]*\.md$ ]] && fragment=1
        [[ "$file" == "CHANGELOG.md" || "$file" == "CHANGELOG.tr.md" ]] && changelog="$file"
    done
    if [[ -n "$changelog" ]] && ! [[ "$title" =~ ^(chore\(release\)|docs\(changelog\)):\  ]]; then
        echo "changelog: $changelog is edited only by the release (chore(release): …) or to correct published notes" >&2
        echo "           (docs(changelog): …); add the entries as a fragment in changelog.d/ instead (see changelog.d/README.md)" >&2
        return 1
    fi
    if [[ "$type" =~ ^(${visible})$ ]] && [[ " $labels " != *" no-changelog "* ]] && [[ $fragment -eq 0 ]]; then
        echo "changelog: a $type change must add a fragment, changelog.d/<name>.md, with its entries in English and" >&2
        echo "           Turkish (see changelog.d/README.md), or carry the no-changelog label when users cannot notice it" >&2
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
    expect pass "" "fix(disk-cleaner): stop suggesting access" changelog.d/fix-disk-cleaner-access.md Sources/A.swift
    expect pass "" "perf(disk-cleaner): scan faster" changelog.d/perf-scan-2.md
    expect fail "" "fix(disk-cleaner): stop suggesting access" Sources/A.swift
    expect fail "" "fix(disk-cleaner): stop suggesting access" changelog.d/README.md Sources/A.swift
    expect fail "" "fix(disk-cleaner): stop suggesting access" changelog.d/Fix_Access.md Sources/A.swift
    expect fail "" "fix(disk-cleaner): stop suggesting access" changelog.d/fix-access.txt Sources/A.swift
    expect fail "" "fix(disk-cleaner): stop suggesting access" changelog.d/nested/fix-access.md Sources/A.swift
    expect fail "" "fix(disk-cleaner): stop suggesting access" CHANGELOG.md CHANGELOG.tr.md Sources/A.swift
    expect fail "" "fix(disk-cleaner): stop suggesting access" changelog.d/fix-access.md CHANGELOG.md CHANGELOG.tr.md
    expect fail "no-changelog" "refactor(core): rename the scanner" CHANGELOG.tr.md
    expect fail "" "perf(disk-cleaner): scan faster" docs/CHANGELOG.md docs/CHANGELOG.tr.md
    expect pass "" "chore(release): 1.4.0" CHANGELOG.md CHANGELOG.tr.md changelog.d/fix-access.md Resources/Info.plist
    expect pass "" "docs(changelog): correct the 1.3.5 notes" CHANGELOG.md CHANGELOG.tr.md
    expect fail "" "chore(release-notes): 1.4.0" CHANGELOG.md CHANGELOG.tr.md
    expect pass "no-changelog" "fix(ci): pin the runner image" .github/workflows/ci.yml
    expect pass "" "test(power): compare the streamed events" Tests/A.swift
    expect pass "" "docs: explain the release steps" docs/a.md
    expect pass "" "refactor(core)!: rename the scanner" Sources/A.swift
    expect fail "" "feat: add a page" Sources/A.swift
    expect fail "" "Fix the scanner" Sources/A.swift
    expect fail "" "fix: sprint-5 task cleanup" changelog.d/fix-cleanup.md
    expect fail "" "chore: close the issue" docs/a.md
    expect pass "" "chore: bump actions" .github/dependabot.yml
    expect pass "" "chore: tissue paper icons" Resources/a.png
    PR_TEXT=$'Fixes the scanner.\n\nCo-authored-by: Claude Opus 5.5 <noreply@anthropic.com>' expect fail "" "fix(ci): pin the runner image" .github/workflows/ci.yml
    PR_TEXT=$'Body\n\nClaude-Session: https://claude.ai/code/session_x' expect fail "" "docs: explain the release steps" docs/a.md
    PR_TEXT=$'🤖 Generated with [Claude Code](https://claude.com/claude-code)' expect fail "" "docs: explain the release steps" docs/a.md
    PR_TEXT=$'A Claude Code session in a terminal is no longer stopped.' expect pass "" "docs: explain the release steps" docs/a.md
    PR_TEXT=$'The check fails on a `Claude-Session:` trailer or an AI `Co-authored-by:` trailer.' expect pass "" "docs: explain the release steps" docs/a.md
    PR_TEXT=$'Body\n\nco-authored-by: GitHub Copilot <copilot@github.com>' expect fail "" "docs: explain the release steps" docs/a.md
    [[ $failures -eq 0 ]] && echo "pr-rules: self-test passed"
    return $((failures > 0))
}

if [[ "${1:-}" == "--self-test" ]]; then self_test; exit $?; fi
[[ $# -ge 1 ]] || { echo "usage: pr-rules.sh <title> [changed-file ...]" >&2; exit 2; }
check "$@"
