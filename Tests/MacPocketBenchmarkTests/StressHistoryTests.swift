import XCTest
@testable import MacPocketBenchmark

final class StressHistoryTests: XCTestCase {
    private var directory: URL = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "stress-history-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var url: URL { directory.appending(path: "stress-history.json") }

    private static func record(at seconds: Double, reason: StressStopReason = .completed) -> StressRecord {
        let samples = (1...40).map { second in
            StressSample(elapsed: Double(second), cpuRate: second > 30 ? 90 : 100, gpuTeraflops: nil, memoryGigabytesPerSecond: 50, memoryErrors: 2)
        }
        return StressRecord(date: Date(timeIntervalSince1970: seconds), summary: StressSummary(samples: samples, reason: reason),
                            plan: StressTestPlan(cpu: true, gpu: false, memory: true, durationSeconds: 60, memoryBytes: 0, cpuThreads: 1),
                            peakCelsius: 91.5)
    }

    func testARunSurvivesARelaunchWithEverythingTheSummaryShows() async throws {
        let failed = Self.record(at: 1_000, reason: .failed("Metal yok"))
        let finished = Self.record(at: 2_000)
        try await StressHistoryStore(url: url).add(failed)
        try await StressHistoryStore(url: url).add(finished)
        let reloaded = try await StressHistoryStore(url: url).records()
        XCTAssertEqual(reloaded, [finished, failed], "newest first, every field and the stop reason kept")
        XCTAssertEqual(reloaded[0].seconds, 40)
        XCTAssertEqual(reloaded[0].memoryErrors, 2)
        XCTAssertEqual(reloaded[0].peakCelsius, 91.5)
        XCTAssertEqual(reloaded[0].lowestStability, reloaded[0].cpuStability, "the GPU did not run, memory was steady")
    }

    func testOnlyTheLastTenAreKept() async throws {
        let store = StressHistoryStore(url: url)
        for index in 0..<12 { try await store.add(Self.record(at: Double(index))) }
        let kept = try await StressHistoryStore(url: url).records()
        XCTAssertEqual(kept.count, StressHistoryStore.limit)
        XCTAssertEqual(kept.first?.date, Date(timeIntervalSince1970: 11))
        XCTAssertEqual(kept.last?.date, Date(timeIntervalSince1970: 2))
    }

    /// A damaged file used to make every later save fail, with a warning on each run and no way out from the app.
    func testADamagedFileIsMovedAsideOnceAndTheHistoryStartsAgain() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let store = StressHistoryStore(url: url, now: { Date(timeIntervalSince1970: 1_700_000_000) })
        let empty = try await store.records()
        XCTAssertEqual(empty, [])
        let recovered = await store.takeRecoveredBackup()
        let backup = try XCTUnwrap(recovered)
        XCTAssertTrue(backup.lastPathComponent.hasPrefix("stress-history-unreadable-"), backup.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "not json", "the old file is kept")
        let nothingMore = await store.takeRecoveredBackup()
        XCTAssertNil(nothingMore, "reported once")
        let record = Self.record(at: 5)
        try await store.add(record)
        let reloaded = try await StressHistoryStore(url: url).records()
        XCTAssertEqual(reloaded, [record])
    }

    /// A stop reason added by a later version made the whole file unreadable for an older one.
    func testAnEntryThisVersionCantReadIsKeptAndTheRestRead() async throws {
        let known = Self.record(at: 1_000)
        try await StressHistoryStore(url: url).add(known)
        var entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        var future = entries[0]
        future["id"] = UUID().uuidString
        future["date"] = "2030-01-01T00:00:00Z"
        future["reason"] = ["batteryTooWarm": [String: Any]()]
        entries.insert(future, at: 0)
        try JSONSerialization.data(withJSONObject: entries).write(to: url)

        let store = StressHistoryStore(url: url)
        let read = try await store.records()
        XCTAssertEqual(read, [known])
        let added = Self.record(at: 2_000)
        try await store.add(added)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertEqual(written.count, 3)
        XCTAssertEqual(written.first?["id"] as? String, future["id"] as? String, "the unknown entry survives, ordered by its date")
        let reloaded = try await StressHistoryStore(url: url).records()
        XCTAssertEqual(reloaded, [added, known])
    }
}
