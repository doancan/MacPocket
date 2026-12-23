# Merging pull requests

Pull requests are merged by GitHub's auto-merge. Nobody needs to wait for CI or poll it: enable auto-merge once
and GitHub squash-merges the pull request the moment its required checks pass.

## Repository settings this relies on

| Setting | Value | Why |
| --- | --- | --- |
| Allowed merge methods | squash only | `main` has a linear history; the squash commit is the change's one commit |
| Allow auto-merge | on | a pull request merges itself when it is ready |
| Automatically delete head branches | on | merged branches do not pile up |
| Required checks on `main` | **verify** and **PR rules** | see [Continuous integration](../development/ci.md) |
| Require branches to be up to date (`strict`) | off | see below |

The rest of the protection of `main` is described in [Releasing](../development/releasing.md#protection-of-main).

## Merge a pull request

```sh
gh pr merge <number> --squash --auto
```

- Enable it while the checks are still running: the pull request merges when **verify** and **PR rules** pass
  and every conversation on it is resolved. When all checks have passed already, GitHub may refuse to enable
  auto-merge; merge directly with `gh pr merge <number> --squash`.
- A new push from someone with write access keeps auto-merge on; GitHub waits for the new commit's checks.
- A failing check does not merge anything. Push a fix and the pull request merges when the new run passes.
- `gh pr merge <number> --disable-auto` turns it off again, for example to hold a change back.
- A pull request that is up to date with `main` when it runs and merges is not tested a second time on `main`
  ([What a push to `main` skips](../development/ci.md#what-a-push-to-main-skips)).
- A documentation-only pull request skips the build ([What a pull request skips](../development/ci.md#what-a-pull-request-skips)),
  so it merges about a minute after it is opened.

The commit message is the pull request's title, which the **PR rules** check validates. GitHub uses the commit's
own subject instead when the pull request has a single commit, so keep that subject the same as the title, or
set it explicitly: `gh pr merge <number> --squash --auto --subject "<title> (#<number>)"`.

## Why branches need not be up to date

With `strict` on, a pull request may only merge after it contains the newest `main`. Every merge would then put
every other open pull request out of date, and each of them would need an update and a full CI run (about a quarter
of an hour on the scarce macOS runners) before it could merge. With several pull requests open, most of the runner
time would go to re-running unchanged work.

With `strict` off, a pull request merges on the result of its own run. The risk is two pull requests that pass on
their own but break together. That is covered after the merge, not before it:

- a push to `main` runs the full CI unless exactly that content already passed on the pull request. Two pull requests
  merged one after the other make a combination nobody tested, so the second one runs everything;
- a release only starts from a commit whose own CI run on `main` passed ([Releasing](../development/releasing.md));
- a broken `main` is fixed forward with a pull request like any other change.

If such breakage becomes frequent, a merge queue is the remedy, not `strict`: it tests the combination once
instead of re-running every open pull request.
