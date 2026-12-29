# Testing

`make verify` is the one command that must pass before a push ([Getting started](getting-started.md)). It runs
only tests that give the same answer on any Mac and on the CI runner. Anything that reads the real machine is
either opt-in (below) or asserts only what holds on every Mac.

## What runs by default

- **App, core, benchmark, SSH, network-policy, widget, AI-usage, Window Switcher, Menu Bar Organizer, Homebrew, Screenshot, Clipboard, Processes and Ghostty tests** (`make verify-app`): unit tests with
  temporary folders, injected clocks and fake command runners. Mocks sit only at the system's edge: processes,
  the network, the clock, third-party services.
- **Swift Testing suites on one task thread** (`make verify-app-one-thread`, run by CI's app job on main): the same suites with the shared task pool cut to a single thread. A test or code path that parks a
  task thread (a semaphore, a synchronous wait for a process) only makes a loaded runner slow and flaky; here a wait
  that depends on another Swift task hangs every time, and the step's time limit fails the run. Long synchronous
  waits belong on a dispatch queue, resumed through a continuation as `BoundedProcess` does.
- **Local package tests** (`make verify-packages`): each vendored package's own suite.
- **Script self-tests and checks** (`make verify-localizations`): translations (`make verify-localized-keys`), and in
  `make verify-scripts` the site, the PR rules, the release
  scripts and the CI path classifier each carry a `--self-test`.

The suite does not need a network, a particular time zone or locale, a trackpad, an external drive, a developer
account or administrator rights. A test that needs one of them must skip with a reason or be opt-in, never fail.

## Opt-in tests

Set the variable for one run, for example `MACPOCKET_LIVE_SCAN=1 swift test --filter SystemDataLiveScanTests`.

| Variable | What it enables |
| --- | --- |
| `MACPOCKET_LIVE_SCAN=1` | A read-only System Data scan of this Mac, with timings |
| `MACPOCKET_LIVE_SYSTEM=1` | System Data tests that touch the real machine (a local snapshot, a simulator boot) |
| `MACPOCKET_LIVE_ADMIN_PROMPT=1` | Opens the real administrator password dialog; someone has to press Cancel |
| `MACPOCKET_LIVE_SHRINK_FOLDER=/path` | Read-only estimate of what compressing that folder would save |
| `MACPOCKET_LIVE_SHRINK_RUN=/path` | **Really compresses** that folder in place |
| `MACPOCKET_REAL_SYSTEM_CHECK=1` | Read-only scanners against the real home folder |
| `MACPOCKET_USB_EJECT_IMAGE_TESTS=1` | Eject tests against isolated HFS+ and APFS disk images (the APFS one covers the container that lives on the physical disk) |
| `MACPOCKET_LIVE_SECURITY=1` | Reads this Mac's FileVault, System Integrity Protection, Gatekeeper, firewall, update, XProtect, sharing and Time Machine state with the same read-only commands as Security Status |
| `MACPOCKET_LIVE_HOMEBREW=1` | Reads this Mac's Homebrew with read-only commands (lists, doctor, cleanup and autoremove dry runs); never changes it |
| `MACPOCKET_LIVE_GHOSTTY=1` | Asks the installed Ghostty whether it accepts everything the config editor can write; only temporary files, never the real config or a running Ghostty |
| `MACPOCKET_LIVE_DOCKER=1` | Reads this Mac's containers and usage through `docker` and checks them against `docker ps --quiet`; with `MACPOCKET_LIVE_DOCKER_CONTAINER=<name>` it also stops, starts and restarts that container and reads its logs, so name a disposable one |
| `MACPOCKET_WEATHER_LIVE=1` | Acceptance test of the public weather API |
| `MACPOCKET_TEST_TRACKPAD=1` | Switcher gesture tests that need a trackpad |
| `MACPOCKET_TEST_POINTER_HID=1` | **Briefly changes** every connected mouse's pointer speed and acceleration, reads the values back and restores them |
| `MACPOCKET_TEST_MICROPHONE=1` | **Briefly mutes** the default audio input (its mute control, or its input volume), reads it back and restores it |
| `MACPOCKET_RENDER_DIR=<dir>` | Keep the images the Space Map render test draws, write the public site's images from made-up readings (`SiteScreenshotTests`, run per language by `scripts/site/render-images.sh`, see [Website](website.md)), and write images of pages (`PageRenderHarness`: four sizes and appearances, drawn off screen with this Mac's live readings) to review a page without touching a running window. Page images use the app's text in the language their dates and numbers are formatted in (the Mac's language); `MACPOCKET_RENDER_LANGUAGE=tr` or `en` picks one, in a run of render tests on their own |
| `MACPOCKET_MENUBAR_GALLERY=<dir>` | Write contact sheets of every menu bar option (`MACPOCKET_MENUBAR_GALLERY_SCALE` sets the scale) |
| `MACPOCKET_SPARKLINE_BENCHMARK=1` | Keep the sparkline renderings and time the renderers |
| `MACPOCKET_TRACKPAD_BENCHMARK=1` | Time the trackpad contact callback's per-frame path, in nanoseconds per frame, into `.build/performance/trackpad/benchmark.json`; for optimized numbers run `swift test -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG --filter TrackpadHotPathBenchmarkTests` |

## Writing a test that reads the machine

Ask what is true on every Mac. A Mac that has been awake for days has no sleep or wake events in its power log, a
Retina display doubles the pixels per point, a virtual machine has no Neural Engine. Two tests once failed for
exactly these reasons while the code was right:

- the power log reader was compared with "the log has at least one event"; it is now compared with parsing the
  whole log, which is empty exactly when the log is;
- the render test measured a band in pixels; it now measures points, scaled by the bitmap's pixels per point.

Prefer one of these shapes: compare against an independent reading of the same source, derive the expectation from
the environment (`XCTSkipIf` with the reason), or make the test opt-in with a variable listed above. When a test
fails on one Mac and passes on CI, treat the test as the suspect first.

## Checking the menu bar and Keep Awake in the running app

`AwakeLiveRuntimeAudit` (Debug builds only) drives the real status items, the real keep-awake assertions and the
grouped panel inside the running app, then writes a JSON report and the items' images next to it. Build the Dev
app, which keeps its own preferences, and run it with the flag:

```bash
./scripts/build/build-app.sh debug && open -n .build/MacPocket.app --args --audit-awake-live /tmp/awake/report.json
```

The app quits when the report is written; `"passed": true` means every check held. It restores the Dev app's
menu bar settings when it ends.

## Checking an app update end to end

Sparkle's flow (find, download, verify, install, relaunch) only runs in a signed bundle with a feed, so it is
checked by hand before a change to `UpdateService` ships:

1. Make a throwaway Ed25519 key (CryptoKit `Curve25519.Signing.PrivateKey`; the raw key, base64, is what
   `sign_update --ed-key-file` reads) and never use the project key.
2. Copy a development build and set, in its `Info.plist`, `SUFeedURL` to a local server
   (`http://127.0.0.1:<port>/appcast.xml`), `SUPublicEDKey` to the throwaway public key,
   `SUEnableAutomaticChecks` to true and an older version; re-sign it with the same identity.
3. Serve a signed appcast (`sign_update` on the zip, then on the appcast) offering a newer copy, and start the app
   with `SULastCheckTime` set in the past so the scheduled check runs at launch.
4. `MACPOCKET_UPDATE_RUNTIME_AUDIT=install` in the environment (`open --env`) installs the first update found as if
   Update had been clicked (development builds only). Swap the feed to a newer version between the find and the
   install to check that Update installs the newest one.
