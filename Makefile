.PHONY: build test probe verify verify-app verify-packages verify-localizations site site-changelog app app-release install-local dmg

build:
	swift build

test:
	swift test

# Single verification entry point. The three parts are independent: `make -j3 verify` runs them in parallel,
# plain `make verify` one after another. CI runs the app tests in one job and the other two together in another.
verify: verify-app verify-packages verify-localizations

# XCTest classes run in parallel processes (Swift Testing already runs in parallel): same tests, about half the time.
verify-app:
	swift test --parallel

verify-packages:
	for package in Packages/*/; do swift test --package-path "$$package" || exit 1; done

verify-localizations:
	./scripts/check/localizations.sh
	./scripts/check/installer-strings.sh
	./scripts/check/site.sh
	./scripts/check/pr-rules.sh --self-test
	./scripts/release/prepare.sh --self-test
	./scripts/ci/needs-build.sh --self-test
	python3 -I scripts/site/build-changelog.py --self-test
	./scripts/release/release-checks.sh --self-test

# Regenerate the changelog pages from CHANGELOG.md and CHANGELOG.tr.md (release commits include the result).
site-changelog:
	python3 -I scripts/site/build-changelog.py

# Preview the website at http://localhost:8000 (images come from docs/assets, as in the deployed build).
site:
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
