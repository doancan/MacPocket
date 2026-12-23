# 0036. Main does not repeat tests that passed on the pull request

Status: Accepted

## Context

A pull request run takes about a quarter of an hour, and the push to `main` that merged it ran everything again on
the same files. A release added another full run for a commit that only raises the version. macOS runners are scarce,
so these repeats also delayed the open pull requests. The repeat is only useful when `main` moved between the pull
request's run and its merge, because then the merged combination was never tested.

## Decision

A job that passes uploads an artifact named after its part and the git tree it checked out. A push to `main` skips a
part when that artifact exists for exactly its own tree and comes from a completed, successful run of `ci.yml` on a
branch of this repository, or when the commits since such a tree change nothing the part reads. Anything that cannot
be established means the part runs. The rules are in `scripts/ci/plan-jobs.py`, with a self-test for each refusal,
and described in [Continuous integration](../development/ci.md#what-a-push-to-main-skips).

Alternatives considered:

- **Comparing commits or branches** instead of trees: a squash merge has a new commit id, and being up to date with
  `main` is a statement about history, not about the tested files.
- **Requiring up-to-date branches or a merge queue**: both test every combination before the merge, at the price of
  more runs ([Merging pull requests](../runbooks/merging-pull-requests.md#why-branches-need-not-be-up-to-date)).

## Consequences

- The release gate is unchanged in meaning: a green run on `main` says that the commit's content passed every part.
- Someone who can push a branch to this repository can also write such an artifact. That is no new power: the same
  person can already change what the required check runs. A fork cannot, because its runs are refused.
- A part that starts to read another path has to be reflected in `scripts/ci/needs-build.sh`, or a change to that
  path is skipped on the pull request and on `main`.
- `main` still builds the app after every code merge, for the build cache and the one-thread pass.
