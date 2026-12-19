import XCTest
@testable import MacPocketWindowSwitcher

/// Sleeps until the test wakes it, so the warmer's delays never depend on the clock.
@MainActor
private final class ManualSleeper {
    private(set) var requested: [Duration] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var waitingCount: Int { waiting.count }

    func sleep(_ duration: Duration) async {
        requested.append(duration)
        await withCheckedContinuation { waiting.append($0) }
    }

    func wakeAll() {
        let sleepers = waiting
        waiting = []
        sleepers.forEach { $0.resume() }
    }
}

@MainActor
final class SwitcherCatalogWarmerTests: XCTestCase {
    private var sleeper: ManualSleeper!
    private var scans = 0
    private var idle = true
    private var warmer: SwitcherCatalogWarmer!

    override func setUp() async throws {
        sleeper = ManualSleeper()
        scans = 0
        idle = true
        warmer = SwitcherCatalogWarmer(refresh: { [unowned self] in scans += 1 },
                                       sleep: { [sleeper] in await sleeper?.sleep($0) })
    }

    override func tearDown() async throws {
        warmer.stop()
        sleeper.wakeAll()
    }

    private var isIdle: @MainActor () -> Bool { { [unowned self] in idle } }

    /// Lets scheduled tasks reach their sleep; the main actor runs them in order, so no time passes.
    private func untilSleeping(_ count: Int) async {
        for _ in 0..<100 where sleeper.waitingCount < count { await Task.yield() }
        XCTAssertEqual(sleeper.waitingCount, count)
    }

    func testAnEnvironmentChangeScansOnceAfterItSettles() async {
        warmer.environmentChanged()
        warmer.scheduleAfterEnvironmentChange(isIdle: isIdle)
        await untilSleeping(1)
        XCTAssertEqual(sleeper.requested, [SwitcherCatalogWarmer.settleDelay])
        XCTAssertEqual(scans, 0)
        XCTAssertFalse(warmer.isPreparedForCurrentEnvironment)

        sleeper.wakeAll()
        await warmer.waitForScheduledScan()
        XCTAssertEqual(scans, 1)
        XCTAssertTrue(warmer.isPreparedForCurrentEnvironment)
        XCTAssertFalse(warmer.isWarming)
    }

    func testABurstOfChangesCoalescesIntoOneScan() async {
        for expected in 1...3 {
            warmer.environmentChanged()
            warmer.scheduleAfterEnvironmentChange(isIdle: isIdle)
            await untilSleeping(expected)
        }
        sleeper.wakeAll()
        await warmer.waitForScheduledScan()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(scans, 1)
        XCTAssertTrue(warmer.isPreparedForCurrentEnvironment)
    }

    func testAnOpenSwitcherSkipsTheBackgroundScan() async {
        warmer.environmentChanged()
        warmer.scheduleAfterEnvironmentChange(isIdle: isIdle)
        await untilSleeping(1)
        idle = false
        sleeper.wakeAll()
        await warmer.waitForScheduledScan()
        XCTAssertEqual(scans, 0)
        XCTAssertFalse(warmer.isPreparedForCurrentEnvironment)
    }

    func testASessionScanCancelsThePendingBackgroundScan() async {
        warmer.environmentChanged()
        warmer.scheduleAfterEnvironmentChange(isIdle: isIdle)
        await untilSleeping(1)
        warmer.markPrepared()
        XCTAssertFalse(warmer.isWarming)
        sleeper.wakeAll()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(scans, 0)
        XCTAssertTrue(warmer.isPreparedForCurrentEnvironment)
    }

    func testAChangeDuringTheScanLeavesTheListUnprepared() async {
        warmer = SwitcherCatalogWarmer(refresh: { [unowned self] in
            scans += 1
            warmer.environmentChanged()
        }, sleep: { [sleeper] in await sleeper?.sleep($0) })
        warmer.scheduleAfterEnvironmentChange(isIdle: isIdle)
        await untilSleeping(1)
        let scan = Task { await warmer.waitForScheduledScan() }
        sleeper.wakeAll()
        await scan.value
        XCTAssertEqual(scans, 1)
        XCTAssertFalse(warmer.isPreparedForCurrentEnvironment)
    }
}
