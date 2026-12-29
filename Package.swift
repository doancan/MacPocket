// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MacPocket",
    // The compiler then writes the localizable keys it sees next to its objects (scripts/check/localizations.sh).
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MacPocketCore", targets: ["MacPocketCore"]),
        .executable(name: "macpocket-probe", targets: ["MacPocketProbe"]),
        .executable(name: "MacPocket", targets: ["MacPocketMain"]),
        .executable(name: "MacPocketHelper", targets: ["MacPocketHelper"]),
        .executable(name: "MacPocketWidget", targets: ["MacPocketWidget"]),
        .executable(name: "MacPocketNetworkFilter", targets: ["MacPocketNetworkFilter"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
        .package(path: "Packages/SSHConfigKit"),
        .package(path: "Packages/KeyboardShortcuts"),
        .package(path: "Packages/AIUsageKit"),
    ],
    targets: [
        .target(name: "MacPocketShared"),
        // Benchmark kernels are always built optimized so Debug and Release builds measure the same code.
        // CoreMark's run rules require every file to share one set of flags; core_portme.h reports them.
        .target(name: "CCoreMark", exclude: ["LICENSE.md", "UPSTREAM.json"],
                cSettings: [.unsafeFlags(["-O3"])]),
        .target(name: "CBenchKernels", cSettings: [.unsafeFlags(["-O3"])]),
        .target(name: "MacPocketCore", dependencies: ["MacPocketShared"]),
        // Kept out of MacPocketCore so the privileged helper, which links Core, carries no benchmark code.
        .target(name: "MacPocketBenchmark", dependencies: ["MacPocketShared", "MacPocketCore", "CCoreMark", "CBenchKernels"]),
        .target(name: "MacPocketWidgetUI", dependencies: ["MacPocketShared"]),
        .executableTarget(name: "MacPocketWidget", dependencies: ["MacPocketWidgetUI"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]),
        .target(name: "MacPocketNetworkPolicy"),
        .executableTarget(name: "MacPocketNetworkFilter", dependencies: ["MacPocketNetworkPolicy"]),
        .target(name: "MacPocketAIUsage", dependencies: ["MacPocketShared", "MacPocketCore", .product(name: "UsageCore", package: "AIUsageKit")]),
        // Design tokens and small view helpers that the app and its feature modules share.
        .target(name: "MacPocketUI", dependencies: ["MacPocketShared", "MacPocketCore"]),
        // A feature module: the Window Switcher's runtime with its feature-local core logic (ADR 0033).
        .target(name: "MacPocketWindowSwitcher", dependencies: ["MacPocketShared", "MacPocketCore", "MacPocketUI"]),
        // A feature module: the Menu Bar Organizer's screens, service, visibility control and item mover with its core logic (ADR 0033).
        .target(name: "MacPocketMenuBarOrganizer", dependencies: ["MacPocketShared", "MacPocketCore", "MacPocketUI"]),
        // A feature module: Homebrew's tab screens and state, unattended updates, password prompt and popular list (ADR 0033).
        .target(name: "MacPocketHomebrew", dependencies: ["MacPocketShared", "MacPocketCore", "MacPocketUI"]),
        // A feature module: the screenshot tool's capture, selection, preview cards, pins, editor and scrolling capture (ADR 0033).
        .target(name: "MacPocketScreenshot", dependencies: ["MacPocketShared", "MacPocketCore", "MacPocketUI"]),
        // A feature module: the clipboard history's screens, panel, service, paste stack, pause and its history, search and secret logic (ADR 0033).
        .target(name: "MacPocketClipboard", dependencies: ["MacPocketShared", "MacPocketCore", "MacPocketUI"]),
        // A feature module: the Task Manager's screens, finish notices and the forgotten-process guard with its core logic (ADR 0033).
        .target(name: "MacPocketProcesses", dependencies: ["MacPocketShared", "MacPocketCore", "MacPocketUI"]),
        // A feature module: the Ghostty config editor's document, checks, state and screens (ADR 0033).
        .target(name: "MacPocketGhostty", dependencies: ["MacPocketShared", "MacPocketCore", "MacPocketUI"]),
        .target(name: "MacPocketSSH", dependencies: ["MacPocketShared", .product(name: "SSHConfigKit", package: "SSHConfigKit"), "KeyboardShortcuts"]),
        .executableTarget(name: "MacPocketProbe", dependencies: ["MacPocketCore", "MacPocketBenchmark"]),
        // The app is a library with a one-file executable on top, so `swift build --build-tests` compiles it once for both
        // the MacPocket product and the test bundle (an executable target is compiled a second time as a testable module).
        .executableTarget(name: "MacPocketMain", dependencies: ["MacPocketApp"]),
        .target(name: "MacPocketApp", dependencies: ["MacPocketCore", "MacPocketBenchmark", "MacPocketNetworkPolicy", "MacPocketSSH", "MacPocketAIUsage", "MacPocketUI", "MacPocketWindowSwitcher", "MacPocketMenuBarOrganizer", "MacPocketHomebrew", "MacPocketScreenshot", "MacPocketClipboard", "MacPocketProcesses", "MacPocketGhostty", .product(name: "Sparkle", package: "Sparkle")]),
        .executableTarget(name: "MacPocketHelper", dependencies: ["MacPocketShared", "MacPocketCore"]),
        .target(name: "MacPocketTestSupport", path: "Tests/MacPocketTestSupport"),
        .target(name: "MacPocketHomebrewTestSupport", dependencies: ["MacPocketHomebrew", "MacPocketCore"], path: "Tests/MacPocketHomebrewTestSupport"),
        .testTarget(name: "MacPocketNetworkPolicyTests", dependencies: ["MacPocketNetworkPolicy"]),
        .testTarget(name: "MacPocketCoreTests", dependencies: ["MacPocketCore", "MacPocketTestSupport"], exclude: ["Fixtures"]),
        .testTarget(name: "MacPocketBenchmarkTests", dependencies: ["MacPocketBenchmark", "MacPocketCore", "CCoreMark", "CBenchKernels"]),
        .testTarget(name: "MacPocketWidgetTests", dependencies: ["MacPocketWidgetUI", "MacPocketShared", "MacPocketTestSupport"]),
        .testTarget(name: "MacPocketAppTests", dependencies: ["MacPocketApp", "MacPocketCore", "MacPocketBenchmark", "MacPocketUI", "MacPocketMenuBarOrganizer", "MacPocketHomebrew", "MacPocketScreenshot", "MacPocketClipboard", "MacPocketProcesses", "MacPocketGhostty", "MacPocketSSH", "MacPocketTestSupport", "MacPocketHomebrewTestSupport"], exclude: ["Fixtures"]),
        .testTarget(name: "MacPocketWindowSwitcherTests", dependencies: ["MacPocketWindowSwitcher", "MacPocketCore", "MacPocketTestSupport"]),
        .testTarget(name: "MacPocketMenuBarOrganizerTests", dependencies: ["MacPocketMenuBarOrganizer", "MacPocketCore", "MacPocketTestSupport"]),
        .testTarget(name: "MacPocketScreenshotTests", dependencies: ["MacPocketScreenshot", "MacPocketCore", "MacPocketTestSupport"]),
        .testTarget(name: "MacPocketClipboardTests", dependencies: ["MacPocketClipboard", "MacPocketCore", "MacPocketTestSupport"]),
        .testTarget(name: "MacPocketProcessesTests", dependencies: ["MacPocketProcesses", "MacPocketCore", "MacPocketTestSupport"]),
        .testTarget(name: "MacPocketHomebrewTests", dependencies: ["MacPocketHomebrew", "MacPocketCore", "MacPocketTestSupport", "MacPocketHomebrewTestSupport"]),
        .testTarget(name: "MacPocketGhosttyTests", dependencies: ["MacPocketGhostty", "MacPocketCore", "MacPocketTestSupport"]),
        .testTarget(name: "MacPocketAIUsageTests", dependencies: ["MacPocketAIUsage", "MacPocketTestSupport", .product(name: "UsageCore", package: "AIUsageKit")]),
        .testTarget(name: "MacPocketSSHTests", dependencies: ["MacPocketSSH", .product(name: "SSHConfigKit", package: "SSHConfigKit")]),
    ]
)

// A warning is a defect that has not hurt yet. Every first-party Swift target compiles with warnings as errors, so
// the compiler is the linter (docs/architecture/conventions.md). The vendored C kernels keep their own flags; the
// packages under Packages/ are built with their own manifests.
for target in package.targets where !["CCoreMark", "CBenchKernels"].contains(target.name) {
    target.swiftSettings = (target.swiftSettings ?? []) + [.treatAllWarnings(as: .error)]
}
