# Getting started

## Requirements

- Apple Silicon Mac running the macOS version required by `Package.swift`
- The matching Xcode release (Swift tools version in `Package.swift`)
- No other toolchain: dependencies are resolved by SwiftPM

## Everyday commands

| Command | What it does |
| --- | --- |
| `make build` | Debug build of every target |
| `make test` | Run the unit and integration tests |
| `make verify` | `verify-app`, `verify-packages` and `verify-localizations` below. **Run before every push**. `make -j3 verify` runs the three parts in parallel |
| `make verify-app` | The app and module tests, batches of XCTest classes in parallel processes |
| `make verify-app-one-thread` | The Swift Testing suites again on a single pool thread ([Testing](testing.md#what-runs-by-default)) |
| `make verify-packages` | Each local package's own tests |
| `make verify-localizations` | Translations, installer strings, the site, and the scripts' self-tests ([CI](ci.md#adding-a-script-check)) |
| `make app` | Build `.build/MacPocket.app` (debug, debugger attachable) |
| `make app-release` | Optimized app without debugger entitlement |
| `make install-local` | Install the optimized app to `~/Applications` and relaunch it |
| `make dmg` | Release app plus the drag-to-install disk image |
| `make probe` | Run the `macpocket-probe` diagnostics CLI |
| `make site` | Preview the website ([Website](website.md#preview-locally)) |
| `make site-changelog` | Regenerate the site's changelog parts ([Website](website.md#what-is-generated)) |

`macpocket-probe` exposes the core services without the UI, for example
`swift run macpocket-probe system` or `swift run macpocket-probe processes`.

## Development build (MacPocket Dev)

`scripts/build/build-app.sh` (debug, the default) packages **MacPocket Dev**: bundle identifier
`com.doancan.MacPocket.dev`, a black icon with a DEV badge, and no automatic updates. It runs next to an installed
release copy without touching it:

| | Release app | MacPocket Dev |
| --- | --- | --- |
| Preferences | `com.doancan.MacPocket` | `com.doancan.MacPocket.dev` |
| Data | `~/Library/Application Support/MacPocket` | `~/Library/Application Support/MacPocket Dev` |
| Privacy grants | its own | its own (granted once for the Dev build) |
| Privileged helper | `com.doancan.MacPocket.FanHelper` | `com.doancan.MacPocket.dev.FanHelper` |
| Widget | `com.doancan.MacPocket.Widget` | `com.doancan.MacPocket.dev.Widget` |

All of these derive from `PocketIdentity` (`Sources/MacPocketShared`); new code that stores files uses
`PocketIdentity.supportDirectory` instead of a literal folder. Global shortcuts are still per user, so give the
Dev build different ones (or leave them off) when both run at once. The internet control filter needs the release
identifiers' provisioning profiles and is left out of the Dev build.

`MACPOCKET_VARIANT=release` packages a debug build as the release app, and `MACPOCKET_VARIANT=dev` an optimized
build as MacPocket Dev (useful for benchmarking a change). `MACPOCKET_DEV_OPENS_RAR=1` lets MacPocket Dev open RAR
archives on a double-click, which only the release app does otherwise
([ADR 0038](../decisions/0038-extracting-rar-archives-from-finder.md)). `scripts/build/install-local.sh debug` installs
`~/Applications/MacPocket Dev.app` without quitting the release app. The Dev icon is generated from the release
icon with `swift scripts/build/generate-dev-icon.swift <AppIcon.iconset> <AppIconDev.iconset>` and `iconutil`.

## Signing and permissions

`scripts/build/build-app.sh` signs with the first valid *Developer ID Application* or
*Apple Development* identity in your keychain. Set `MACPOCKET_SIGN_IDENTITY` to
choose one explicitly. Without any identity the build is ad-hoc signed, and macOS
resets Accessibility and Screen Recording grants on every rebuild, so use a real
identity for day-to-day work.

`MACPOCKET_NOTARY_PROFILE` (a `notarytool store-credentials` profile) enables local
notarization.

## Tests

- One test target per module under `Tests/` (XCTest and Swift Testing); shared fixtures live in
  `Tests/MacPocketTestSupport`. What runs by default, the opt-in tests and how to write one: [Testing](testing.md).
- `scripts/audit/` drives a debug build against owned fixture apps to exercise
  real AppKit, Accessibility and WindowServer behavior without touching other
  applications. These are manual checks, not part of CI.
- `scripts/bench/` holds the benchmarks and their sources.

## Scripts

| Directory | Contents |
| --- | --- |
| `scripts/build/` | App bundle, disk image, widget and network filter embedding, local install |
| `scripts/release/` | Release preparation (`prepare.sh`), release checks, appcast generation and feed signature check |
| `scripts/ci/` | The path classifier that decides whether a pull request needs the build, and build cache support (pins unchanged files' times so a restored cache is reused) |
| `scripts/check/` | Localization completeness, installer artwork strings, site and search-engine checks, PR rules, file-shelf promise check |
| `scripts/site/` | Changelog pages and release facts for the site, site images |
| `scripts/data/` | Refresh of the bundled offline databases |
| `scripts/audit/` | Manual runtime audits and their fixture apps |
| `scripts/bench/` | Benchmarks |

Each script finds the repository root itself, so it can be run from any directory.

## Screenshots

README images live in `docs/assets/`. Capture the app window with
`screencapture -x -o -l <window id>` and blur anything personal (computer name, IP
addresses, SSIDs, file names) before committing; a real Mac shows all of them.

## Offline data

The manufacturer lookup databases in `Resources/` are bundled snapshots; the app
never downloads them. Refresh them with `scripts/data/update-oui.sh` (IEEE registries)
and `scripts/data/update-maclookup.sh` (MACLookup), then commit the result.
