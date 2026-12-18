import MacPocketBenchmark
import XCTest
@testable import MacPocketApp

/// Loading the benchmark history: a failed read is tried again on the next visit and says it couldn't read,
/// not that it couldn't save.
@MainActor
final class BenchmarkHistoryLoadingTests: XCTestCase {
    func testAFailedLoadIsTriedAgainOnTheNextVisit() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "benchmark-loading-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        // A folder where the file should be: reading it fails.
        let url = folder.appending(path: "benchmark-history.json")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let benchmark = BenchmarkModel(store: BenchmarkHistoryStore(url: url))

        await benchmark.loadHistoryIfNeeded()
        XCTAssertEqual(benchmark.historyProblem?.operation, .load)
        XCTAssertFalse(benchmark.isLoadingHistory)

        try FileManager.default.removeItem(at: url)
        try JSONSerialization.data(withJSONObject: []).write(to: url)
        await benchmark.loadHistoryIfNeeded()
        XCTAssertNil(benchmark.historyProblem, "the second visit reads the history")
    }
}
