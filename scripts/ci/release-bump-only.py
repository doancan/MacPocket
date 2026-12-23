#!/usr/bin/env python3
"""Decides whether a change is only what `scripts/release/prepare.sh` changes for a release.

    python3 -I scripts/ci/release-bump-only.py <base-ref> [<head-ref>]     prints `true` or `false`
    python3 -I scripts/ci/release-bump-only.py --self-test

Such a change raises the version in Resources/Info.plist, folds the changelog fragments into CHANGELOG.md and
CHANGELOG.tr.md (deleting the fragments) and regenerates the site. None of that changes what the app job compiles
or tests, so its result for the content before the change also holds after it (scripts/ci/plan-jobs.py).

Anything else in the diff, any other Info.plist key, or a fragment that is added or edited rather than deleted,
prints `false`. So does a new `- **Area:** text` entry in CHANGELOG.md: WhatsNewTests checks that the app knows
every area the recent releases name.
"""
import plistlib
import subprocess
import sys

INFO_PLIST = "Resources/Info.plist"
VERSION_KEYS = {"CFBundleShortVersionString", "CFBundleVersion"}


def names_an_area(line):
    """Whether a changelog line is an entry with an area label, the only lines WhatsNewTests reads."""
    return line.startswith("- **") and ":**" in line


def is_release_bump(changes, plist_before, plist_after, added_changelog_lines=()):
    """`changes`: (status, path) pairs from `git diff --name-status`; plists: parsed dicts, or None if unchanged;
    `added_changelog_lines`: what the change adds to CHANGELOG.md."""
    if not changes or any(names_an_area(line) for line in added_changelog_lines):
        return False
    for status, path in changes:
        if path in ("CHANGELOG.md", "CHANGELOG.tr.md") and status == "M":
            continue
        if path.startswith("changelog.d/") and path != "changelog.d/README.md" and status == "D":
            continue
        if path.startswith("site/") and status in ("M", "A", "D"):
            continue
        if path == INFO_PLIST and status == "M":
            continue
        return False
    if plist_before is not None or plist_after is not None:
        if plist_before is None or plist_after is None:
            return False
        strip = lambda plist: {key: value for key, value in plist.items() if key not in VERSION_KEYS}
        if strip(plist_before) != strip(plist_after):
            return False
    return True


def git(*arguments):
    return subprocess.run(["git", *arguments], check=True, capture_output=True).stdout


def main(base, head):
    merge_base = git("merge-base", base, head).decode().strip()
    changes = []
    for line in git("diff", "--name-status", "--no-renames", merge_base, head).decode().splitlines():
        status, _, path = line.partition("\t")
        changes.append((status, path))
    before = after = None
    if any(path == INFO_PLIST for _, path in changes):
        before = plistlib.loads(git("show", f"{merge_base}:{INFO_PLIST}"))
        after = plistlib.loads(git("show", f"{head}:{INFO_PLIST}"))
    diff = git("diff", "--no-renames", "--unified=0", merge_base, head, "--", "CHANGELOG.md").decode()
    added = [line[1:] for line in diff.splitlines() if line.startswith("+") and not line.startswith("+++")]
    print("true" if is_release_bump(changes, before, after, added) else "false")


def self_test():
    plist = {"CFBundleShortVersionString": "1.5.0", "CFBundleVersion": "33", "LSMinimumSystemVersion": "26.0"}
    bumped = dict(plist, CFBundleShortVersionString="1.5.1", CFBundleVersion="34")
    release = [("M", "CHANGELOG.md"), ("M", "CHANGELOG.tr.md"), ("M", INFO_PLIST),
               ("D", "changelog.d/feat-x.md"), ("M", "site/changelog/index.html"), ("M", "site/tr/index.html")]
    cases = [
        (True, release, plist, bumped),
        (True, [("M", "CHANGELOG.md")], None, None),
        (False, [], None, None),
        (False, release + [("M", "Sources/MacPocketApp/MacPocketApp.swift")], plist, bumped),
        (False, release, plist, dict(bumped, LSMinimumSystemVersion="27.0")),
        (False, [("A", "changelog.d/feat-y.md")], None, None),
        (False, [("M", "changelog.d/feat-y.md")], None, None),
        (False, [("D", "changelog.d/README.md")], None, None),
        (False, [("M", "Resources/en.lproj/Localizable.strings")], None, None),
        (False, [("M", "scripts/release/prepare.sh")], None, None),
        (False, [("M", ".github/workflows/ci.yml")], None, None),
        (False, [("M", INFO_PLIST)], plist, None),
    ]
    failures = 0
    for expected, changes, before, after in cases:
        if is_release_bump(changes, before, after) != expected:
            print(f"self-test: expected {expected} for {changes}", file=sys.stderr)
            failures += 1
    for expected, line in [(True, "- The menu bar shows the time."), (True, "## 1.5.1 — December 24, 2026"),
                           (False, "- **Menu bar:** Shows the time.")]:
        if is_release_bump(release, plist, bumped, [line]) != expected:
            print(f"self-test: expected {expected} for the changelog line {line!r}", file=sys.stderr)
            failures += 1
    if failures == 0:
        print("release-bump-only: self-test passed")
    return 1 if failures else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    if len(sys.argv) not in (2, 3):
        sys.exit("usage: release-bump-only.py <base-ref> [<head-ref>] | --self-test")
    main(*(sys.argv[1:] + ["HEAD"])[:2])
