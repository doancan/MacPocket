# Continuous integration

Two workflows guard `main`; a third builds releases ([Releasing](releasing.md)).

## CI (`.github/workflows/ci.yml`)

| Job | What it runs |
| --- | --- |
| **Changes** | Decides which of the other jobs the run needs (`scripts/ci/plan-jobs.py`): on a pull request by what its files can affect, on `main` by what has not passed yet |
| **App tests** | `make build-app-tests`, which also fails on any compiler warning (`scripts/ci/compiler-warnings.sh`), `make test-app` and `make verify-localized-keys` (every text in the code has a translation; the keys come out of the same build). On `main` also `make verify-app-one-thread`, the Swift Testing suites on a single pool thread ([Testing](testing.md#what-runs-by-default)) |
| **Packages and scripts** | `make verify-scripts` (installer strings, the site, and the self-tests of the repository's scripts), then `make verify-packages`. The second runs even when the first failed |
| **Release build cache** | Only the push to `main` that raises the app's version: the release configuration build, see [Build cache](#build-cache) |
| **verify** | The one check name branch protection requires. It passes when `Changes` succeeded and each of **App tests** and **Packages and scripts** either passed or was skipped because `Changes` said so |

`make verify` runs the same parts locally; `make -j3 verify` runs them in parallel. In CI the package tests
and the script checks share one macOS runner: together they still finish well before the app tests, and
macOS runners are what pull requests wait for.

### How the XCTest tests run

`swift test --parallel` starts a process for every test method, and starting it takes longer than most tests.
`scripts/ci/xctest-batches.py` gives each process a batch of whole classes instead and starts the next batch when a
core is free. It takes the list of tests from the build and requires a result for each of them by name, so a crash,
an early exit or a class that was not run fails the job, and a failed batch prints its full output. Classes of a batch
share their process: a test that changes process-wide state restores it, or its class goes into `ISOLATED_CLASSES` in
the script with the reason.

### What a pull request skips

`scripts/ci/needs-build.sh` sorts every changed path by what reads it; the widest answer counts.

| Changed files | Runs |
| --- | --- |
| `docs/` except `docs/assets/`, the Markdown files at the root except the changelogs, the issue and pull request templates, `CODEOWNERS`, `LICENSE` | nothing: no job reads them |
| `site/`, `site-src/`, `docs/assets/`, `changelog.d/`, `CHANGELOG.tr.md`, `scripts/` except `scripts/ci/` and `scripts/check/localizations.sh`, `release.yml`, `pr-rules.yml`, `dependabot.yml` | **Packages and scripts** |
| everything else, including `CHANGELOG.md` (a test reads it), and an empty or unknown list | both jobs |

A `chore/release-*` pull request that changes only what `prepare.sh` changes (the two version keys of
`Resources/Info.plist`, the changelogs, deleted fragments, `site/`; `scripts/ci/release-bump-only.py`) skips both
jobs. The push to `main` that merges it runs the checks and builds the release cache.

Before listing a path as skippable, look for its readers in `Sources`, `Tests`, the `Makefile` and `scripts/`.
Do not skip jobs with `paths:` on the workflow: a required check that never starts leaves the pull request
waiting for it forever.

### What a push to `main` skips

A push to `main` tests what has not been tested. A job that passes leaves a proof: an artifact named
after its part and the git tree it checked out (`tested-app-<tree>`, `tested-checks-<tree>`,
`tested-one-thread-<tree>`), kept for 30 days. Equal trees are equal content, file for file. A part counts as passed
for a commit when

- the artifact exists for exactly the commit's tree, and the run that uploaded it is a completed and successful run
  of `ci.yml`, for a pull request or a push, from a branch of this repository (never a fork); or
- the commit changes nothing the part reads, or is only a release bump, and the part counts as passed for its parent.

| Push to `main` | Runs |
| --- | --- |
| A pull request whose run tested this content: `main` did not move between its run and the merge | the build, its cache and the one-thread pass |
| A pull request that was behind `main`, a failed or cancelled run, no answer from the API | everything |
| A change to the site, a fragment or a document, on a tested parent | nothing more |
| A release bump on a tested parent | the checks and the release build cache |

So a green run on `main` always means that the content of its commit passed every part, once. The one-thread pass
belongs to `main` only: it needs the same test build that `main` makes for the cache anyway, and pull requests do
not wait for it. Why trees and artifacts: [ADR 0036](../decisions/0036-main-does-not-repeat-passed-tests.md).

### Build cache

Compiling the app from scratch is most of the time. The build directory of **App tests** is cached per compiler and
dependency set. **Packages and scripts** has no cache: the packages compile in about two minutes, while the app job runs.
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
Only files a run compiles print their warnings, so the warning check is part of `make build-app-tests`, before the cache
is saved: a cache holding a file that warned would keep that warning quiet in every later run.

The release workflow builds the optimized app, which from scratch is most of a release, and a tag run cannot reuse
a cache saved by another tag. So the push to `main` that raises the app's version also runs **Release build cache**:
it builds the release configuration and saves it. That commit is the one tagged, and the release only starts after
its CI run is complete, so it restores that build and only packages, signs and notarizes. Other pushes skip it:
nothing would use their release build. The job never fails the run (`continue-on-error`): without a cache the
release only takes longer.

### Superseded runs

A newer commit cancels the running CI of the same pull request, and on `main` the run of the older commit
(`concurrency: ci-<ref>` with `cancel-in-progress`). A cancelled run proves nothing, so the newer run does what the
older one left undone. Only the newest commit on `main` is tagged, and superseded runs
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

A script with logic carries a `--self-test` and is listed in `verify-scripts` in the `Makefile`. Break the
behaviour on purpose once to confirm the self-test fails.
