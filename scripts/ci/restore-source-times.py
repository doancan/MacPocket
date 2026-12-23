#!/usr/bin/python3 -I
"""Makes a restored build cache usable after a fresh checkout.

A checkout gives every file a new modification time, and the build system compiles a file again when its time is
not the one the last build saw. The time every tracked file had in that build is recorded next to the cache with
its content (git blob id). A file whose content is the same gets that time back; a file that changed keeps the
checkout time, which is newer than anything in the cache, and only it is compiled again. Giving every unchanged
file one fixed time instead would compile the files of the previous change once more: the build that filled the
cache saw their checkout time.

Without a record (no cache yet) every file gets a fixed past time, so the cache does not depend on the checkout.

usage: restore-source-times.py <record-file> | --self-test
"""
import json
import os
import subprocess
import sys
import tempfile

FIXED = 1577836800 * 10**9  # 2020-01-01T00:00:00Z, in nanoseconds

def tracked_blobs():
    """Git blob id of the working-tree content of every tracked regular file (what the build reads)."""
    names = [n.decode("utf-8", "surrogateescape") for n in subprocess.check_output(["git", "ls-files", "-z"]).split(b"\0") if n]
    paths = [n for n in names if os.path.isfile(n) and not os.path.islink(n) and "\n" not in n]
    ids = subprocess.run(["git", "hash-object", "--stdin-paths"], input="\n".join(paths), check=True,
                         capture_output=True, text=True, errors="surrogateescape").stdout.split()
    return dict(zip(paths, ids))

def read_record(path):
    """{path: [blob id, time in nanoseconds]}, or empty when there is no usable record. Records written before the
    time was kept hold the blob id alone; the time that build saw is unknown, so those files count as changed."""
    try:
        with open(path, encoding="utf-8") as handle:
            record = json.load(handle)
    except (OSError, ValueError):
        return {}
    return {name: entry if isinstance(entry, list) else [None, None] for name, entry in record.items()}

def restore(record_path, blobs):
    """Sets the times, rewrites the record and returns how many files kept the time of the cached build."""
    previous = read_record(record_path)
    record = {}
    kept = 0
    for path, blob in blobs.items():
        known_blob, known_time = previous.get(path, [None, None]) if previous else [blob, FIXED]
        if known_blob == blob:
            os.utime(path, ns=(known_time, known_time))
            kept += 1
        record[path] = [blob, os.stat(path).st_mtime_ns]
    os.makedirs(os.path.dirname(record_path) or ".", exist_ok=True)
    with open(record_path, "w", encoding="utf-8") as handle:
        json.dump(record, handle)
    return kept, bool(previous)

def self_test():
    with tempfile.TemporaryDirectory() as directory:
        os.chdir(directory)
        record = "build/record.json"
        def checkout(**blobs):
            """A fresh checkout: every file has a new time. Returns the times after the restore."""
            checkout.clock += 10**9
            for name in blobs:
                open(name, "w").close()
                os.utime(name, ns=(checkout.clock, checkout.clock))
            restore(record, blobs)
            return {name: os.stat(name).st_mtime_ns for name in blobs}
        checkout.clock = FIXED + 10**18
        first = checkout(a="1", b="1")
        assert first == {"a": FIXED, "b": FIXED}, "without a record every file gets the fixed time"
        second = checkout(a="1", b="2", c="1")
        assert second["a"] == FIXED, "an unchanged file keeps its time"
        assert second["b"] == second["c"] == checkout.clock, "a changed or new file keeps the checkout time"
        assert checkout(a="1", b="2", c="1") == second, "the next run must not see the last change as a new one"
        assert checkout(a="1", b="1", c="1")["b"] == checkout.clock, "content that came back is still a change"
        with open(record, "w", encoding="utf-8") as handle:
            json.dump({"a": "1"}, handle)
        assert checkout(a="1")["a"] == checkout.clock, "a record without times proves nothing"
        os.chdir("/")
    print("restore-source-times: self-test passed")

def main(record_path):
    blobs = tracked_blobs()
    kept, had_record = restore(record_path, blobs)
    state = "unchanged since the cache was written" if had_record else "pinned (no cache yet)"
    print(f"build cache: {kept} of {len(blobs)} files {state}")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    if sys.argv[1] == "--self-test":
        self_test()
    else:
        main(sys.argv[1])
