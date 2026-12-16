import XCTest
@testable import MacPocketCore

final class LastWindowQuitRulesTests: XCTestCase {
    private let launched = Date(timeIntervalSinceReferenceDate: 500_000)
    private var settings: LastWindowQuitSettings {
        var settings = LastWindowQuitSettings()
        settings.enabled = true
        settings.apps = ["com.apple.TextEdit", "com.apple.finder"]
        return settings
    }

    private func verdict(_ settings: LastWindowQuitSettings? = nil, bundle: String? = "com.apple.TextEdit", regular: Bool = true,
                         terminated: Bool = false, launchedAt: Date? = nil, after: TimeInterval = 60, previous: Int = 1,
                         windows: ApplicationWindowCount? = .init(listed: 0, standard: 0, elsewhere: 0)) -> LastWindowQuitRules.Verdict {
        let launch = launchedAt ?? launched
        return LastWindowQuitRules.verdict(settings: settings ?? self.settings, bundleIdentifier: bundle, isRegularApp: regular,
                                           isTerminated: terminated, launchedAt: launchedAt == nil ? launched : launch,
                                           now: launch.addingTimeInterval(after), previousStandardWindows: previous, windows: windows)
    }

    func testQuitsWhenTheLastWindowOfAChosenAppCloses() {
        XCTAssertEqual(verdict(), .quit)
    }

    func testMinimizedAndOtherSpaceWindowsKeepItRunning() {
        XCTAssertEqual(verdict(windows: .init(listed: 1, standard: 1, elsewhere: 0)), .hasWindows, "a minimized window is listed")
        XCTAssertEqual(verdict(windows: .init(listed: 0, standard: 0, elsewhere: 1)), .hasWindows, "a window on another Space")
    }

    func testUnknownCountKeepsItRunning() {
        XCTAssertEqual(verdict(windows: nil), .unknown)
    }

    func testClosingAPanelWhenThereWasNoWindowDoesNothing() {
        XCTAssertEqual(verdict(previous: 0), .hadNoWindow)
    }

    func testCancellingAnOpenDialogWithNoDocumentDoesNotQuit() {
        // Before: only the Open dialog (listed 1, standard 0). After: nothing.
        let before = ApplicationWindowCount(listed: 1, standard: 0, elsewhere: 0)
        XCTAssertEqual(verdict(previous: before.standardTotal), .hadNoWindow)
        XCTAssertTrue(LastWindowQuitRules.isStandard(role: "AXWindow", subrole: "AXStandardWindow"))
        XCTAssertFalse(LastWindowQuitRules.isStandard(role: "AXWindow", subrole: "AXDialog"))
    }

    func testAnOpenDialogKeepsTheAppRunningAfterTheLastDocumentCloses() {
        XCTAssertEqual(verdict(windows: .init(listed: 1, standard: 0, elsewhere: 0)), .hasWindows)
    }

    func testWindowsClosedWhileTheAppStartsAreIgnored() {
        XCTAssertEqual(verdict(after: LastWindowQuitRules.launchGrace - 1), .launching)
        XCTAssertEqual(LastWindowQuitRules.verdict(settings: settings, bundleIdentifier: "com.apple.TextEdit", isRegularApp: true,
                                                   isTerminated: false, launchedAt: nil, now: launched, previousStandardWindows: 1,
                                                   windows: .init(listed: 0, standard: 0, elsewhere: 0)), .launching, "unknown launch time")
    }

    func testFinderMacPocketAndBackgroundAppsAreNeverQuit() {
        XCTAssertEqual(verdict(bundle: "com.apple.finder"), .excluded, "even when the stored list names it")
        XCTAssertEqual(verdict(bundle: "com.doancan.MacPocket"), .excluded)
        XCTAssertEqual(verdict(bundle: "com.doancan.MacPocket.dev"), .excluded)
        XCTAssertEqual(verdict(regular: false), .excluded)
        XCTAssertEqual(verdict(bundle: nil), .excluded)
    }

    func testOnlyChosenAppsWhileOn() {
        XCTAssertEqual(verdict(bundle: "com.apple.Preview"), .notChosen)
        var off = settings
        off.enabled = false
        XCTAssertEqual(verdict(off), .notChosen)
        XCTAssertEqual(verdict(terminated: true), .terminated)
    }

    func testSettingsAreOffByDefault() {
        XCTAssertFalse(LastWindowQuitSettings().isActive)
        var finderOnly = LastWindowQuitSettings()
        finderOnly.enabled = true
        finderOnly.apps = ["com.apple.finder"]
        XCTAssertFalse(finderOnly.isActive, "nothing it may quit")
        XCTAssertTrue(settings.isActive)
    }

    func testSubrolesThatCount() {
        XCTAssertTrue(LastWindowQuitRules.counts(role: "AXWindow", subrole: "AXStandardWindow"))
        XCTAssertTrue(LastWindowQuitRules.counts(role: "AXWindow", subrole: "AXDialog"))
        XCTAssertTrue(LastWindowQuitRules.counts(role: "AXWindow", subrole: nil))
        XCTAssertFalse(LastWindowQuitRules.counts(role: "AXWindow", subrole: "AXFloatingWindow"))
        XCTAssertFalse(LastWindowQuitRules.counts(role: "AXSheet", subrole: nil))
    }

    func testAVisibleWindowAccessibilityMissedMakesTheCountUnknown() {
        XCTAssertNil(LastWindowQuitRules.unlistedOffscreen([(id: 5, onScreen: true)], listed: []),
                     "the person switched to the Space with the app's last window while it was counted")
        XCTAssertEqual(LastWindowQuitRules.unlistedOffscreen([(id: 5, onScreen: true), (id: 6, onScreen: false)], listed: [5]), [6])
        XCTAssertEqual(LastWindowQuitRules.unlistedOffscreen([], listed: []), [])
    }

    func testWindowsElsewhereFromSpaceMembership() {
        let current = WindowSpace(id: 1, ordinal: 1, displayIdentifier: "main", kind: .desktop, visible: true)
        let other = WindowSpace(id: 2, ordinal: 2, displayIdentifier: "main", kind: .desktop, visible: false)
        let spaces = WindowSpaceSnapshot(spaces: [current, other], memberships: [10: [2], 11: [1], 12: [], 13: [99]])
        XCTAssertEqual(LastWindowQuitRules.windowsElsewhere(offscreen: [], spaces: WindowSpaceSnapshot()), 0)
        XCTAssertEqual(LastWindowQuitRules.windowsElsewhere(offscreen: [10], spaces: spaces), 1, "on another Space")
        XCTAssertEqual(LastWindowQuitRules.windowsElsewhere(offscreen: [11, 12], spaces: spaces), 0, "closed leftovers and ordered out")
        XCTAssertNil(LastWindowQuitRules.windowsElsewhere(offscreen: [13], spaces: spaces), "an unknown Space")
        XCTAssertNil(LastWindowQuitRules.windowsElsewhere(offscreen: [14], spaces: spaces), "not read")
        XCTAssertNil(LastWindowQuitRules.windowsElsewhere(offscreen: [10], spaces: WindowSpaceSnapshot()), "no Space information")
        XCTAssertNil(LastWindowQuitRules.windowsElsewhere(offscreen: [10], spaces: WindowSpaceSnapshot(spaces: [current, other], memberships: [10: [2]], partial: true)))
    }
}
