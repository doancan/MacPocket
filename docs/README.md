# MacPocket documentation

This is the entry point for contributors. User-facing information (features,
download, install) lives in the [project README](../README.md); release notes are in
the [changelog](../CHANGELOG.md).

## Map

| Area | Document | Read it when you want to… |
| --- | --- | --- |
| Architecture | [Overview](architecture/overview.md) | understand targets, processes and dependency direction |
| Architecture | [Security and privacy](architecture/security-and-privacy.md) | know which permissions, entitlements and data MacPocket touches |
| Architecture | [Conventions](architecture/conventions.md) | write code that matches the codebase |
| Development | [Getting started](development/getting-started.md) | build, run, test and verify locally |
| Development | [Testing](development/testing.md) | know what `make verify` runs, which tests are opt-in and how to write one that reads the machine |
| Development | [Continuous integration](development/ci.md) | understand the CI jobs, what a pull request skips and the cache policy |
| Development | [Localization](development/localization.md) | add or change user-facing text |
| Development | [Releasing](development/releasing.md) | cut a signed, notarized release |
| Development | [Website](development/website.md) | change or deploy the public site |
| Runbooks | [Merging pull requests](runbooks/merging-pull-requests.md) | merge a pull request with auto-merge and know why branches need not be up to date |
| Features | [Catalog](features/catalog.md) | see what each module does and where its limits are |
| Decisions | [Architecture decision records](decisions/README.md) | learn why something is built the way it is |

## Source of truth

Each fact has one owner. Link to it instead of copying it.

| Fact | Owner |
| --- | --- |
| App version and build number | `Resources/Info.plist` |
| Release notes | `CHANGELOG.md` and `CHANGELOG.tr.md` (headings are parsed by the release tooling); pending entries in `changelog.d/` until a release ([format](../changelog.d/README.md)) |
| Targets and dependencies | `Package.swift` |
| Build, test and release commands | `Makefile` and `scripts/` |
| Minimum macOS version | `Package.swift` and `Resources/Info.plist` (`LSMinimumSystemVersion`) |
| Entitlements and usage strings | `Resources/*.entitlements`, `Resources/Info.plist` |
| Network destinations, data stored on the Mac, administrator operations | [Security and privacy](architecture/security-and-privacy.md) |
| Supported versions and how to report a vulnerability | [SECURITY.md](../SECURITY.md) |
| Known limits of each module | [Feature catalog](features/catalog.md#known-limits) |
| User-facing strings | `Resources/*.lproj` |
| Test counts | the test run itself; they are deliberately not written in prose |

If you change one of these, check the documents that link to it.

## Writing rules

- Documentation is written in English.
- Describe what the software does today. Put history in the changelog and the
  reasoning behind a choice in a decision record.
- Do not record dates, test counts or machine names in prose; they go stale.
