# 0015. Changelog fragments

Status: Accepted

## Context

Every `feat`, `fix` and `perf` pull request added its line to the `## Unreleased` sections at the top of
`CHANGELOG.md` and `CHANGELOG.tr.md`. All of those lines sit at the end of the same few sections, so merging one
pull request put every other open one in conflict: each had to be rebased, which restarted its CI run (20 to 45
minutes) and the wait for the next merge. With several changes in flight this cost hours a day and grew with the
number of open pull requests.

## Decision

A pull request does not edit the changelogs. It adds one file, `changelog.d/<name>.md`, named after its branch,
that holds its entries in both languages in the changelogs' own format: `## en`, then `## tr`, each with
`### Section` headings and plain `- text` bullets (`changelog.d/README.md`; before 1.5.4 they read `- **Area:** text`). New files never conflict.

- `scripts/site/build-changelog.py` is the one parser of the fragments. Every check that reads `## Unreleased`
  (the parity check, the site check run by `make verify-localizations`, the release preflight) folds the pending
  fragments in first, so a fragment is checked like any entry: the Turkish part must mirror the English part, in
  the fragment and in the folded file. A file in `changelog.d/` that is not a fragment or `README.md` fails the
  check instead of being skipped. A local app build reads only released versions and ignores fragments, as it
  ignores `## Unreleased`.
- `scripts/release/prepare.sh` folds the fragments into the `## Unreleased` sections, after the entries already
  there and in file name order, turns them into the release's section, and deletes the fragments, all in the
  release commit. It validates the folded result on copies before anything in the repository changes.
- The PR rules require a fragment from a `feat`, `fix` or `perf` pull request (or the `no-changelog` label) and
  refuse an edit to `CHANGELOG.md` or `CHANGELOG.tr.md` unless the title is `chore(release): …` (the release
  commit) or `docs(changelog): …` (a correction to published notes).
- The entries already in `## Unreleased` when this was introduced stay there; the first release merges them with
  the fragments.

## Consequences

- Open pull requests no longer conflict with each other over release notes, so a merge does not restart the
  others' CI.
- The order of a release's entries follows the fragment names, not the merge order. What's New, the landing page
  and the update dialog lead with the first entries, so the release pull request reorders the section when a
  different entry should come first.
- The pending notes are spread over several files until the release; `prepare.sh --check` or
  `build-changelog.py --fold` shows them assembled.
- Two pull requests that each pass on their own can fail together when they give the same new English area two
  different Turkish labels: that rule can only be checked on the folded files, and `main` does not require a branch
  to be up to date. The site check then fails on `main` and on every later pull request until one label is fixed.
- A pull request that still edits `## Unreleased` fails the PR rules and moves its lines into a fragment.
- Releasing without `prepare.sh` would leave the fragments out of the release; the runbook requires it.
