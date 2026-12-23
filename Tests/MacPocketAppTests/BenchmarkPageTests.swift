@testable import MacPocketBenchmark
import XCTest
@testable import MacPocketApp
import MacPocketCore

@MainActor
final class BenchmarkPageTests: XCTestCase {
    private func result(_ seconds: TimeInterval, _ measurements: [BenchmarkMeasurement]) -> BenchmarkResult {
        BenchmarkResult(date: Date(timeIntervalSince1970: 1_800_000_000 + seconds), suiteVersion: BenchmarkSuite.version,
                        device: BenchmarkDevice(modelIdentifier: "Mac14,6", chip: "Apple M1 Max", performanceCores: 8, efficiencyCores: 2,
                                                gpuName: "Apple M1 Max", gpuCores: 24, memoryBytes: 32 << 30, systemVersion: "27.2.0"),
                        conditions: BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal", lowPowerMode: false,
                                                        powerSource: .adapter),
                        measurements: measurements, diskTarget: nil, durationSeconds: 60)
    }

    func testBarsKeepTheReferenceMidwayUntilAGroupPassesTwiceIt() {
        XCTAssertEqual(ScoreBar.scale(for: BenchmarkScores(groups: [.gpu: 950], overall: nil)), 2_000)
        XCTAssertEqual(ScoreBar.scale(for: BenchmarkScores(groups: [.gpu: 2_000], overall: nil)), 2_000)
        XCTAssertEqual(ScoreBar.scale(for: BenchmarkScores(groups: [.gpu: 2_001, .memory: 900], overall: nil)), 2_500)
        XCTAssertEqual(ScoreBar.scale(for: BenchmarkScores(groups: [:], overall: nil)), 2_000)
    }

    /// Three GPU-only runs seconds apart (as in a real history) must not read the same in the "Karşılaştır" menu.
    func testComparisonRowsTellRunsOfTheSameMinuteApart() {
        let runs = [result(1, [BenchmarkMeasurement(test: .gpuFP32, value: 6.5)]),
                    result(5, [BenchmarkMeasurement(test: .gpuFP32, value: 6.6)]),
                    result(400, [BenchmarkMeasurement(test: .gpuFP32, value: 6.7)])]
        let titles = runs.map { BaselineChoice.title($0, among: runs) }
        XCTAssertEqual(Set(titles).count, 3, "\(titles)")
        XCTAssertTrue(titles[0].contains(BenchmarkScoreGroup.gpu.title), "a partial run names what it measured")
        XCTAssertEqual(titles[2], runs[2].date.dayAndTime(date: .abbreviated, time: .shortened) + " · " + BenchmarkScoreGroup.gpu.title + " "
                       + BenchmarkFormat.score(BenchmarkScoring.scores(for: runs[2]).groups[.gpu]), "a run alone in its minute shows no seconds")
    }

    func testChangeIsSpokenAsBetterOrWorse() {
        XCTAssertTrue(ChangeBadge.spoken(0.025).hasSuffix(String(localized: "daha iyi")))
        XCTAssertTrue(ChangeBadge.spoken(-0.05).hasSuffix(String(localized: "daha kötü")))
        XCTAssertTrue(ChangeBadge.spoken(0.004).hasSuffix(String(localized: "belirgin fark yok")))
    }
}
