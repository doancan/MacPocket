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
    private func makeService(probe: @escaping ConnectionWatchService.Probe = { true }) -> ConnectionWatchService {
        ConnectionWatchService(defaults: defaults, sleep: { _ in }, probe: probe) { [weak self] _, _, id in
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

    /// Wi-Fi stays joined and the router answers while the provider is down: the path stays satisfied, so only
    /// the reachability check sees the outage.
    func testInternetDownWhileTheLinkStaysUpIsAnOutage() async {
        let reachable = Flag(true)
        let service = makeService(probe: { reachable.value })
        service.pathUpdated(satisfied: true, at: t0)
        await service.probeTask?.value
        XCTAssertEqual(service.online, true)

        reachable.value = false
        await service.checkInternet(at: t0 + 30)
        XCTAssertEqual(service.online, true, "one failed check is not an outage")
        await service.checkInternet(at: t0 + 40)
        XCTAssertEqual(service.online, false)
        XCTAssertEqual(service.log.ongoingSince, t0 + 30, "the outage starts at the first failed check")
        await waitForPosts(1)
        XCTAssertEqual(posted, ["down"])

        reachable.value = true
        await service.checkInternet(at: t0 + 100)
        await waitForPosts(2)
        XCTAssertEqual(posted, ["down", "up"])
        XCTAssertEqual(service.log.outages.first?.duration, 70)
        XCTAssertEqual(service.pathSatisfied, true, "the link itself never went down")
    }

    func testWithAlertsOffNothingIsProbed() async {
        defaults.set(false, forKey: ConnectionWatchService.alertsKey)
        let calls = Counter()
        let service = makeService(probe: { calls.increment(); return false })
        service.pathUpdated(satisfied: true, at: t0)
        await service.probeTask?.value
        await service.checkInternet(at: t0 + 30)
        await service.checkInternet(at: t0 + 40)
        XCTAssertEqual(calls.value, 0)
        XCTAssertEqual(service.online, true)
    }

    func testLinkComingBackIsCheckedBeforeItCountsAsOnline() async {
        let reachable = Flag(true)
        let service = makeService(probe: { reachable.value })
        service.pathUpdated(satisfied: true, at: t0)
        await service.probeTask?.value
        service.pathUpdated(satisfied: false, at: t0 + 10)
        XCTAssertEqual(service.online, false)
        reachable.value = false
        service.pathUpdated(satisfied: true, at: t0 + 20)
        await service.probeTask?.value
        XCTAssertEqual(service.online, false, "Wi-Fi is back but the internet is not")
    }

    /// A Mac going to sleep loses its link; Wi-Fi then takes a few seconds to join again after waking. Neither is
    /// an outage.
    func testSleepAndWakeAreNotAnOutage() async {
        let service = makeService()
        service.record(online: true, at: t0)
        service.systemWillSleep()
        service.record(online: false, at: t0 + 1)
        service.systemDidWake()
        service.record(online: false, at: t0 + 3_600)
        service.record(online: true, at: t0 + 3_612)
        await service.announceTask?.value
        await service.wakeTask?.value
        XCTAssertTrue(service.log.outages.isEmpty)
        XCTAssertNil(service.log.ongoingSince)
        XCTAssertTrue(posted.isEmpty)
    }

    func testNoReturnNoticeForADropThatWasNeverAnnounced() async {
        let service = makeService()
        // Launched without a connection: the baseline, not news, so its end is not news either.
        service.record(online: false, at: t0)
        service.record(online: true, at: t0 + 60)
        await service.announceTask?.value
        await Task.yield()
        XCTAssertTrue(posted.isEmpty)
    }
}

/// Mutable values the probe closures read; tests run on the main actor, so access never overlaps.
private final class Flag: @unchecked Sendable {
    var value: Bool
    init(_ value: Bool) { self.value = value }
}

private final class Counter: @unchecked Sendable {
    private(set) var value = 0
    func increment() { value += 1 }
}
