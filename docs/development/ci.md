# Continuous integration

Two workflows guard `main`; a third builds releases ([Releasing](releasing.md)).

## CI (`.github/workflows/ci.yml`)

| Job | What it runs |
| --- | --- |
| **Changes** | Decides whether the pull request touches anything the build reads (`scripts/ci/needs-build.sh`). A `chore/release-*` pull request that changes only what `prepare.sh` changes (the two version keys of `Resources/Info.plist`, the changelogs, deleted fragments, `site/`) skips the build too (`scripts/ci/release-bump-only.py`): the push to `main` that merges it runs everything, and the release gate checks that run |
| **App tests** | `make verify-app`, which also fails on any compiler warning the build prints (`scripts/ci/compiler-warnings.sh`); on `main` also `make verify-app-one-thread`, the Swift Testing suites on a single pool thread ([Testing](testing.md#what-runs-by-default)) |
| **Packages and localizations** | `make verify-localizations` (translations, installer strings, the site, and the self-tests of the repository's scripts), then `make verify-packages`. The second runs even when the first failed |
| **Release build cache** | Only on `main`: the release configuration build, see [Build cache](#build-cache) |
| **verify** | The one check name branch protection requires. It passes when **App tests** and **Packages and localizations** passed, or when `Changes` succeeded and said nothing needs building and both were skipped |

`make verify` runs the same three parts locally; `make -j3 verify` runs them in parallel. In CI the package tests
and the localization checks share one macOS runner: together they still finish well before the app tests, and
macOS runners are what pull requests wait for.

### What a pull request skips

Only files that no build, test or check reads: `docs/`, the Markdown files at the repository root except
`CHANGELOG.md`, the issue templates, the pull request template, `CODEOWNERS` and `LICENSE`. Everything else runs
everything, including `CHANGELOG.md` and the fragments in `changelog.d/` (the public changelog page is checked
against them), `site/`, `scripts/`, `Resources/` and the workflows. An empty or unknown change list runs everything, and so does every push to `main`.

Do not skip jobs with `paths:` on the workflow: a required check that never starts leaves the pull request
waiting for it forever.

### Build cache

Compiling the app from scratch is most of the time. The build directory is cached per compiler and dependency set:
one cache for **App tests**, and one for **Packages and localizations** that holds the localization build and each
local package's `.build` together.
A checkout gives every file a new time, which would make the build system compile everything again.
`scripts/ci/restore-source-times.py` gives each unchanged file the time it had in the build that wrote the cache, so
only files whose content changed since are compiled.
Only runs on `main` save a cache; pull requests restore the newest one and compile what changed. Where the change
is decides how long that takes: a body edit inside a feature module such as `MacPocketWindowSwitcher`,
`MacPocketMenuBarOrganizer`, `MacPocketHomebrew`, `MacPocketScreenshot`, `MacPocketClipboard` or `MacPocketProcesses` builds in a fifth to a third of the time the same edit takes
inside `MacPocketApp` (5.9 s against 32.4 s for the organizer's service, 6.2 s against 33.1 s for the screenshot
service, 6.7 s against 28.5 s for a Homebrew screen, 6.0 s against 26.5 s for an organizer screen, 6.0 s against 26.1 s for a clipboard screen, 7.4 s against 30.1 s for the Task Manager page), an API change inside a feature module rebuilds only its dependents
(37 s against 125 s for the organizer's settings), and a public change in `MacPocketCore` still rebuilds nearly
everything, a little more with each module and its tests (153 s against 131 s after `MacPocketHomebrew`) ([ADR 0033](../decisions/0033-feature-modules.md)). A pull request's
own cache is private to it and never reused, so saving one only crowds out the entries that are.
Only files a run compiles print their warnings, so the warning check runs inside `make verify-app`, before the cache
is saved: a cache holding a file that warned would keep that warning quiet in every later run.

The release workflow builds the optimized app, which from scratch is most of a release, and a tag run cannot reuse
a cache saved by another tag. So every push to `main` also runs **Release build cache**: it builds the release
configuration on top of the newest release cache and saves it. A release tag points at a commit that has passed CI on
`main`, so the release restores that commit's own build and only packages, signs and notarizes. The job never fails
the run (`continue-on-error`): without a cache the release only takes longer.

### Superseded runs

A newer commit cancels the running CI of the same pull request, and on `main` the run of the older commit
(`concurrency: ci-<ref>` with `cancel-in-progress`). Only the newest commit on `main` is tagged, and superseded runs
would otherwise hold the macOS runners that pull requests wait for. The release workflow looks for a passing run of
the tagged commit, and a cancelled one counts as missing: to tag a commit whose run was cancelled, re-run that run
first (`gh run rerun <run id>`).

## PR rules (`.github/workflows/pr-rules.yml`)

Checks the title and the changelog (`scripts/check/pr-rules.sh`; see
[Changelog in pull requests](releasing.md#changelog-in-pull-requests)). It also refuses AI attribution in the title, the
description or any commit of the pull request (`Claude-Session:` and AI `Co-authored-by:` trailers at the start of a line,
"Generated with Claude" footers and links to Claude Code sessions), because squash merging carries those into `main`. It runs again when the title or the
labels change, which is why it is separate from CI: editing a title must not restart a build. Opening a pull request
with a label starts it twice; both runs finish and read the title and labels as they are at that moment. One must not
cancel the other: the newest run is the one the required check looks at, and a cancelled one blocks the merge.

## Dependency updates

Dependabot opens weekly pull requests titled `ci(deps): …` (GitHub Actions, grouped) and `build(deps): …`
(Swift packages), so they pass the PR rules and become valid commit messages.

## Adding a script check

A script with logic carries a `--self-test` and is listed in `verify-localizations` in the `Makefile`. Break the
behaviour on purpose once to confirm the self-test fails.
