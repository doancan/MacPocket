import XCTest
@testable import MacPocketCore

final class PowerHistoryTests: XCTestCase {
    private func url() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-history-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root.appendingPathComponent("history.json")
    }
    private func snapshot(_ seconds: TimeInterval) -> SystemSnapshot {
        .init(capturedAt: Date(timeIntervalSince1970: seconds), hardwareModel: "fixture", logicalCPUCount: 2,
              cpuUserPercent: nil, cpuSystemPercent: nil, cpuIdlePercent: nil, physicalMemoryBytes: 1024,
              freeMemoryBytes: 100, wiredMemoryBytes: 200, compressedMemoryBytes: 50, uptimeSeconds: 100,
              thermalState: "nominal", volumes: [], power: .init(source: "AC Power", batteryPresent: false,
              chargePercent: nil, isCharging: nil, lowPowerMode: false))
    }
    func testSamplingIntervalAndExplicitSleepEvents() async throws {
        let store = PowerHistoryStore(url: url())
        _ = try await store.record(snapshot(100))
        let suppressed = try await store.record(snapshot(110))
        XCTAssertNil(suppressed)
        _ = try await store.record(snapshot(111), event: "Uyku")
        let records = try await store.entries()
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records.last?.event, "Uyku")
        XCTAssertNil(records.first?.chargePercent)
    }
    func testRecordAfterATornLastLineIsNotLost() async throws {
        let url = url()
        _ = try await PowerHistoryStore(url: url).record(snapshot(100))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"id\":".utf8))
        try handle.close()
        _ = try await PowerHistoryStore(url: url).record(snapshot(200))
        let reloaded = try await PowerHistoryStore(url: url).entries()
        XCTAssertEqual(reloaded.map { $0.date.timeIntervalSince1970 }, [100, 200])
    }
    func testRecordIntoAnEmptyFileAddsNoBlankLine() async throws {
        let url = url()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        _ = try await PowerHistoryStore(url: url).record(snapshot(100))
        let data = try Data(contentsOf: url)
        XCTAssertNotEqual(data.first, UInt8(ascii: "\n"))
        let reloaded = try await PowerHistoryStore(url: url).entries()
        XCTAssertEqual(reloaded.count, 1)
    }
    func testRecordAfterACompleteLastLineAddsNoBlankLine() async throws {
        let url = url()
        _ = try await PowerHistoryStore(url: url).record(snapshot(100))
        _ = try await PowerHistoryStore(url: url).record(snapshot(200))
        let data = try Data(contentsOf: url)
        XCTAssertEqual(data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).count, 3)
        XCTAssertEqual(data.last, UInt8(ascii: "\n"))
    }
    func testBoundedHistoryReloadsAcrossInstances() async throws {
        let url = url()
        let store = PowerHistoryStore(url: url, maximumEntries: 2)
        for second in [100.0, 200.0, 300.0] { _ = try await store.record(snapshot(second)) }
        let reloaded = try await PowerHistoryStore(url: url, maximumEntries: 2).entries()
        XCTAssertEqual(reloaded.map { $0.date.timeIntervalSince1970 }, [200, 300])
    }
    func testCompactionKeepsTheNewestEntriesAcrossReloads() async throws {
        let url = url()
        let store = PowerHistoryStore(url: url, maximumEntries: 4)
        // A bound of 4 allows 64 extra lines before the file is rewritten.
        for second in stride(from: 100.0, through: 7_000.0, by: 100) { _ = try await store.record(snapshot(second)) }
        let lines = try Data(contentsOf: url).split(separator: UInt8(ascii: "\n")).count
        XCTAssertLessThanOrEqual(lines, 4 + 64)
        let reloaded = try await PowerHistoryStore(url: url, maximumEntries: 4).entries()
        XCTAssertEqual(reloaded.map { $0.date.timeIntervalSince1970 }, [6_700, 6_800, 6_900, 7_000])
        let current = try await store.entries()
        XCTAssertEqual(current.map(\.date), reloaded.map(\.date))
        // The interval check survives a reload: the next sample a minute after the last one is kept.
        let next = PowerHistoryStore(url: url, maximumEntries: 4)
        let tooSoon = try await next.record(snapshot(7_030))
        XCTAssertNil(tooSoon)
        let kept = try await next.record(snapshot(7_060))
        XCTAssertNotNil(kept)
    }
    func testCorruptHistoryIsPreservedAndRecordingRecovers() async throws {
        let url = url()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = Data("invalid history".utf8)
        try original.write(to: url)
        let store = PowerHistoryStore(url: url)
        let recorded = try await store.record(snapshot(100))
        XCTAssertEqual(recorded?.date, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(try Data(contentsOf: store.corruptBackupURL), original)
        let reloaded = try await PowerHistoryStore(url: url).entries()
        XCTAssertEqual(reloaded.count, 1)
    }
    func testLegacyDocumentMigratesAndTornLineIsSkipped() async throws {
        let url = url()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacyStore = PowerHistoryStore(url: url)
        _ = try await legacyStore.record(snapshot(100))
        let entry = try await legacyStore.entries()[0]
        let legacy = try JSONSerialization.data(withJSONObject: [
            "version": 1, "entries": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry))]])
        try legacy.write(to: url)
        let migrated = PowerHistoryStore(url: url)
        _ = try await migrated.record(snapshot(200))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"torn".utf8))
        try handle.close()
        let reloaded = try await PowerHistoryStore(url: url).entries()
        XCTAssertEqual(reloaded.map { $0.date.timeIntervalSince1970 }, [100, 200])
    }
}
