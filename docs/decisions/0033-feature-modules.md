# 0033. Features in their own modules

Status: Accepted

## Context

`MacPocketApp` is one executable target of about 98,800 lines. Any edit inside it recompiles the edited file in a
target that large, and pays its fixed costs again: emitting the module, then linking the app and the test bundle that
links it. A change to a public declaration in `MacPocketCore` rebuilds Core, the app, the helper, the probe and every
test target. 53 of the last 80 source commits touched `Sources/MacPocketCore`, and most work is feature work: an
edit to one feature's view, model or core logic.

The Window Switcher is the feature that changes most often: 21 of the last 200 source commits touched it. It was
also far from a leaf. 30 files outside it named its types, 9 of them in Core: the settings model
(`AppPreferences`), the window catalog, the trackpad gestures, clipboard and mouse shortcuts, and the probe. The
pilot tested whether a module that holds a feature's app slice and its core logic keeps feature-local edits from
recompiling the app.

## Decision

The Window Switcher moves into the `MacPocketWindowSwitcher` library target, with these rules for every feature
module that follows:

- **Dependency direction.** A feature module depends on `MacPocketShared`, `MacPocketCore` and `MacPocketUI`, never
  on `MacPocketApp` or on another feature module. The app depends on the feature module.
- **What moves.** The feature's runtime moves: model, controller, panel, overlay, hotkeys and command-line service.
  Core logic moves when nothing outside the feature names it (navigation, pointer input, session scope and state,
  native ⌘Tab keys, foreground window). Core types that other code names stay in Core: shortcuts and presentation
  (part of `AppPreferences`), exceptions, gestures, the command-line protocol and the signposts. A file stays when a
  staying file names a type in it.
- **What stays in the app.** Screens that use parts of the app's design system not yet in `MacPocketUI`
  (`WindowSwitcherView`, the settings form, the exceptions editor), the runtime audits built on the app's audit tooling, and app entry points
  (`SwitcherNativeKeyEntry`) stay in the app and use the module's `package` API.
- **App services are passed in.** The module cannot import the executable target. The app builds a
  `WindowSwitcherHost` (toast, Settings › Kısayollar list, trackpad stream) and passes the App Freezer's resume to the
  model. These are required parameters, so a controller without the app's services cannot be built by mistake.
  Small shared helpers move down instead: design tokens, `PocketAppIcon` and `PocketReduceMotion` into
  `MacPocketUI`, and `DefaultsKeyObserver` into Core.
- **Access level.** The app reaches the module through `package` declarations, never `public` ones; the rest stays
  internal, and tests use `@testable import`. The pilot opened members to `package` by the names the app uses, so a
  few `package` members share a name with something else the app calls and could be internal.
- **Tests.** A feature module has its own test target (`MacPocketWindowSwitcherTests`), which depends on the module,
  Core and `MacPocketTestSupport`. A test that also needs app types stays in `MacPocketAppTests`. Fakes that both
  test targets use go in a small test-support target of the feature (`MacPocketHomebrewTestSupport`), not in
  `MacPocketTestSupport`, which does not depend on feature modules.
- **Strings.** Turkish literals stay the keys ([ADR 0004](0004-turkish-source-localization.md)). Modules carry no
  resources: `String(localized:)` and `Text` resolve against the main bundle, the app's `Resources/en.lproj`, as in
  `MacPocketSSH`. `scripts/check/localizations.sh` builds the `MacPocket` product, so it extracts and checks the
  module's strings too.

## Measurements

M1 Max, warm debug `swift build --build-tests`, median of 3 runs. Each run makes the edit, times the build,
reverts the edit and rebuilds untimed. The machine was running other work at the same time: a re-run of two
"before" scenarios next to the "after" run gave 18.8 s and 9.5 s.

| Edit | Before | After |
| --- | --- | --- |
| Body of a switcher app file (`WindowSwitcherModel`) | 18.8 s | 5.9 s |
| Body of a switcher core file (`SwitcherNavigation`) | 10.3 s | 5.3 s |
| New member on a switcher core type (`SwitcherNavigationOptions`) | 92.4 s | 65.6 s |
| Body of an unrelated app file (`PortManagerView`) | 19.7 s | 19.9 s |
| New public member in an unrelated core file (`ListeningPorts`) | 94.0 s | 84.3 s |
| Clean release build, `swift build -c release --product MacPocket` (2 runs) | 302 s, 311 s | 333 s, 334 s |

Thresholds set before the "after" run: a gain is at least 25 % less for each switcher-local edit, and a regression
is more than 10 % more for either unrelated edit.

**Method correction (December 2026).** Since [ADR 0035](0035-the-app-builds-as-a-library.md) the app compiles once and
this no longer applies; it explains the numbers measured before it. `swift build --build-tests` compiles `MacPocketApp`
twice, once for the app and once as the testable module the test bundle links. A `.build` that has been built
incrementally across many commits runs the two compiles side by side; a clean `.build` runs them one after the other.
The same edit at the same commit then takes about 16 s in the first and about 30 s in the second, with the same jobs and
the same output: only the build database's history differs. The extractions above timed "before" in a long-lived
worktree and "after" in a fresh one, so an "after" number can be up to about twice too high. The feature-local gains
survive this (they would only grow), but an unrelated-edit regression measured that way is not evidence. The Homebrew
miss below is most likely this effect: its "after" app body (31.5 s) sits in the clean-tree group. From now on both
sides are fresh worktrees, each given one clean `swift build --build-tests` and the same untimed edit-and-revert cycles,
then timed in turn. The unrelated app-body row is the check that both sides schedule alike: its before and after medians
must be within 10 % of each other, or the trees are recreated (a `-v` build shows the cause: the two "Planning Swift
module MacPocketApp" steps close together on one side and apart on the other). Measured that way, the design-system move
into `MacPocketUI` (#544) left the unrelated app edit at 32.6 against 32.4 s and the unrelated core edit at 125.0
against 117.6 s.

### Menu Bar Organizer (`MacPocketMenuBarOrganizer`)

The second extraction. The service, visibility controller and item mover moved with the organizer's settings and
drag planner from Core; the four screens followed later, once the design system was in `MacPocketUI`.
`MenuBarOrganizerHost` passes in the global shortcut, the control's two popovers (as view controllers) and opening
the organizer page. 8 of the feature's last 9 commits touched the service, so the app-body edit below is the common
one.

Same machine and method, measured with no other build running. A second "before" run after the "after" run gave
34.1, 13.1, 128.2, 34.7 and 133.4 s for the five edits, so the gap is not drift.

| Edit | Before | After |
| --- | --- | --- |
| Body of the organizer service (`MenuBarOrganizerService.showItems`) | 32.4 s | 5.9 s |
| Body of an organizer core file (`MenuBarDragPlanner.isPlaced`) | 13.8 s | 5.1 s |
| New member on an organizer core type (`MenuBarOrganizerSettings`) | 125.0 s | 37.1 s |
| Body of an unrelated app file (`PortManagerView`) | 35.5 s | 29.4 s |
| New public member in an unrelated core file (`ListeningPorts`) | 124.4 s | 109.7 s |
| Clean release build, `swift build -c release --product MacPocket` | 338, 372, 461 s | 539, 362, 421 s |

The release runs overlapped other work on the machine, so they spread widely; by median the clean release build
is about 13 % slower (372 s against 421 s), close to the pilot's 9 % and accepted for the same reason.
Nothing else in Core names the organizer's settings, so unlike the switcher's pinned types, an API change to them
now rebuilds only the module, the app and their tests.

### Homebrew (`MacPocketHomebrew`)

The third extraction, merged as an exception to the 10 % limit. The model, its features, the auto-updater and the password prompt moved from the
app; from Core only the popular-packages list (`HomebrewPopular`, 320 lines) could move, because the app's settings,
toolchain and operation gate name the rest (locator, client, configuration, auto-update state, discover). There is no
host value: the model's existing closures for measuring a folder and marking the app busy, and the updater's
notification closure, became required parameters, set in `HomebrewModel+App.swift`. The fakes both test targets use
live in `MacPocketHomebrewTestSupport`.

Same machine and method. The first "before" run overlapped other work (68.0 s and 55.9 s for the two app bodies) and
was run again; the table shows the second. The unrelated core edit was then run again three times, before and after
in turn.

| Edit | Before | After |
| --- | --- | --- |
| Body of the Homebrew model (`HomebrewModel.loadIfNeeded`) | 33.0 s | 16.9 s |
| Body of the moved core file (`HomebrewPopular`) | 13.4 s | 9.3 s |
| New member on a moved core type (`HomebrewPopularList`) | 129.4 s | 46.2 s |
| Body of an unrelated app file (`PortManagerView`) | 34.4 s | 31.5 s |
| New public member in an unrelated core file (`ListeningPorts`) | 136.7 s | 156.2 s |
| The same edit, before and after in turn | 131.1, 134.8, 116.9 s | 221.1, 153.1, 131.1 s |
| Clean release build, `swift build -c release --product MacPocket` | 517, 372 s | 341, 415 s |

The feature-local edits clear the 25 % bar (49, 31 and 64 % less), but the unrelated core edit is 14 % slower in
the first run and 17 % slower by median in the alternating one, over the 10 % limit. A timed build of that edit on
each side (117 s against 127 s) put the whole difference in the last phase, where the test bundles link: one more
test target and one more test-support target depend on Core. The same edit at the same commit measured 109.7 s as
the organizer's "after" and 131 to 137 s here, so this scenario spreads by about 20 % between sessions, more than the
limit it is held to. The owner merged the move as a recorded exception (see the method correction above, which makes the miss likely an artifact): the feature-local gains are large and the
regression sits in a scenario that cannot resolve 10 %. Later extractions time that edit before and after in turn
from the start, and the next miss is not waived the same way. The clean release build shows no regression in two
runs per side.

The "new member" edit is on an internal type of the module now; before the move it was a public Core type. Only the
moved core slice is local to the module: an API edit to the pinned Homebrew types in Core still rebuilds everything.

### Screenshot (`MacPocketScreenshot`)

The fourth extraction. The service, selection overlay, quick-access cards, pins, scrolling session, file promise and
editor moved from the app, with the scrolling stitcher, file writer and pin policy from Core (`ScreenshotPins` became
`ScreenshotPinPolicy.swift`, since the app file has the same name). `Screenshot.swift` stays in Core because the
shortcut clash check names its conflict table, and screen recording stays in the app as its own module page.
`ScreenshotHost` passes in the toast, the global shortcut per mode and the history file's location; the cards, pins
and editor reach the service they belong to instead of `shared`. `PocketButtonStyle`, the menu picker and
`NSScreen.displayID` moved down to `MacPocketUI`. The screens (`ScreenshotView`, the recorder) stay in the app, and
they are where most of the feature's commits land, so the app-body edit below is the service, not a screen.

Same machine and method, with no other build running. The unrelated core edit was timed in turn from the start, as
the Homebrew section requires; that row decides the limit.

| Edit | Before | After |
| --- | --- | --- |
| Body of the screenshot service (`ScreenshotService.checkConflicts`) | 33.1 s | 6.2 s |
| Body of a moved core file (`ScrollScreenshotStitcher.render`) | 11.3 s | 6.0 s |
| New member on a moved core type (`ScrollScreenshotStitcher`) | 87.6 s | 25.5 s |
| Body of an unrelated app file (`PortManagerView`) | 16.7 s | 16.5 s |
| New public member in an unrelated core file (`ListeningPorts`), before and after in turn | 73.8, 77.5, 82.0 s | 78.9, 73.8, 79.5 s |
| The same edit, all before runs first, then all after runs | 70.4 s | 86.3 s |
| Clean release build, `swift build -c release --product MacPocket` | 313, 316 s | 314, 351 s |

The feature-local edits take 81, 47 and 71 % less. The unrelated core edit is 2 % slower by median when the runs
alternate; run in two blocks it looks 23 % slower, which shows again why the alternating run is the one that counts.
The clean release build is about 6 % slower by mean.

### Clipboard (`MacPocketClipboard`)

The fifth extraction, after `KeyCombo` moved to its own Core file: twelve other Core files name it, so while it lived
in `ClipboardHistory.swift` the whole clipboard core was pinned. Then all nine clipboard Core files moved, with the
service, pause menu, search model and paste-stack panel from the app (the app file became
`ClipboardPasteStackPanel.swift`, since Core has a `ClipboardPasteStack.swift`). `ClipboardHost` passes in the two
global shortcuts and the panel; `pocketClockTime` moved down to `MacPocketUI`. The panel, item preview and history
screen followed once the theme and design system were in `MacPocketUI` (measured below); the app passes in its shared
service. The menu bar detail stays because it is built on the app's menu bar platter and popover closer, and the App
Intents because the intents metadata step reads only `MacPocketApp`.

Same machine and method. The unrelated core edit was timed in turn. Its first three pairs split, with two "after"
runs about 20 s slower than the rest, so five more pairs were fixed in advance and the limit decided on the median of
all eight.

| Edit | Before | After |
| --- | --- | --- |
| Body of the clipboard service (`ClipboardService.poll`) | 28.3 s | 6.1 s |
| Body of a moved core file (`ClipboardHistory`) | 12.9 s | 6.0 s |
| New member on a moved core type (`ClipboardSettings`) | 84.7 s | 24.1 s |
| Body of an unrelated app file (`PortManagerView`) | 16.4 s | 15.8 s |
| New public member in an unrelated core file (`ListeningPorts`), 8 pairs in turn, median | 70.9 s | 71.3 s |
| The same edit, all before runs first, then all after runs | 78.8 s | 73.8 s |
| Clean release build, `swift build -c release --product MacPocket` | 364, 288 s | 325, 274 s |

The feature-local edits take 78, 53 and 72 % less; the unrelated core edit is within 1 %. The eight pairs were
74.9/95.3, 70.5/73.7, 74.2/93.2, 69.8/69.5, 69.4/70.5, 70.5/68.3, 73.8/72.0 and 71.2/70.4 s (before/after).

### Homebrew screens

The first screen move, once the theme, page surfaces, shared components and widgets were in `MacPocketUI` (#542 to
#544). The seven `DeveloperHomebrew*` screens moved into `MacPocketHomebrew`; the developer page in the app shows
them through two `package` views. They needed nothing else from the app: `pocketLocale` was a plain alias of
`AppLocale.current`, which they now use, and the find notification name moved down to `MacPocketUI`. The askpass
entry point and the app wiring stay in the app.

Measured with the corrected method: two fresh worktrees, five pairs in turn for every row, medians.

| Edit | Before | After |
| --- | --- | --- |
| Body of a Homebrew screen (`DeveloperHomebrewOverview`, the doctor row) | 28.5 s | 6.7 s |
| Body of an unrelated app file (`PortManagerView`) | 32.6 s | 31.1 s |
| New public member in an unrelated core file (`ListeningPorts`) | 126.7 s | 122.3 s |
| New private declaration at the end of a Homebrew screen file | 34.8 s | 39.2 s |
| Clean release build, `swift build -c release --product MacPocket` | 293.8 s | 275.8 s |

A screen body edit takes 76 % less and the unrelated edits do not get slower. The last row is not one of the
threshold rows: a new declaration, even a private one, changes the module's interface, so the app and both test
targets compile again, and that costs about 13 % more than the same edit inside the app. Moving a screen pays off for
the edits made most often, inside a view's body; adding helpers to a moved screen gets a little slower.

### Menu Bar Organizer screens

The second screen move. The page, its items tab, the compact menu bar list with its control tip, and the settings form
moved into `MacPocketMenuBarOrganizer`. The page no longer falls back to the app's shared service: the app passes it
in. Nothing else had to be passed in; `pocketLocale` became `AppLocale.current`, as for Homebrew.

Two fresh worktrees, five pairs in turn for every row, medians.

| Edit | Before | After |
| --- | --- | --- |
| Body of an organizer screen (`MenuBarOrganizerItemsTab.moveEarlier`) | 26.5 s | 6.0 s |
| Body of an unrelated app file (`PortManagerView`) | 27.5 s | 27.4 s |
| New public member in an unrelated core file (`ListeningPorts`) | 119.0 s | 115.4 s |
| Clean release build, `swift build -c release --product MacPocket` | 267.7 s | 270.1 s |

A screen body edit takes 77 % less; the unrelated edits and the release build stay within 3 %.

### Clipboard screens

The third screen move: the panel, the item preview and the history screen moved into `MacPocketClipboard`. The history
screen takes the service from the app instead of reaching the app's shared one; nothing else had to be passed in.

Two fresh worktrees, five pairs in turn for every row, medians.

| Edit | Before | After |
| --- | --- | --- |
| Body of a clipboard screen (`ClipboardHistoryView.chooseApplication`) | 26.1 s | 6.0 s |
| Body of an unrelated app file (`PortManagerView`) | 27.7 s | 27.4 s |
| New public member in an unrelated core file (`ListeningPorts`) | 117.0 s | 117.5 s |
| Clean release build, `swift build -c release --product MacPocket` | 265.7 s | 264.3 s |

A screen body edit takes 77 % less; the unrelated edits and the release build stay within 1 %.

### Processes (`MacPocketProcesses`)

The sixth extraction, with its screens from the start. From the app the Task Manager page, its process table,
grouping and finish watcher, the long-command notices and the forgotten-process guard (service, sampler, debug hooks,
text, screens and settings section) moved. From Core the guard's detector, grace schedule, settings and findings,
presets, simulator discovery, stopper and terminal reading moved, with `LongCommands`, `ProcessCommandLine` and
`ProcessFolder`. `ProcessMonitor.swift` stays: `PocketModel`, the menu bar's top processes, the probe and the window
catalog name `ProcessEntry`. `ProcessEnergy.swift` stays for the power page and `ProcessDiskActivity.swift` for the
menu bar's disk detail. Four `ProcessMonitor` helpers, `ProcessIdentity`'s initializer and `SystemDataParsers.isUUID`
became `package` for the moved readers.

`ProcessesHost` passes in whether notifications work and asking for them. The page reads the live list through
`ProcessListSource`, which `PocketModel` adopts, and takes the guard (nil while its module is off) and the finish
watcher from `PerformanceView`. The guard takes its notifier and opening the Task Manager as required parameters, and
the watcher and the notifier their permission checks; their `shared` instances are built in `+App.swift` files.
`pocketPercent`, `pocketProcessCPU` and `ProjectOpener` moved down to `MacPocketUI`. The notification center delegate
with the guard's notifier stays in the app, because it is the app's single delegate for every notification. The guard's
service tests stay in the app's tests with the fakes its render tests share: moving them would need a test-support
target and four internal types (the process table and its rows, the sample and its context) opened to `package`, with
their initializers, only for the fakes.

Two fresh worktrees, five pairs in turn for every row, medians.

| Edit | Before | After |
| --- | --- | --- |
| Body of the Task Manager page (`ProcessesView.regroup`) | 30.1 s | 7.4 s |
| Body of a moved core file (`ForgottenDetector`) | 13.7 s | 5.9 s |
| New member on a moved core type (`ForgottenGraceSchedule`) | 125.9 s | 76.4 s |
| Body of an unrelated app file (`PortManagerView`) | 28.5 s | 27.7 s |
| New public member in an unrelated core file (`ListeningPorts`) | 117.3 s | 120.0 s |
| Clean release build, `swift build -c release --product MacPocket` | 286.9 s | 262.4 s |

The feature-local edits take 75, 57 and 39 % less; the unrelated core edit is 2 % slower, within the limit. A new member
on a moved type still costs 76 s, more than in the other modules, probably because the app, its tests and the module's
own 152 tests compile again (not timed separately).

## Consequences

- A body edit inside the switcher builds in about a third of the time it took inside the app target. An API change
  inside the module rebuilds only the module's dependents (the app, its tests and the module's tests), not the
  helper, the probe or the other test targets.
- A clean release build takes about 9 % longer (about 27 s). CI's release job builds on the cached release build
  ([CI](../development/ci.md#build-cache)), so the cost is expected mainly when that cache misses; the incremental
  release build was not measured.
- An edit to a pinned switcher type in Core (a shortcut, an exception rule) still rebuilds everything, like any Core
  API change. Settings transfer no longer pins them: it takes the validators and the local-state keys from the app
  as a `SettingsTransferPolicy`, so only the other Core code that names the shortcuts and exception rules keeps them.
- `MacPocketApp` shrinks by about 3,600 lines. The app is still one large target, so unrelated app edits cost the same
  as before.
- Moving the design tokens touched the imports of about 160 app files. Every later feature screen that moves will
  need more of the design system in `MacPocketUI` (cards, page layout, the menu picker).
- **When to extract the next feature:** it changed in at least 5 of the last 200 source commits, and its runtime can
  move with only a few app services passed in through a host value. The count of outside files that name the
  feature's types sets the cost, not the go-ahead: the switcher had 30, and the Core ones among them stayed pinned. Each
  extraction measures the same scenarios and continues only with at least 25 % less for feature-local edits and no
  more than 10 % more for the unrelated ones.
- **Candidates**, in this order (commits out of the last 200; outside files naming the feature's types): Menu Bar
  Organizer (9; 5, moved), Homebrew (5; 8, moved), Screenshot (6; 22, moved), then System Data (18; 22, 12 of them in
  Core). System Data waits: counted before the settings transfer change, 30 of its 40 Core files, about 7,400 of 8,350
  lines, are named by staying code (developer storage, the application catalog, the probe; settings transfer no longer,
  since the app passes it the keys), including `SystemDataRemoval`, the file 9 of its last 19 commits touched, so only
  about 900 core lines could move. The clipboard (11; 32) moved after `KeyCombo` left `ClipboardHistory.swift`.
  Processes (15; 8) moved with its screens. Features that rarely change (text snippets, Shelf, Dock previews, Cable
  Impact) gain little and wait until they are worked on.
