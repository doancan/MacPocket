import MacPocketBenchmark
import SwiftUI
import XCTest
@testable import MacPocketApp

/// Writes images of Stres Testi with earlier runs kept from a scratch history, in both appearances. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class StressHistoryRenderTests: XCTestCase {
    func testEarlierRunsRender() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let folder = FileManager.default.temporaryDirectory.appending(path: "stress-render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let stressStore = StressHistoryStore(url: folder.appending(path: "stress-history.json"))
        let plan = StressTestPlan(cpu: true, gpu: true, memory: true, durationSeconds: 300, memoryBytes: 0, cpuThreads: 1)
        for (index, reason) in [StressStopReason.completed, .thermalCritical, .stoppedByUser].enumerated() {
            let samples = (1...(60 * (index + 1))).map { second in
                StressSample(elapsed: Double(second), cpuRate: second % 20 < 10 ? 100 : 93, gpuTeraflops: 12, memoryGigabytesPerSecond: 90,
                             memoryErrors: 0)
            }
            try await stressStore.add(StressRecord(date: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 3_600),
                                                   summary: StressSummary(samples: samples, reason: reason), plan: plan, peakCelsius: 88))
        }
        let benchmark = BenchmarkModel(store: BenchmarkHistoryStore(url: folder.appending(path: "benchmark-history.json")),
                                       stressStore: stressStore)
        await benchmark.loadHistoryIfNeeded()
        XCTAssertEqual(benchmark.stressHistory.count, 3)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        try PageRenderHarness.render(StressTestSection(model: model, benchmark: benchmark).padding(), name: "stress-history", into: directory,
                                     variants: [.init(name: "light", width: 900, height: 1_100, dark: false),
                                                .init(name: "dark", width: 900, height: 1_100, dark: true)])
    }
}
