# Architecture overview

MacPocket is a native macOS app (Swift 6, SwiftUI with AppKit where needed) built
with Swift Package Manager. It targets Apple Silicon and the macOS version declared
in `Package.swift`.

## Targets

| Target | Kind | Responsibility |
| --- | --- | --- |
| `MacPocketShared` | library | Types shared between the app and its extensions |
| `MacPocketBenchmark` | library | Benchmarks (CPU, GPU, memory, disk), drive connection analysis, stress test, scores and history. Kept out of Core so the privileged helper doesn't carry it |
| `CCoreMark` | C library | EEMBC CoreMark, vendored unmodified, with MacPocket's porting files (always `-O3`) |
| `CBenchKernels` | C library | Memory, latency and stress loops for the benchmarks (always `-O3`) |
| `MacPocketCore` | library | Domain and system services: sampling, disk, network, power, cleanup, window logic, developer tools (simulators, git projects through `SafeGit`, storage location). No UI |
| `MacPocketNetworkPolicy` | library | Rule model and matching for per-app internet control |
| `MacPocketAIUsage` | library | AI subscription quota tracking (accounts, credentials, refresh) on top of `UsageCore` |
| `MacPocketSSH` | library | SSH manager UI and runtime on top of `SSHConfigKit` |
| `MacPocketUI` | library | The design system shared by the app and its feature modules: design tokens, theme and page surfaces, page heading and tabs, shared components (search field, icon tiles, sparklines, toast, confirmation, permission card, key combination recorder), the button styles and menu picker, the app icon view, byte and duration formatters, Reduce Motion, a screen's display ID, the 24-hour clock time, the percent formatters and the apps a project folder opens in |
| `MacPocketWindowSwitcher` | library | Feature module: the Window Switcher's model, controller, panel, overlay, hotkeys and command-line service, with the core logic only it uses ([ADR 0033](../decisions/0033-feature-modules.md)) |
| `MacPocketMenuBarOrganizer` | library | Feature module: the Menu Bar Organizer's service, visibility control, item mover and screens, with its settings and drag planning ([ADR 0033](../decisions/0033-feature-modules.md)) |
| `MacPocketHomebrew` | library | Feature module: the Homebrew tab's model, screens, unattended updates and password prompt, with Discover's popular list ([ADR 0033](../decisions/0033-feature-modules.md)) |
| `MacPocketScreenshot` | library | Feature module: the screenshot tool's capture service, selection overlay, preview cards, pins and editor, with scrolling capture, the pin limits and the file writer ([ADR 0033](../decisions/0033-feature-modules.md)) |
| `MacPocketClipboard` | library | Feature module: the clipboard history's service, screens, panel, paste stack, pause menu and search model, with the history, archive, image encoding, search index and credential detection ([ADR 0033](../decisions/0033-feature-modules.md)) |
| `MacPocketGhostty` | library | Feature module: the Ghostty config editor's document, option reference, checks, file store, model and screens ([ADR 0033](../decisions/0033-feature-modules.md)) |
| `MacPocketProcesses` | library | Feature module: the Task Manager's page, process table, grouping and finish notices, and the forgotten-process guard's service, sampler, screens and settings, with the guard's detector, stopper and presets, the long-command list, the command line and working folder readers ([ADR 0033](../decisions/0033-feature-modules.md)) |
| `MacPocketWidgetUI` | library | Widget views and timeline logic |
| `MacPocketApp` | library | The app: SwiftUI views, panels, services, menu bar ([ADR 0035](../decisions/0035-the-app-builds-as-a-library.md)) |
| `MacPocketMain` | executable | The `MacPocket` product's entry point: calls `runMacPocket()` in `MacPocketApp` |
| `MacPocketHelper` | executable | Privileged helper (installed as a launch daemon) |
| `MacPocketNetworkFilter` | executable | Network Extension content filter for internet control |
| `MacPocketWidget` | executable | WidgetKit extension |
| `MacPocketProbe` | executable | Command-line front end to `MacPocketCore` for diagnostics |
| `MacPocketTestSupport` | library | Shared test fixtures and doubles |
| `MacPocketHomebrewTestSupport` | library | Homebrew doubles (scripted brew, fixed analytics) shared by the app and Homebrew tests |

Local packages under `Packages/`:

| Package | Purpose | License |
| --- | --- | --- |
| `SSHConfigKit` | SSH config parser, known_hosts, key management, atomic writes | MIT (project license) |
| `KeyboardShortcuts` | Global shortcut recorder and registration (vendored 2.4.0) | MIT |
| `AIUsageKit` | Provider transport, decoders and scheduling for AI quotas | MIT |

External dependency: [Sparkle](https://github.com/sparkle-project/Sparkle) for
in-app updates.

## Dependency direction

```
MacPocketMain          ──► MacPocketApp
MacPocketApp           ──► MacPocketCore, MacPocketBenchmark, MacPocketNetworkPolicy, MacPocketSSH, MacPocketAIUsage,
                           MacPocketUI, MacPocketWindowSwitcher, MacPocketMenuBarOrganizer, MacPocketHomebrew,
                           MacPocketScreenshot, MacPocketClipboard, MacPocketProcesses, MacPocketGhostty, Sparkle
MacPocketWindowSwitcher ─► MacPocketShared, MacPocketCore, MacPocketUI
MacPocketMenuBarOrganizer ─► MacPocketShared, MacPocketCore, MacPocketUI
MacPocketHomebrew      ──► MacPocketShared, MacPocketCore, MacPocketUI
MacPocketScreenshot    ──► MacPocketShared, MacPocketCore, MacPocketUI
MacPocketClipboard     ──► MacPocketShared, MacPocketCore, MacPocketUI
MacPocketGhostty       ──► MacPocketShared, MacPocketCore, MacPocketUI
MacPocketProcesses     ──► MacPocketShared, MacPocketCore, MacPocketUI
MacPocketUI            ──► MacPocketShared, MacPocketCore
MacPocketCore          ──► MacPocketShared
MacPocketBenchmark     ──► MacPocketShared, MacPocketCore, CCoreMark, CBenchKernels
MacPocketAIUsage       ──► MacPocketShared, MacPocketCore, UsageCore (AIUsageKit)
MacPocketSSH           ──► MacPocketShared, SSHConfigKit, KeyboardShortcuts
MacPocketNetworkFilter ──► MacPocketNetworkPolicy
MacPocketHelper        ──► MacPocketShared, MacPocketCore
MacPocketProbe         ──► MacPocketCore, MacPocketBenchmark
MacPocketWidget        ──► MacPocketWidgetUI ──► MacPocketShared
```

- Domain code in `MacPocketCore` does not import SwiftUI. Views live in
  `MacPocketApp` and call services through protocols so tests can substitute
  doubles.
- Feature modules (`SSH`, `AIUsage`) depend only on the public surface of the
  packages they wrap.
- A feature module that holds a slice of the app (`WindowSwitcher`, `MenuBarOrganizer`, `Homebrew`, `Screenshot`,
  `Clipboard`, `Processes`, `Ghostty`) never imports `MacPocketApp`; the app passes in the services it needs (`WindowSwitcherHost`,
  `MenuBarOrganizerHost`, `ScreenshotHost`, `ClipboardHost`, `ProcessesHost`, and the Homebrew model's and updater's
  init parameters).
  Its API is `package`, not `public` ([ADR 0033](../decisions/0033-feature-modules.md)).
- The compiler enforces these boundaries through the target graph in `Package.swift`.

## Processes

| Process | Privilege | Why it exists |
| --- | --- | --- |
| App (`MacPocket`) | User | UI, menu bar, all unprivileged features |
| Helper (`MacPocketFanHelper`) | root, launch daemon | SMC fan writes and LAN MAC discovery; validates every request and returns fans to macOS if the app stops responding or the machine runs hot. Talks to the app over XPC (`MacPocketHelperProtocol`) |
| Network filter | system extension | Allows or blocks new connections by signed app identity |
| Widget | sandboxed extension | Shows disk usage and the chosen Mac readings on the desktop, from two files the app writes ([ADR 0039](../decisions/0039-the-mac-status-widget-reads-a-snapshot.md)) |

State that outlives a process is stored in the app's support folder and `UserDefaults`
([Data on this Mac](security-and-privacy.md#data-on-this-mac)); the helper holds no persistent state and restores
safe defaults when it restarts.

## Repository layout

```
Sources/          Swift targets listed above
Packages/         Local Swift packages
Resources/        Info.plists, entitlements, icons, localizations, offline databases
Tests/            Unit and integration tests, one test target per module
scripts/          Build, release, check, data, audit and benchmark scripts
site/             Public website (static HTML and CSS)
docs/             Documentation and README images
changelog.d/      Release notes of merged changes until the next release
.github/          CI workflows, issue and pull request templates
```
