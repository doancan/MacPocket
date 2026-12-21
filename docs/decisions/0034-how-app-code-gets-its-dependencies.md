# 0034. How app code gets its dependencies

Status: Accepted

## Context

The app reached its services through globals. `PocketApplicationState.shared.model` gave any view, view model or
service the whole app model, mostly to open a page (`model.navigation.open(...)`). Services such as the clipboard,
screenshot and organizer services were reached as `.shared` inside view bodies. Such a dependency is invisible in
the type's signature, cannot be replaced in a test without touching the user's real state, and stops the type from
moving into a feature module ([ADR 0033](0033-feature-modules.md)), which cannot import the app.

## Decision

- **Globals live only at the roots.** A `static let shared` that wires app services together is declared in the
  app root (`MacPocketApp.swift`, `PocketApplicationState`) or in a `+App.swift` file next to the type it builds.
  Other code may reach `PocketApplicationState.shared` only as an entry point the system calls into: App Intents and
  the debug runtime checks.
- **Screens get their inputs explicitly.** A screen takes its service as an init parameter
  (`ClipboardHistoryView(service:)`, `MenuBarOrganizerView(service:)`), and the root passes the shared instance.
- **Navigation is an environment action.** A view opens a page with `@Environment(\.openCatalogTarget)`, an
  `OpenCatalogTargetAction` modelled on SwiftUI's `OpenWindowAction` and set once by `PocketRootView`. The root builds
  it once, not in `body`, so it is not a changed environment value on every update. A view hosted without it stops a
  debug build and logs a fault in a release one: a default that silently did nothing would look like a broken link,
  and a default that reached the app model would hide the same global again. A new window or panel that hosts such a
  view sets the action itself.
- **Services take collaborators in their initializer.** A service that needs to open the main window, or another
  app service, takes it as a required parameter, and its `+App.swift` root passes it
  (`ForgottenGuardService`, `SystemDataMenuBarController`). A default of `.shared` is acceptable only for a shared
  instance that is itself a leaf with no app wiring, and when tests can still pass their own
  (`SystemDataRouting.show(on:)`).
- **Feature modules get app services through their Host value**, as ADR 0033 already says.

No dependency injection framework: initializers, closures and the SwiftUI environment cover what the app needs.

## Consequences

- A type's dependencies show in its initializer, and tests pass fakes without reaching the live app or the user's
  defaults.
- Screens can move into feature modules without carrying a path back to the app.
- A view moved under a new host (a panel, a sheet built from `NSHostingView`) must be given the action; a debug build
  shows the omission the first time the link is used.
- Remaining `.shared` uses inside method bodies (the accessibility trust monitor, the busy gate) are converted when
  the code around them changes, not in one pass.
