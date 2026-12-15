import AppKit
import MacPocketCore
import Synchronization
import XCTest
@testable import MacPocketApp

/// Pages that poll a tool stop while the main window is hidden, minimized or covered, and pick up again when it is
/// shown. The views restart these loops with `.task(id:)` on the window's visibility.
@MainActor
final class HiddenWindowPollingTests: XCTestCase {
    private final class Counter: Sendable {
        let value = Mutex(0)
        func increment() { value.withLock { $0 += 1 } }
        var count: Int { value.withLock { $0 } }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testNetworkTrafficLaunchesNoNettopWhileHidden() async {
        let launches = Counter()
        let traffic = NetworkTrafficModel(readSample: {
            launches.increment()
            return BoundedProcess.Result(status: 0, output: "", errorOutput: "")
        })
        await traffic.run(visible: false)
        XCTAssertEqual(launches.count, 0)

        let shown = Task { await traffic.run(visible: true) }
        await waitUntil { launches.count == 1 }
        shown.cancel()
        await shown.value
        XCTAssertEqual(launches.count, 1)
        XCTAssertTrue(traffic.loaded)
    }

    func testDiskHealthReadsNoSMARTWhileHidden() async {
        let reads = Counter()
        let health = DiskHealthModel(read: { reads.increment(); return [] })
        await health.run(visible: false)
        XCTAssertEqual(reads.count, 0)

        let shown = Task { await health.run(visible: true) }
        await waitUntil { health.loaded }
        shown.cancel()
        await shown.value
        XCTAssertEqual(reads.count, 1)
    }

    func testPortsAreNotReadWhileHidden() async {
        let scans = Counter()
        let ports = PortManagerModel(scan: { _ in scans.increment(); return LocalServerScan(servers: [], lanAddress: nil) })
        await ports.follow(visible: false, autoRefresh: true)
        XCTAssertEqual(scans.count, 0)

        // Shown with automatic refresh: read at once, then on the timer until hidden again.
        let shown = Task { await ports.follow(visible: true, autoRefresh: true) }
        await waitUntil { scans.count == 1 }
        shown.cancel()
        await shown.value
        XCTAssertEqual(scans.count, 1)

        // Automatic refresh off: a window shown again keeps the list it has.
        await ports.follow(visible: true, autoRefresh: false)
        XCTAssertEqual(scans.count, 1)
    }

    func testPortsWithoutAutomaticRefreshAreReadOnceOnOpen() async {
        let scans = Counter()
        let ports = PortManagerModel(scan: { _ in scans.increment(); return LocalServerScan(servers: [], lanAddress: nil) })
        await ports.follow(visible: true, autoRefresh: false)
        XCTAssertEqual(scans.count, 1)
        XCTAssertNotNil(ports.updatedAt)
    }

    func testOnlyOtherRegularAppsCanBeQuitFromTheTrafficList() {
        let running = NSWorkspace.shared.runningApplications
        let paths = NetworkTrafficModel.quittableAppPaths(running + [NSRunningApplication.current], ownPID: getpid())
        if let own = NSRunningApplication.current.bundleURL?.path { XCTAssertFalse(paths.contains(own)) }
        let regular = Set(running.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }.compactMap { $0.bundleURL?.path })
        XCTAssertEqual(paths, regular)
    }
}
