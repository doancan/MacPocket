import AppKit
import Combine
import XCTest
@testable import MacPocketApp

@MainActor
final class AccessibilityTrustMonitorTests: XCTestCase {
    private var reads = 0
    private var trusted = false
    private var center: NotificationCenter!
    private var distributed: NotificationCenter!
    private var monitor: AccessibilityTrustMonitor!

    override func setUp() async throws {
        try await super.setUp()
        reads = 0
        trusted = false
        center = NotificationCenter()
        distributed = NotificationCenter()
        monitor = AccessibilityTrustMonitor(readTrust: { [unowned self] in
            MainActor.assumeIsolated {
                reads += 1
                return trusted
            }
        }, center: center, distributedCenter: distributed, schedulesTimer: false)
    }

    /// The four tools that need Accessibility share one read per check; each still runs on every check.
    func testOneReadPerCheckForEveryWatcher() {
        var seen: [Bool] = []
        let tokens = (0..<4).map { _ in monitor.watch { [unowned self] in seen.append(monitor.isTrusted()) } }
        monitor.check()
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(seen, [false, false, false, false])
        trusted = true
        monitor.check()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(seen.suffix(4), [true, true, true, true])
        withExtendedLifetime(tokens) {}
    }

    func testChecksRunOnlyWhileSomethingWatches() {
        monitor.check()
        XCTAssertEqual(reads, 0)
        let first = monitor.watch {}
        let second = monitor.watch {}
        XCTAssertTrue(monitor.isWatching)
        first.cancel()
        XCTAssertTrue(monitor.isWatching)
        second.cancel()
        XCTAssertFalse(monitor.isWatching)
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        monitor.check()
        XCTAssertEqual(reads, 0)
    }

    /// Outside a check, a tool reads the current value itself.
    func testReadsOutsideACheckAreFresh() {
        XCTAssertFalse(monitor.isTrusted())
        trusted = true
        XCTAssertTrue(monitor.isTrusted())
        XCTAssertEqual(reads, 2)
    }

    func testActivationAndTheSystemNotificationCheckAtOnce() async {
        var checks = 0
        let token = monitor.watch { checks += 1 }
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(checks, 1)
        distributed.post(name: AccessibilityTrustMonitor.changedNotification, object: nil)
        for _ in 0..<100 where checks < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(checks, 2)
        withExtendedLifetime(token) {}
    }

    func testTheSharedMonitorPollsWithOneTimerWhileWatched() {
        let shared = AccessibilityTrustMonitor.shared
        let wasWatching = shared.isWatching
        let token = shared.watch {}
        XCTAssertTrue(shared.isWatching)
        token.cancel()
        XCTAssertEqual(shared.isWatching, wasWatching)
    }
}
