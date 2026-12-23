.PHONY: build test probe verify build-app-tests test-app verify-app verify-app-one-thread verify-packages verify-localized-keys verify-scripts verify-localizations site site-changelog app app-release install-local dmg

build:
	swift build

test:
	swift test

# Single verification entry point. The parts are independent: `make -j3 verify` starts them together, plain
# `make verify` one after another. CI runs the app tests and the localizable keys, which come out of the same build,
# in one job, and the packages and script checks in another.
verify: verify-app verify-packages verify-localizations

verify-app: build-app-tests
	$(MAKE) test-app

# `swift test` builds what it runs, also when it only lists: a separate `swift build --build-tests` can leave a new
# test file out of the bundle, and `--skip-build` then runs the old one without a word. The compiler output goes
# through scripts/ci/compiler-warnings.sh, so a warning fails the job before CI saves the build cache.
build-app-tests:
	./scripts/ci/compiler-warnings.sh swift test --disable-xctest --list-tests

# Runs what build-app-tests built: the XCTest classes in parallel batches, then the Swift Testing suites, which run in
# parallel by themselves. The second runs even when the first failed, so one run reports both.
test-app:
	status=0; python3 -I scripts/ci/xctest-batches.py || status=1; \
	swift test --skip-build --disable-xctest || status=1; exit $$status

# Swift tasks share a pool of one thread per core. Code or a test that parks one of those threads (a semaphore, a
# synchronous wait for a process) only starves the others on a loaded runner, as a slow, flaky test; with one thread
# it hangs every time the wait depends on another Swift task. The Swift Testing suites share one process, so they
# run once more that way. Only the test process gets the single thread, not the build.
verify-app-one-thread:
	swift test --disable-xctest --list-tests >/dev/null
	LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 swift test --skip-build --disable-xctest

verify-packages:
	for package in Packages/*/; do swift test --package-path "$$package" || exit 1; done

verify-localizations: verify-localized-keys verify-scripts

verify-localized-keys:
	./scripts/check/localizations.sh

verify-scripts:
	./scripts/check/installer-strings.sh
	./scripts/check/site.sh
	./scripts/check/pr-rules.sh --self-test
	./scripts/release/prepare.sh --self-test
	./scripts/ci/needs-build.sh --self-test
	./scripts/ci/compiler-warnings.sh --self-test
	python3 -I scripts/ci/plan-jobs.py --self-test
	python3 -I scripts/ci/xctest-batches.py --self-test
	python3 -I scripts/ci/restore-source-times.py --self-test
	python3 -I scripts/ci/release-bump-only.py --self-test
	python3 -I scripts/site/build-changelog.py --self-test
	./scripts/release/release-checks.sh --self-test

# Regenerate the changelog pages from CHANGELOG.md and CHANGELOG.tr.md (release commits include the result).
site-changelog:
	python3 -I scripts/site/build-changelog.py

# Preview the website at http://localhost:8000 (images come from docs/assets, as in the deployed build).
site:
	python3 -I scripts/site/build-changelog.py
	rm -rf site/assets && cp -R docs/assets site/assets
	python3 -m http.server 8000 --directory site

probe:
	swift run macpocket-probe system

app:
	./scripts/build/build-app.sh

app-release:
	./scripts/build/build-app.sh release

install-local:
	./scripts/build/install-local.sh

dmg: app-release
	./scripts/build/build-dmg.sh
