import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor
final class MemoryCleanerTests: XCTestCase {
    private func cleaner(_ outcome: MaintenanceOutcome?, ready: Bool = true) -> MemoryCleaner {
        let results = outcome.map { outcome in
            MaintenanceCatalog.tasks(isExecutable: { _ in true }).filter { $0.id == .purgeMemory }.map { MaintenanceResult(task: $0, outcome: outcome) }
        } ?? []
        return MemoryCleaner(runTask: { _ in results },
                      tasks: { MaintenanceCatalog.tasks(isExecutable: { _ in ready }) },
                      settle: .zero)
    }

    /// Readings in order: before, then after.
    private func readings(_ values: [(cached: UInt64?, free: UInt64)], takenAt: Date = .distantFuture) -> MemoryCleaner.Reading {
        let box = Counter()
        return { box.next(values.map { MemoryCleaner.Sample(cached: $0.cached, free: $0.free, takenAt: takenAt) }) }
    }

    private final class Counter: @unchecked Sendable {   // used from the main actor only, in tests
        private var index = 0
        func next(_ values: [MemoryCleaner.Sample]) -> MemoryCleaner.Sample? {
            defer { index += 1 }
            return values.indices.contains(index) ? values[index] : nil
        }
    }

    func testAPurgeReportsWhatTheReadingsShow() async {
        let cleaner = cleaner(.ran(seconds: 1, note: nil))
        await cleaner.clean(read: readings([(cached: 5_000, free: 1_000), (cached: 1_200, free: 3_900)]))
        XCTAssertEqual(cleaner.state, .finished(MemoryCleaningReport(cachedFreedBytes: 3_800, freeGainedBytes: 2_900)))
    }

    func testNothingToFreeIsSaidAsSuchAndNeverNegative() async {
        let cleaner = cleaner(.ran(seconds: 1, note: nil))
        await cleaner.clean(read: readings([(cached: 100, free: 900), (cached: 400, free: 500)]))
        XCTAssertEqual(cleaner.state, .finished(MemoryCleaningReport(cachedFreedBytes: 0, freeGainedBytes: 0)))
    }

    func testAMissingReadingMeansNoClaim() async {
        let cleaner = cleaner(.ran(seconds: 1, note: nil))
        await cleaner.clean(read: readings([(cached: nil, free: 10), (cached: nil, free: 20)]))
        XCTAssertEqual(cleaner.state, .finished(nil))
        let second = self.cleaner(.ran(seconds: 1, note: nil))
        await second.clean(read: readings([]))
        XCTAssertEqual(second.state, .finished(nil), "no reading at all is not an error and not a number")
    }

    func testAReadingTakenBeforeThePurgeIsNeverUsedAsTheResult() async {
        // The monitor handed back its old snapshot every time: the effect cannot be measured, so nothing is claimed.
        let cleaner = cleaner(.ran(seconds: 1, note: nil))
        await cleaner.clean(read: readings([(cached: 5_000, free: 1_000), (cached: 5_000, free: 1_000), (cached: 5_000, free: 1_000),
                                            (cached: 5_000, free: 1_000)], takenAt: .distantPast))
        XCTAssertEqual(cleaner.state, .finished(nil))
    }

    func testADeclinedPasswordIsNotAFailure() async {
        let cleaner = cleaner(.skipped("Yönetici onayı verilmedi."))
        await cleaner.clean(read: readings([(cached: 1, free: 1)]))
        XCTAssertEqual(cleaner.state, .notRun("Yönetici onayı verilmedi."))
    }

    func testAFailedPurgeShowsItsMessage() async {
        let cleaner = cleaner(.failed("Çıkış kodu 1."))
        await cleaner.clean(read: readings([(cached: 1, free: 1)]))
        XCTAssertEqual(cleaner.state, .failed("Çıkış kodu 1."))
    }

    func testNoResultAtAllIsAFailure() async {
        let cleaner = cleaner(nil)
        await cleaner.clean(read: readings([(cached: 1, free: 1)]))
        if case .failed = cleaner.state {} else { XCTFail("expected a failure, got \(cleaner.state)") }
    }

    func testAMacWithoutPurgeSaysSoInsteadOfRunning() async {
        let cleaner = cleaner(.ran(seconds: 1, note: nil), ready: false)
        await cleaner.clean(read: readings([(cached: 1, free: 1)]))
        if case .failed = cleaner.state {} else { XCTFail("expected a failure, got \(cleaner.state)") }
    }

    func testDismissingClearsTheMessage() async {
        let cleaner = cleaner(.failed("x"))
        await cleaner.clean(read: readings([(cached: 1, free: 1)]))
        cleaner.dismiss()
        XCTAssertEqual(cleaner.state, .idle)
    }

    func testAdviceFollowsThePressure() {
        XCTAssertEqual(MemoryCleaningAdvice(pressureLevel: nil), .unknown)
        XCTAssertEqual(MemoryCleaningAdvice(pressureLevel: 1), .notNeeded)
        XCTAssertEqual(MemoryCleaningAdvice(pressureLevel: 0), .notNeeded)
        XCTAssertEqual(MemoryCleaningAdvice(pressureLevel: 2), .closeApplications)
        XCTAssertEqual(MemoryCleaningAdvice(pressureLevel: 4), .closeApplications)
    }

    func testTheReportNeedsBothReadings() {
        XCTAssertNil(MemoryCleaningReport.make(cachedBefore: nil, cachedAfter: 5, freeBefore: 1, freeAfter: 2))
        XCTAssertNil(MemoryCleaningReport.make(cachedBefore: 5, cachedAfter: nil, freeBefore: 1, freeAfter: 2))
        XCTAssertEqual(MemoryCleaningReport.make(cachedBefore: 9, cachedAfter: 4, freeBefore: 10, freeAfter: 3)?.freeGainedBytes, 0)
    }
}
