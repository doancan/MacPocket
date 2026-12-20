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
- **What stays in the app.** Screens built from the app's design system (`WindowSwitcherView`, the settings form, the
  exceptions editor), the runtime audits built on the app's audit tooling, and app entry points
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
  Core and `MacPocketTestSupport`. A test that also needs app types stays in `MacPocketAppTests`.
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

### Menu Bar Organizer (`MacPocketMenuBarOrganizer`)

The second extraction. The service, visibility controller and item mover moved with the organizer's settings and
drag planner from Core; the four screens stay in the app. `MenuBarOrganizerHost` passes in the global shortcut, the
control's two popovers (as view controllers) and opening the organizer page. 8 of the feature's last 9 commits
touched the service, so the app-body edit below is the common one.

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

## Consequences

- A body edit inside the switcher builds in about a third of the time it took inside the app target. An API change
  inside the module rebuilds only the module's dependents (the app, its tests and the module's tests), not the
  helper, the probe or the other test targets.
- A clean release build takes about 9 % longer (about 27 s). CI's release job builds on the cached release build
  ([CI](../development/ci.md#build-cache)), so the cost is expected mainly when that cache misses; the incremental
  release build was not measured.
- An edit to a pinned switcher type in Core (a shortcut, an exception rule) still rebuilds everything, like any Core
  API change. Moving those would need the settings model split first.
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
  Organizer (9; 5, moved), Homebrew (5; 8), then System Data (18; 22, 12 of them in Core, with the largest core slice at about
  8,000 lines) and Screenshot (6; 22). The clipboard (11; 32) first needs `KeyCombo` and the other shared shortcut types
  out of `ClipboardHistory.swift`. Features that rarely change (text snippets, Shelf, Dock previews, Cable Impact) gain
  little and wait until they are worked on.
