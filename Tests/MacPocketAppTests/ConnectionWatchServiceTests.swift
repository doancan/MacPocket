import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

@MainActor
final class ConnectionWatchServiceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var posted: [String] = []
    private var postWaiter: CheckedContinuation<Void, Never>?
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
        defaults.set(true, forKey: ConnectionWatchService.alertsKey)
        posted = []
    }


    /// A sleeper that returns at once: the tests decide when the delay is "over" by awaiting the announcement
    /// task, never by waiting on the wall clock.
    private func makeService() -> ConnectionWatchService {
        ConnectionWatchService(defaults: defaults, sleep: { _ in }) { [weak self] _, _, id in
            self?.posted.append(id)
            self?.postWaiter?.resume()
            self?.postWaiter = nil
        }
    }

    /// Suspends until the poster has been called `count` times in total.
    private func waitForPosts(_ count: Int) async {
        while posted.count < count {
            await withCheckedContinuation { postWaiter = $0 }
        }
    }

    func testLongOutageAnnouncesDropAndRecoveryAndIsKept() async {
        let service = makeService()
        service.record(online: true, at: t0)
        service.record(online: false, at: t0 + 1)
        await waitForPosts(1)
        XCTAssertEqual(posted, ["down"])
        service.record(online: true, at: t0 + 61)
        await waitForPosts(2)
        XCTAssertEqual(posted, ["down", "up"])
        XCTAssertEqual(service.log.outages.count, 1)
        // Persisted: a new service on the same defaults sees the history.
        XCTAssertEqual(ConnectionWatchService(defaults: defaults).log.outages.count, 1)
    }

    func testTimeWithTheModuleOffIsNotRecordedAsAnOutage() async {
        let service = makeService()
        service.record(online: true, at: t0)
        service.record(online: false, at: t0 + 1)
        // The network tools module is turned off while offline and on again an hour later, back online.
        service.stop()
        service.record(online: true, at: t0 + 3_600)
        await service.announceTask?.value
        XCTAssertTrue(service.log.outages.isEmpty, "nothing was watched while the module was off")
        XCTAssertNil(service.log.ongoingSince)
    }

    func testFlapShorterThanTheDelayStaysSilent() async {
        let service = makeService()
        service.record(online: true, at: t0)
        service.record(online: false, at: t0)
        service.record(online: true, at: t0 + 0.01)
        await service.announceTask?.value
        XCTAssertTrue(posted.isEmpty)
    }

    func testStartingOfflineIsNotNewsAndAlertsOffStaysSilent() async {
        let service = makeService()
        service.record(online: false, at: t0)
        await service.announceTask?.value
        XCTAssertTrue(posted.isEmpty, "the first reading after launch is only the baseline")

        defaults.set(false, forKey: ConnectionWatchService.alertsKey)
        let quiet = makeService()
        quiet.record(online: true, at: t0)
        quiet.record(online: false, at: t0 + 1)
        await quiet.announceTask?.value
        quiet.record(online: true, at: t0 + 100)
        await quiet.announceTask?.value
        XCTAssertTrue(posted.isEmpty)
        XCTAssertEqual(quiet.log.outages.count, 1, "outages are still recorded with notifications off")
    }

    func testClearingHistoryPersists() {
        let service = makeService()
        service.record(online: true, at: t0)
        service.record(online: false, at: t0 + 1)
        service.record(online: true, at: t0 + 30)
        service.clearHistory()
        XCTAssertTrue(ConnectionWatchService(defaults: defaults).log.outages.isEmpty)
    }
}
