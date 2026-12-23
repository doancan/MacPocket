#!/usr/bin/env python3
"""Runs the app's XCTest tests in parallel processes that each take a batch of test classes.

    python3 -I scripts/ci/xctest-batches.py              runs every XCTest test of the last test build
    python3 -I scripts/ci/xctest-batches.py --self-test

`swift test --parallel` starts one process for every test method, and starting the process takes far longer than
most tests. Here a batch of classes shares a process, and one worker per core takes the next batch when it is done,
so no test durations have to be known to keep the workers busy.

Every listed test has to report a result. A test that is listed and does not report one (a crash, an early exit, a
class the runner did not find) fails the run by name, and so does a result for a test that was not listed; the exit
status of each process counts as well. Build the tests first: this script does not.
"""
import collections
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile
import time

# A batch is closed when it holds this many tests. Smaller batches balance better, larger ones start less often.
BATCH_TESTS = 60
# Far more than any batch needs; a test that hangs fails here with its batch's output, not at the job's time limit.
BATCH_TIMEOUT_SECONDS = 300
# Test classes whose tests cannot share a process, as "Module.Class", with the reason. Each test gets its own.
ISOLATED_CLASSES = {}
SLOWEST_SHOWN = 10

LISTED = re.compile(r"^(\w+)\.(\w+)/(\w+)$")
# A test that skips where it used to run is lost coverage, so the reasons are part of the summary.
SKIP_REASON = re.compile(r"Test skipped - (.+)")
# Anywhere in the line: what a test prints without a newline ends up in front of the runner's own message.
REPORTED = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed|skipped) \((\d+\.\d+) seconds\)")


def parse_listing(text):
    """The listed tests as (module, class, method). A line of another shape is an error, not something to skip."""
    tests = []
    for line in filter(None, map(str.strip, text.splitlines())):
        match = LISTED.match(line)
        if not match:
            raise ValueError(f"not a test name: {line!r}")
        tests.append(match.groups())
    if not tests:
        raise ValueError("the build lists no XCTest tests")
    if len(set(tests)) != len(tests):
        raise ValueError("the build lists a test twice")
    return tests


def make_batches(tests, size=BATCH_TESTS, isolated=ISOLATED_CLASSES):
    """Batches of (module, filters, tests). Classes stay whole, and a batch holds one module: each test target is a
    bundle of its own."""
    batches, by_class = [], {}
    for test in tests:
        by_class.setdefault(test[:2], []).append(test)
    unknown = set(isolated) - {".".join(key) for key in by_class}
    if unknown:
        raise ValueError(f"isolated classes that do not exist: {', '.join(sorted(unknown))}")
    open_batches = {}
    for (module, name), members in by_class.items():
        if f"{module}.{name}" in isolated:
            batches += [(module, [f"{module}.{name}/{test[2]}"], [test]) for test in members]
            continue
        batch = open_batches.get(module)
        if batch is None or len(batch[2]) + len(members) > size:
            batch = open_batches[module] = (module, [], [])
            batches.append(batch)
        batch[1].append(f"{module}.{name}")
        batch[2].extend(members)
    # The largest first, so that no long batch starts when the others are finishing.
    return sorted(batches, key=lambda batch: -len(batch[2]))


def problems_in(tests, output, status):
    """What is wrong with a finished batch, one line each; empty when every test passed or was skipped."""
    results = {}
    for module, name, method, result, _ in REPORTED.findall(output):
        results.setdefault((module, name, method), set()).add(result)
    spell = lambda test: f"{test[0]}.{test[1]}/{test[2]}"
    problems = [f"failed: {spell(test)}" for test in tests if "failed" in results.get(test, ())]
    problems += [f"did not report a result: {spell(test)}" for test in tests if test not in results]
    problems += [f"ran without being listed: {spell(test)}" for test in sorted(set(results) - set(tests))]
    if status != 0 and not problems:
        problems.append(f"the test process ended with status {status} although every test passed")
    return problems


def run_batch(command, tests, environment, timeout=BATCH_TIMEOUT_SECONDS):
    """Runs one batch. Returns (problems, output, seconds)."""
    started = time.monotonic()
    # A file, not a pipe: a process a test leaves behind would keep a pipe open, and the run waiting for it.
    with tempfile.TemporaryFile() as output:
        try:
            status = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT,
                                    timeout=timeout, env=environment).returncode
        except subprocess.TimeoutExpired:
            status = f"timeout after {timeout} s"
        output.seek(0)
        text = output.read().decode("utf-8", "replace")
    return problems_in(tests, text, status), text, time.monotonic() - started


def test_environment():
    """What `swift test` sets for a test process. The Swift Testing suites have their own run."""
    platform = capture("xcrun", "--sdk", "macosx", "--show-sdk-platform-path")
    return dict(os.environ, SWIFT_TESTING_ENABLED="0",
                DYLD_FRAMEWORK_PATH=f"{platform}/Developer/Library/Frameworks",
                DYLD_LIBRARY_PATH=f"{platform}/Developer/usr/lib")


def capture(*command):
    return subprocess.run(command, check=True, stdout=subprocess.PIPE, text=True).stdout.strip()


def self_test():
    failures = []
    def expect(case, want, got):
        if want != got:
            failures.append(f"self-test: {case}: expected {want}, got {got}")

    def rejects(case, function, *arguments):
        try:
            function(*arguments)
        except ValueError:
            return
        failures.append(f"self-test: {case} must be refused")

    a1, a2, b1, c1 = ("Core", "A", "test1"), ("Core", "A", "test2"), ("Core", "B", "test1"), ("App", "C", "test1")
    expect("a listing", [a1, c1], parse_listing("Core.A/test1\nApp.C/test1\n"))
    rejects("an empty listing", parse_listing, "\n")
    rejects("a line that is not a test", parse_listing, "Core.A/test1\nwarning: something\n")
    rejects("a test listed twice", parse_listing, "Core.A/test1\nCore.A/test1\n")

    everything = [a1, a2, b1, c1]
    batches = make_batches(everything, 2, {})
    expect("whole classes, one module in a batch, largest first",
           [("Core", ["Core.A"], [a1, a2]), ("Core", ["Core.B"], [b1]), ("App", ["App.C"], [c1])], batches)
    expect("small classes share a batch", [("Core", ["Core.A", "Core.B"], [a1, a2, b1]), ("App", ["App.C"], [c1])],
           make_batches(everything, 60, {}))
    isolated = make_batches(everything, 60, {"Core.A": "reason"})
    expect("an isolated class gets a process for each test", [["Core.A/test1"], ["Core.A/test2"]],
           [filters for _, filters, tests in isolated if tests[0][1] == "A"])
    for made in (batches, isolated):
        expect("no test is lost", sorted(everything), sorted(test for _, _, tests in made for test in tests))
    rejects("an isolated class that does not exist", make_batches, everything, 60, {"Core.Gone": "reason"})

    def line(test, result):
        return f"Test Case '-[{test[0]}.{test[1]} {test[2]}]' {result} (0.001 seconds).\n"
    passed = line(a1, "passed") + line(a2, "passed")
    expect("all passed", [], problems_in([a1, a2], passed, 0))
    expect("a skipped test", [], problems_in([a1, a2], line(a1, "passed") + line(a2, "skipped"), 0))
    expect("output in front of the result", [], problems_in([a1], "no newline" + line(a1, "passed"), 0))
    expect("a failed test", ["failed: Core.A/test2"],
           problems_in([a1, a2], line(a1, "passed") + line(a2, "failed"), 1))
    expect("a failed test with a clean exit", ["failed: Core.A/test1"], problems_in([a1], line(a1, "failed"), 0))
    expect("a crash", ["did not report a result: Core.A/test2"], problems_in([a1, a2], line(a1, "passed"), -11))
    expect("a test dropped by a clean exit", ["did not report a result: Core.A/test2"],
           problems_in([a1, a2], line(a1, "passed"), 0))
    expect("nothing ran", 2, len(problems_in([a1, a2], "Executed 0 tests", 0)))
    expect("a test that was not listed", ["ran without being listed: Core.B/test1"],
           problems_in([a1], line(a1, "passed") + line(b1, "passed"), 0))
    expect("a failure outside a test", 1, len(problems_in([a1, a2], passed, 1)))

    expect("a process that passes", [], run_batch(["/bin/echo", line(a1, "passed")], [a1], None)[0])
    expect("a process that fails", 1, len(run_batch(["/usr/bin/false"], [a1], None)[0]))
    expect("a process that hangs", ["did not report a result: Core.A/test1"],
           run_batch(["/bin/sleep", "30"], [a1], None, timeout=0.2)[0])
    print("\n".join(failures) if failures else "xctest-batches: self-test passed",
          file=sys.stderr if failures else sys.stdout)
    return 1 if failures else 0


def main():
    tests = parse_listing(capture("swift", "test", "list", "--skip-build", "--disable-swift-testing"))
    batches = make_batches(tests)
    products = capture("swift", "build", "--show-bin-path")
    xctest = capture("xcrun", "--find", "xctest")
    environment = test_environment()
    workers = os.cpu_count() or 1
    print(f"{len(tests)} XCTest tests in {len(batches)} batches, {workers} at a time", flush=True)
    started = time.monotonic()
    problems, reported, skipped, reasons, durations = [], set(), 0, collections.Counter(), []
    with concurrent.futures.ThreadPoolExecutor(workers) as pool:
        running = {}
        for module, filters, members in batches:
            command = [xctest, "-XCTest", ",".join(filters), f"{products}/{module}.xctest"]
            running[pool.submit(run_batch, command, members, environment)] = (module, members)
        for number, done in enumerate(concurrent.futures.as_completed(running), 1):
            module, members = running[done]
            found, output, seconds = done.result()
            for *test, result, duration in REPORTED.findall(output):
                reported.add(tuple(test))
                skipped += result == "skipped"
                durations.append((float(duration), f"{test[0]}.{test[1]}/{test[2]}"))
            reasons.update(SKIP_REASON.findall(output))
            print(f"[{number}/{len(batches)}] {module}: {len(members)} tests in {seconds:.1f} s"
                  + (f", {len(found)} problem(s)" if found else ""), flush=True)
            if found:
                problems += found
                print(output, flush=True)
    slowest = sorted(durations, reverse=True)[:SLOWEST_SHOWN]
    print("Slowest tests: " + ", ".join(f"{name} {seconds:.1f} s" for seconds, name in slowest))
    for reason, count in reasons.most_common():
        print(f"Skipped {count}: {reason}")
    missing = set(tests) - reported
    print(f"{len(tests) - len(missing)} of {len(tests)} listed XCTest tests reported a result ({skipped} skipped) in "
          f"{time.monotonic() - started:.0f} s, {len(problems)} problem(s)", flush=True)
    # Last, so that the end of the log names every failure.
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    return 1 if problems or missing else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    if sys.argv[1:]:
        sys.exit("usage: xctest-batches.py [--self-test]")
    sys.exit(main())
