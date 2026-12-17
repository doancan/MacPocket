import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp

/// Sparkle's delegate methods are optional Objective-C requirements: a Swift signature that drifts from the
/// header compiles fine and is simply never called. These selectors are the ones Sparkle 2 sends.
@MainActor
final class UpdateServiceDelegateTests: XCTestCase {
    func testEveryDelegateMethodMatchesSparklesSelector() {
        let selectors = [
            "updaterWillRelaunchApplication:",
            "updaterDidNotFindUpdate:",
            "updater:failedToDownloadUpdate:error:",
            "updater:didAbortWithError:",
            "updater:didFinishUpdateCycleForUpdateCheck:error:",
        ]
        for selector in selectors {
            XCTAssertTrue(UpdateService.instancesRespond(to: NSSelectorFromString(selector)), selector)
        }
    }

    /// Without `showUpdateInFocus` Sparkle keeps checks disabled until a found update is answered, so Update never
    /// lands in a session that is ending and gets lost.
    func testTheUserDriverLeavesOutTheFocusRequest() {
        XCTAssertFalse(UpdateService.instancesRespond(to: NSSelectorFromString("showUpdateInFocus")))
        XCTAssertTrue(UpdateService.instancesRespond(to: NSSelectorFromString("showUpdateNotFoundWithError:acknowledgement:")))
        XCTAssertTrue(UpdateService.instancesRespond(to: NSSelectorFromString("showReadyToInstallAndRelaunch:")))
    }
}

/// Images of the update cue in every phase, in the sidebar (narrowest and widest) and the menu bar panel, light
/// and dark, plus the Settings status row. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class UpdateIndicatorRenderTests: XCTestCase {
    private struct Case {
        let name: String
        let phase: UpdatePhase
        var blocker: BusyActivity?
        var endsKeepAwake = false
    }

    private let cases = [
        Case(name: "available", phase: .available(version: "1.4.0")),
        Case(name: "available-awake", phase: .available(version: "1.4.0"), endsKeepAwake: true),
        Case(name: "downloading", phase: .downloading(version: "1.4.0", progress: 0.42)),
        Case(name: "preparing", phase: .preparing(version: "1.4.0")),
        Case(name: "ready", phase: .ready(version: "1.4.0")),
        Case(name: "ready-busy", phase: .ready(version: "1.4.0"), blocker: .screenRecording),
        Case(name: "ready-awake", phase: .ready(version: "1.4.0"), endsKeepAwake: true),
        Case(name: "installing", phase: .installing(version: "1.4.0")),
    ]

    func testTheCueRendersInEveryPhase() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let sidebar = [200, 280].flatMap { width in
            [false, true].map { dark in
                PageRenderHarness.Variant(name: "sidebar-\(width)\(dark ? "-dark" : "")", width: CGFloat(width), height: 190, dark: dark)
            }
        }
        let panel = [false, true].map { PageRenderHarness.Variant(name: "panel\($0 ? "-dark" : "")", width: 368, height: 90, dark: $0) }
        for item in cases {
            let cue = { (placement: UpdateCue.Placement) in
                UpdateCue(placement: placement, phase: item.phase, blocker: item.blocker, endsKeepAwake: item.endsKeepAwake, action: {})
                    // The offscreen window is never key, which would draw the prominent button grey.
                    .environment(\.controlActiveState, .key)
                    .tint(PocketTheme.accent)
            }
            // The sidebar's own insets: 10 pt on each side of the cue (PocketRootView).
            try PageRenderHarness.render(cue(.sidebar).padding(10), name: "update-cue-\(item.name)", into: directory, variants: sidebar)
            try PageRenderHarness.render(cue(.panel).padding(PocketSpacing.s), name: "update-cue-\(item.name)", into: directory,
                                         variants: panel)
        }
        let statuses = [UpdateStatus(), UpdateStatus(phase: .available(version: "1.4.0")),
                        UpdateStatus(phase: .downloading(version: "1.4.0", progress: 0.42)), UpdateStatus(checking: true),
                        UpdateStatus(phase: .ready(version: "1.4.0")), UpdateStatus(problem: .offline),
                        UpdateStatus(problem: .notVerified), UpdateStatus(problem: .downloadFailed(version: "1.4.0"))]
        for (index, status) in statuses.enumerated() {
            try PageRenderHarness.render(Form {
                Section("Güncellemeler") {
                    UpdateStatusRow(status: status, installedVersion: "1.3.2", lastCheck: Date().addingTimeInterval(-7_200),
                                    canCheck: true, blocker: nil, action: {}, checkNow: {})
                }
            }.formStyle(.grouped), name: "update-status-\(index)", into: directory,
            variants: [false, true].map { PageRenderHarness.Variant(name: "settings\($0 ? "-dark" : "")", width: 620, height: 190, dark: $0) })
        }
    }
}
