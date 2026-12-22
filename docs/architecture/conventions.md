# Conventions

## Code

- Swift 6 language mode with strict concurrency. UI types are `@MainActor`;
  shared mutable state is isolated in actors. Every `@unchecked Sendable` needs a
  comment explaining the invariant that makes it safe.
- Warnings are errors: every first-party Swift target compiles with
  `treatAllWarnings(as: .error)` (the loop at the end of `Package.swift`). Fix the cause; do not
  silence it. A new Xcode release that adds a warning fails the build until the code is updated. The setting
  leaves some concurrency diagnostics as warnings, so `make verify-app` also fails on any warning the build
  prints (`scripts/ci/compiler-warnings.sh`).
- MacPocket runs on macOS 26 and is built with the macOS 27 SDK. An API newer than macOS 26 sits behind
  `if #available(macOS 27, *)` with the closest macOS 26 equivalent; a SwiftUI one used in many places gets a
  helper in `MacPocketShared/OSCompatibility.swift` (`pocketRoundedTextField()`), so call sites stay plain.
  Shipped binaries link with `scripts/build/link-flags.sh`, which records the real SDK version: SwiftPM
  would otherwise record the deployment target, and macOS 27 would treat the app as built for macOS 26.
- No force unwraps, `try!` or empty `catch` in production code. Errors are typed and
  carry context; user-facing messages are safe and localized, details go to the log.
- System access (IOKit, XPC, file system, network, processes) sits behind a protocol
  so the logic above it is testable. Long-running or external processes go through
  `BoundedProcess` with a timeout.
- Lists and scans are bounded and paginated; filesystem walks check for cancellation.
- UI that shows data has loading, error and empty states, accessibility labels, and
  protection against double submission.
- A confirmation after an action button uses `pocketConfirmation` with its own `PocketConfirmation` case, so
  the user can turn it off with “Don’t ask again” (Settings › General › Confirmations brings it back).
  Force-quitting and other unrecoverable-without-warning steps keep a plain alert.
- Removal and uninstall paths go through the protected-path checks in `FileRemoval`; uninstall candidates
  also pass `UninstallScope` (realpath containment).
- Reading a person's git repositories goes through `SafeGit` (`GitRunning` for tests), never a plain `git` process:
  it refuses repositories whose configuration would make git run a program
  ([Security and privacy](security-and-privacy.md#reading-repositories)).
- Text fields drawn with `.textFieldStyle(.plain)` inside a custom surface add `pocketFocusRing`; a plain
  field draws no focus ring of its own.
- A floating panel (indicator, shelf, command bar, screenshot chrome) subclasses `OverlayPanel`, which is not
  hidable: ordering in a hidable window unhides an app the user hid with ⌘H.
- `FileManager` enumerators: call `skipDescendants()` only on a directory. On a symlink or file it carries
  over to the next directory and silently hides its contents.
- Prefer extending an existing helper to writing a near-duplicate.

## Git

- Branches: `feature/`, `fix/`, `chore/`, `refactor/`, `docs/`.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org/) in
  English, one logical change each, and each commit passes `make verify`.
- Pull requests describe the user-visible change and how it was verified.

## Dependencies

A new dependency, pattern or layer needs a decision record in
[`docs/decisions`](../decisions/README.md). Vendored packages record their upstream
and local changes (see `Packages/AIUsageKit/UPSTREAM.json`).
