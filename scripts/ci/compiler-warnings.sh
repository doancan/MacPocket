#!/bin/bash
# Fails when the compiler printed a warning. `treatAllWarnings(as: .error)` in Package.swift does not promote every
# diagnostic: some concurrency diagnostics stay warnings and would otherwise pass CI unnoticed.
#   scripts/ci/compiler-warnings.sh swift build --build-tests   runs the command, shows its full output, then checks it
#   scripts/ci/compiler-warnings.sh --log <file>                checks a saved build log
#   scripts/ci/compiler-warnings.sh --self-test
#
# A warning is a diagnostic header, `<file>:<line>:<column>: warning: ...` (or `<unknown>:0: warning:` for one
# without a location). The compiler repeats the message under the source excerpt (`| ... warning: ...`); those
# lines are not headers, and the list is deduplicated, so each warning counts once. Nothing is excluded: the
# packages under Packages/ are part of this repository, and SwiftPM prints no warnings for remote dependencies.
# Linker and SwiftPM notices (`ld: warning:`, `warning: 'pkg': ...`) have no source location and are not checked.
#
# Only files the build compiles print their warnings. CI restores a build cache, so the check must fail before that
# cache is saved: a cache holding a file that warned would keep the warning quiet in every later run.
set -euo pipefail

ESC=$'\033'

# Prints each distinct warning header in the log, colours removed.
warnings_in() {
    [[ -r "$1" ]] || { echo "compiler-warnings: cannot read $1" >&2; return 2; }
    sed -e "s/${ESC}\[[0-9;]*m//g" "$1" \
        | grep -E '^([^[:space:]|][^:]*:[0-9]+:[0-9]+|<unknown>:0): warning: ' \
        | sort -u || true
}

check_log() {
    local found
    found="$(warnings_in "$1")"
    if [[ -z "$found" ]]; then echo "compiler-warnings: none"; return 0; fi
    echo "compiler-warnings: $(printf '%s\n' "$found" | wc -l | tr -d ' ') warning(s); fix each cause:" >&2
    printf '%s\n' "$found" >&2
    return 1
}

run_and_check() {
    local log status=0
    log="$(mktemp -t compiler-warnings)"
    trap "rm -f '$log'" EXIT
    "$@" 2>&1 | tee "$log" || status=$?
    if [[ $status -ne 0 ]]; then check_log "$log" || true; return "$status"; fi
    check_log "$log"
}

self_test() {
    local failures=0 dir
    dir="$(mktemp -d -t compiler-warnings-test)"
    trap "rm -rf '$dir'" EXIT
    expect() { # expect <pass|fail> <description> <log text>
        local want="$1" description="$2" got=pass
        printf '%b' "$3" > "$dir/log"
        check_log "$dir/log" > /dev/null 2>&1 || got=fail
        if [[ "$got" != "$want" ]]; then echo "self-test: expected $want for $description (got $got)" >&2; failures=$((failures + 1)); fi
    }
    expect pass "an empty log" ''
    expect pass "a clean build" '[12/40] Compiling MacPocketCore USBEject.swift\nBuild complete! (12.3s)\n'
    expect fail "a plain warning" '/w/Sources/A.swift:3:7: warning: variable x was never used\n'
    expect fail "a coloured warning" '/w/Sources/A.swift:262:17: \033[1;33mwarning: \033[1;39mstored property is mutable\033[0;0m\n'
    expect fail "a warning without a location" '<unknown>:0: warning: some flag is deprecated\n'
    expect fail "a warning in a local package" '/w/Packages/AIUsageKit/Sources/U.swift:1:1: warning: unused\n'
    expect pass "an error alone" '/w/Sources/A.swift:3:7: error: cannot find x in scope\n'
    expect pass "a note" '/w/Sources/A.swift:3:7: note: did you mean y\n'
    expect pass "the source excerpt echo alone" '    |                 `- warning: stored property is mutable\n'
    expect pass "a linker notice" 'ld: warning: ignoring duplicate libraries\n'
    expect pass "a test log line quoting the word" 'Test Case testWarning: warning: shown passed (0.001 seconds)\n'
    printf '%b' '/w/A.swift:1:1: warning: x\n    | `- warning: x\n/w/A.swift:1:1: warning: x\n' > "$dir/twice"
    if [[ "$(warnings_in "$dir/twice" | wc -l | tr -d ' ')" != 1 ]]; then
        echo "self-test: a warning printed twice must count once" >&2; failures=$((failures + 1))
    fi
    if (run_and_check false) > /dev/null 2>&1; then echo "self-test: a failing command must fail" >&2; failures=$((failures + 1)); fi
    [[ $failures -eq 0 ]] && echo "compiler-warnings: self-test passed"
    return $((failures > 0))
}

case "${1:-}" in
    --self-test) self_test ;;
    --log) [[ $# -eq 2 ]] || { echo "usage: $0 --log <file>" >&2; exit 2; }; check_log "$2" ;;
    "") echo "usage: $0 <command...> | --log <file> | --self-test" >&2; exit 2 ;;
    *) run_and_check "$@" ;;
esac
