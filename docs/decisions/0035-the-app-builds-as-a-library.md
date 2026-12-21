# 0035. The app builds as a library with a thin executable

Status: Accepted

## Context

`MacPocketApp` was an executable target. `swift build --build-tests` compiles an executable target twice: once for
the `MacPocket` product and once as a testable module that the test bundle links. Each pass emits the module of about
280 files (about 10 s). A clean `.build` runs the two passes one after the other; a `.build` with a longer history can
run them side by side, so the same app edit took about 27 to 30 s in one tree and about 15 s in another (the
measurements in [ADR 0033](0033-feature-modules.md), method correction, and the ones below were taken on different
days at different commits).

## Decision

`MacPocketApp` is a library target with the same name, so the tests' `@testable import MacPocketApp` stays as it is.
A new executable target, `MacPocketMain`, holds only `main.swift`, which calls `runMacPocket()`; the `MacPocket`
product builds it. `runMacPocket()` is `package` and starts the SwiftUI app the `@main` attribute used to start.

The App Intents metadata step reads the constant values of the library target (`MacPocketApp-t.build`) instead of
the executable's. That folder name is a detail of the build system, so `build-app.sh` now fails when the bundle ends
up with no Shortcuts actions, where it used to print a warning and ship without them.

## Consequences

- The app module compiles once. Measured in two fresh worktrees, five pairs in turn, medians: an app body edit
  26.9 s → 15.4 s, a new public member in Core 124.7 s → 92.4 s, a clean `--build-tests` build 123.7 s → 100.3 s
  (one sample), a clean release build 264.8 s → 266.8 s.
- The same edit no longer depends on the tree's build history.
- The bundle is the same: file list, libraries, rpaths and the App Intents metadata (10 actions, 8 shortcuts) match;
  the release binary differs only by the added entry point symbol.
- Strings still resolve from the main bundle: the target declares no resources.
