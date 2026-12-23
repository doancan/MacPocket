import AppKit
import XCTest
@testable import MacPocketApp

@MainActor
final class MainWindowVisibilityTests: XCTestCase {
    /// Nothing is measured for a window while the displays sleep; it goes on when they wake.
    func testAWindowIsNotSeenWhileTheDisplaysSleep() {
        var reports: [Bool] = []
        let probe = MainWindowVisibility.Probe(changed: { reports.append($0) }, opened: { _ in })
        let window = SeenWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = probe
        let center = NSWorkspace.shared.notificationCenter
        // The displays of the Mac that runs the test may sleep; start from awake.
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(reports.last, true)

        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        XCTAssertEqual(reports.last, false)

        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(reports.last, true)
        window.contentView = nil
    }

    /// Reports itself on screen without being shown.
    private final class SeenWindow: NSWindow {
        override var isVisible: Bool { true }
        override var occlusionState: NSWindow.OcclusionState { .visible }
    }
}
