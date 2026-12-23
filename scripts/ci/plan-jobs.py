#!/usr/bin/env python3
"""Decides which CI jobs a run needs, so that content that was already tested is not tested again.

    python3 -I scripts/ci/plan-jobs.py pull-request <base-ref> <head-branch>
    python3 -I scripts/ci/plan-jobs.py push
    python3 -I scripts/ci/plan-jobs.py --self-test

Prints `name=value` lines for $GITHUB_OUTPUT:
    app            test: build and test the app; build: only build it, save the cache and run the one-thread pass;
                   skip: nothing to do
    checks         whether to run the package tests and the script checks
    release-cache  whether to build the release configuration for the coming tag
    tree           the git tree of the checked-out commit, the name the evidence of this run is stored under

A pull request runs what its changed files can affect (scripts/ci/needs-build.sh).

A push to main repeats nothing that is proven. Every job that passes uploads an artifact named after its part and
the tree it checked out, `tested-<part>-<tree>`. A part is proven for a commit when
  - such an artifact exists for exactly the commit's tree, and the run that uploaded it is a completed, successful
    run of this repository's CI workflow, for a pull request or a push, from a branch of this repository; or
  - the commit changes nothing the part reads (or is only a release bump, for the app) and the part is proven for
    its parent.
Equal trees mean equal content, whatever branch it was tested on. A pull request run tests the merge of its branch
into main, so its tree is the squash commit's tree only if main has not moved since; otherwise everything runs.
Whatever cannot be established (no artifact, another conclusion, a fork, an API error) counts as not proven.
"""
import json
import os
import plistlib
import subprocess
import sys
import time

WORKFLOW = ".github/workflows/ci.yml"
INFO_PLIST = "Resources/Info.plist"
SCRIPTS = os.path.dirname(os.path.abspath(__file__))
# How far back a chain of commits that change nothing a part reads is followed.
MAX_COMMITS = 20
# A pull request merges the moment its last check passes, seconds before GitHub marks the run itself completed.
COMPLETION_WAITS = 12
COMPLETION_WAIT_SECONDS = 5


def run(*arguments, **options):
    return subprocess.run(arguments, check=True, capture_output=True, text=True, **options).stdout.strip()


class Repository:
    """The checkout and the GitHub API, as far as the decision needs them."""

    def __init__(self, name):
        self.name = name

    def tree(self, commit):
        return run("git", "rev-parse", "--verify", f"{commit}^{{tree}}")

    def parent(self, commit):
        return run("git", "rev-parse", "--verify", f"{commit}^1")

    def needs(self, base, head):
        """`none`, `checks` or `all` for the changes between two commits. A renamed file counts under both names."""
        return run(f"{SCRIPTS}/needs-build.sh", input=run("git", "diff", "--name-only", "--no-renames", base, head))

    def merge_base(self, first, second):
        return run("git", "merge-base", first, second)

    def is_release_bump(self, base, head):
        return run(sys.executable, "-I", f"{SCRIPTS}/release-bump-only.py", base, head) == "true"

    def version(self, commit):
        text = run("git", "show", f"{commit}:{INFO_PLIST}")
        return plistlib.loads(text.encode())["CFBundleShortVersionString"]

    def api(self, path):
        return json.loads(run("gh", "api", f"repos/{self.name}/{path}", timeout=60))

    def runs_with_artifact(self, name):
        found = self.api(f"actions/artifacts?per_page=100&name={name}")["artifacts"]
        return sorted({artifact["workflow_run"]["id"] for artifact in found if artifact["name"] == name})

    def workflow_run(self, identifier):
        return self.api(f"actions/runs/{identifier}")

    def wait(self):
        time.sleep(COMPLETION_WAIT_SECONDS)


def is_trusted(run_record, repository_name):
    """Whether a run's artifacts prove anything. A fork can upload an artifact with any name from its own version of
    the workflow, so only branches of this repository count."""
    return (run_record["path"] == WORKFLOW
            and run_record["event"] in ("pull_request", "push")
            and run_record["repository"]["full_name"] == repository_name
            and (run_record["head_repository"] or {}).get("full_name") == repository_name)


def has_passing_run(repository, part, tree):
    for identifier in repository.runs_with_artifact(f"tested-{part}-{tree}"):
        record = repository.workflow_run(identifier)
        if not is_trusted(record, repository.name):
            log(f"run {identifier} has an artifact for {part}, but is not a CI run of a branch of this repository")
            continue
        for _ in range(COMPLETION_WAITS):
            if record["status"] == "completed":
                break
            repository.wait()
            record = repository.workflow_run(identifier)
        if record["status"] == "completed" and record["conclusion"] == "success":
            log(f"{part}: tree {tree} was tested by run {identifier}")
            return True
        log(f"run {identifier} is not a proof for {part}: {record['status']}, {record['conclusion']}")
    return False


def reads_change(repository, part, base, head):
    needs = repository.needs(base, head)
    if part == "checks":
        return needs != "none"
    return needs not in ("none", "checks") and not repository.is_release_bump(base, head)


def is_proven(repository, part, commit):
    try:
        for _ in range(MAX_COMMITS):
            if has_passing_run(repository, part, repository.tree(commit)):
                return True
            parent = repository.parent(commit)
            if reads_change(repository, part, parent, commit):
                break
            log(f"{part}: {commit[:12]} changes nothing it reads, looking at its parent")
            commit = parent
    except (subprocess.SubprocessError, OSError, ValueError, KeyError, TypeError) as error:
        log(f"{part}: {type(error).__name__}: {error}")
    log(f"{part}: not proven, it runs")
    return False


def plan_pull_request(repository, base, branch):
    base = repository.merge_base(base, "HEAD")
    # The push to main that merges a release bump runs the checks and builds the release cache.
    if branch.startswith("chore/release-") and repository.is_release_bump(base, "HEAD"):
        needs = "none"
    else:
        needs = repository.needs(base, "HEAD")
    return {"app": "skip" if needs in ("none", "checks") else "test",
            "checks": needs != "none", "release-cache": False}


def plan_push(repository, commit):
    if not is_proven(repository, "app", commit):
        app = "test"
    else:
        # The one-thread pass runs only on main, once for each content. Its job also saves the build cache.
        app = "skip" if is_proven(repository, "one-thread", commit) else "build"
    try:
        is_release = repository.version(commit) != repository.version(repository.parent(commit))
    except (subprocess.SubprocessError, OSError, ValueError, KeyError) as error:
        log(f"release cache: {type(error).__name__}: {error}")
        is_release = True
    return {"app": app, "checks": not is_proven(repository, "checks", commit), "release-cache": is_release}


def log(message):
    print(f"plan-jobs: {message}", file=sys.stderr)


def output(plan):
    for name, value in plan.items():
        print(f"{name}={str(value).lower() if isinstance(value, bool) else value}")


def self_test():
    name = "owner/app"
    passed = {"path": WORKFLOW, "event": "pull_request", "status": "completed", "conclusion": "success",
              "repository": {"full_name": name}, "head_repository": {"full_name": name}}

    class Fake(Repository):
        """Commits are c0, c1, …; c<n>'s parent is c<n-1> and its tree is t<n>."""
        def __init__(self, needs=(), bumps=(), runs=(), later=(), versions=None, broken=()):
            super().__init__(name)
            self.change, self.bumps, self.versions = dict(needs), set(bumps), versions or {}
            self.runs, self.later, self.broken, self.waits = dict(runs), dict(later), set(broken), 0
        def tree(self, commit): return "t" + commit[1:]
        def parent(self, commit):
            if commit == "c0": raise subprocess.CalledProcessError(128, "git")
            return f"c{int(commit[1:]) - 1}"
        def needs(self, base, head): return self.change.get(head, "all")
        def merge_base(self, first, second): return first
        def is_release_bump(self, base, head): return head in self.bumps
        def version(self, commit): return self.versions.get(commit, "1.0")
        def runs_with_artifact(self, artifact):
            if "api" in self.broken: raise subprocess.CalledProcessError(1, "gh")
            return [i for i, (artifacts, _) in self.runs.items() if artifact in artifacts]
        def workflow_run(self, identifier):
            return self.later[identifier] if self.waits and identifier in self.later else self.runs[identifier][1]
        def wait(self): self.waits += 1

    def proof(tree, *parts, **changes):
        return ([f"tested-{part}-{tree}" for part in parts], dict(passed, **changes))

    everything = {"app": "test", "checks": True, "release-cache": False}
    merged = {"app": "build", "checks": False, "release-cache": False}
    nothing = {"app": "skip", "checks": False, "release-cache": False}
    in_progress = {"status": "in_progress", "conclusion": None}
    main_run = {"event": "push"}
    pushes = [
        ("no run at all", everything, Fake()),
        ("the same tree passed on the pull request", merged, Fake(runs={1: proof("t2", "app", "checks")})),
        ("another tree passed", everything, Fake(runs={1: proof("t9", "app", "checks")})),
        ("only the parent's tree passed", everything, Fake(runs={1: proof("t1", "app", "checks", "one-thread")})),
        ("the run failed", everything, Fake(runs={1: proof("t2", "app", "checks", conclusion="failure")})),
        ("the run was cancelled", everything, Fake(runs={1: proof("t2", "app", "checks", conclusion="cancelled")})),
        ("a fork's run", everything,
         Fake(runs={1: proof("t2", "app", "checks", head_repository={"full_name": "fork/app"})})),
        ("a deleted fork's run", everything, Fake(runs={1: proof("t2", "app", "checks", head_repository=None)})),
        ("another workflow", everything,
         Fake(runs={1: proof("t2", "app", "checks", path=".github/workflows/other.yml")})),
        ("another event", everything, Fake(runs={1: proof("t2", "app", "checks", event="workflow_dispatch")})),
        ("a failed run next to a passed one", merged,
         Fake(runs={1: proof("t2", "app", "checks", conclusion="failure"), 2: proof("t2", "app", "checks")})),
        ("the run never completes", everything, Fake(runs={1: proof("t2", "app", "checks", **in_progress)})),
        ("the run completes a moment later", merged,
         Fake(runs={1: proof("t2", "app", "checks", **in_progress)}, later={1: passed})),
        ("the run fails a moment later", everything,
         Fake(runs={1: proof("t2", "app", "checks", **in_progress)}, later={1: dict(passed, conclusion="failure")})),
        ("the API does not answer", everything, Fake(runs={1: proof("t2", "app", "checks")}, broken={"api"})),
        ("a malformed run", everything, Fake(runs={1: (["tested-app-t2", "tested-checks-t2"], {})})),
        ("the pull request skipped the app tests", dict(everything, checks=False),
         Fake(runs={1: proof("t2", "checks")})),
        ("a site change on a tested parent", nothing,
         Fake(needs={"c2": "checks"},
              runs={1: proof("t2", "checks"), 2: proof("t1", "app"), 3: proof("t1", "one-thread", **main_run)})),
        ("a site change on an untested parent", dict(everything, checks=False),
         Fake(needs={"c2": "checks"}, runs={1: proof("t2", "checks")})),
        ("a documentation change on a tested parent", nothing,
         Fake(needs={"c2": "none"}, runs={1: proof("t1", "app", "checks", "one-thread")})),
        ("a site change whose parent's main run was cancelled", merged,
         Fake(needs={"c2": "checks"}, runs={1: proof("t2", "checks"), 2: proof("t1", "app"),
                                            3: proof("t1", "one-thread", conclusion="cancelled", **main_run)})),
        ("a release bump on a tested parent", {"app": "skip", "checks": True, "release-cache": True},
         Fake(bumps={"c2"}, versions={"c2": "1.1"}, runs={1: proof("t1", "app", "checks", "one-thread")})),
        ("a release bump on an untested parent", {"app": "test", "checks": True, "release-cache": True},
         Fake(bumps={"c2"}, versions={"c2": "1.1"}, runs={1: proof("t1", "checks")})),
        ("a release with other changes", {"app": "test", "checks": True, "release-cache": True},
         Fake(versions={"c2": "1.1"}, runs={1: proof("t1", "app", "checks", "one-thread")})),
        ("a chain without a tested commit", everything, Fake(needs={"c2": "none", "c1": "none"})),
    ]
    pull_requests = [
        ("code", everything, "feat/x", Fake()),
        ("the site", dict(nothing, checks=True), "feat/x", Fake(needs={"HEAD": "checks"})),
        ("documentation", nothing, "docs/x", Fake(needs={"HEAD": "none"})),
        ("a release bump", nothing, "chore/release-1.1", Fake(bumps={"HEAD"})),
        ("a release branch with other changes", everything, "chore/release-1.1", Fake()),
        ("a release bump on another branch", everything, "feat/x", Fake(bumps={"HEAD"})),
        ("an unknown answer", everything, "feat/x", Fake(needs={"HEAD": ""})),
    ]
    global log
    real_log, log = log, lambda message: None
    results = [(f"push, {case}", want, plan_push(fake, "c2")) for case, want, fake in pushes]
    results += [(f"pull request, {case}", want, plan_pull_request(fake, "c1", branch))
                for case, want, branch, fake in pull_requests]
    long_chain = Fake(needs={f"c{n}": "none" for n in range(1, 100)}, runs={1: proof("t0", "app", "checks", "one-thread")})
    results.append(("push, a chain that is too long", everything, plan_push(long_chain, "c99")))
    log = real_log
    failures = [f"self-test: {case}: expected {want}, got {got}" for case, want, got in results if want != got]
    print("\n".join(failures) if failures else "plan-jobs: self-test passed", file=sys.stderr if failures else sys.stdout)
    return 1 if failures else 0


def main(arguments):
    repository = Repository(os.environ.get("GITHUB_REPOSITORY", ""))
    if arguments == ["push"]:
        plan = plan_push(repository, run("git", "rev-parse", "HEAD"))
    elif len(arguments) == 3 and arguments[0] == "pull-request":
        plan = plan_pull_request(repository, *arguments[1:])
    else:
        sys.exit("usage: plan-jobs.py pull-request <base-ref> <head-branch> | push | --self-test")
    output(dict(plan, tree=repository.tree("HEAD")))


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    main(sys.argv[1:])
