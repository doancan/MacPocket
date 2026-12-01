import MacPocketBenchmark
import XCTest
@testable import MacPocketApp

/// The numbers behind "Nasıl hesaplanır?", "referansa göre %" and "Bu disk ne kaldırır?".
@MainActor
final class BenchmarkExplanationTests: XCTestCase {
    private func result(_ values: [BenchmarkTestID: Double], fileSize: Int64 = DiskBenchmark.defaultFileSize) -> BenchmarkResult {
        BenchmarkResult(date: Date(timeIntervalSince1970: 1_800_000_000), suiteVersion: BenchmarkSuite.version,
                        device: BenchmarkDevice(modelIdentifier: "Mac13,2", chip: "Apple M1 Max", performanceCores: 8, efficiencyCores: 2,
                                                gpuName: "Apple M1 Max", gpuCores: 24, memoryBytes: 32 << 30, systemVersion: "27.2.0"),
                        conditions: BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal",
                                                        lowPowerMode: false, powerSource: .adapter),
                        // In suite order, as a run records them.
                        measurements: BenchmarkTestID.allCases.compactMap { test in values[test].map { BenchmarkMeasurement(test: test, value: $0) } },
                        diskTarget: BenchmarkDiskTarget(volumeName: "Macintosh HD", volumePath: "/", fileSizeBytes: fileSize),
                        durationSeconds: 194)
    }

    /// A full run (values from a real M1 Max run in the development history).
    private let fullRun: [BenchmarkTestID: Double] = [
        .coreMarkSingle: 28_315.401053, .coreMarkMulti: 166_789.420205,
        .compressionSingle: 103.62, .compressionMulti: 572.75, .hashSingle: 2_250.9, .hashMulti: 13_248.8,
        .gpuFP32: 6.623, .gpuFP16: 6.406, .gpuBandwidth: 359.79, .gpuMatrix: 5.711,
        .memoryCopy: 170.6, .memoryScale: 126.86, .memoryAdd: 134.38, .memoryTriad: 139.01, .memoryTriadSingle: 64.98,
        .memoryLatency: 137.68,
        .diskSequentialQ8Read: 5_337.8, .diskSequentialQ8Write: 4_224.9, .diskSequentialQ1Read: 3_268.8, .diskSequentialQ1Write: 4_346.6,
        .diskRandomQ32Read: 612.3, .diskRandomQ32Write: 161.0, .diskRandomQ1Read: 54.05, .diskRandomQ1Write: 33.59,
    ]

    func testTheWorkedExampleMatchesTheScore() throws {
        let run = result(fullRun)
        let scores = BenchmarkScoring.scores(for: run)
        let explanation = ScoreExplanation(result: run)

        // Step 1: CoreMark single ÷ reference → points, worked by hand: 28 315.4 ÷ 31 460 = 0.9000 → 900.
        let example = try XCTUnwrap(explanation.example)
        XCTAssertEqual(example.test, .coreMarkSingle)
        XCTAssertEqual(example.measured, 28_315.401053)
        XCTAssertEqual(example.reference, 31_460)
        XCTAssertEqual(example.ratio, 28_315.401053 / 31_460, accuracy: 1e-12)
        XCTAssertEqual(example.points, 900)
        let scored = try XCTUnwrap(BenchmarkScoring.score(BenchmarkMeasurement(test: .coreMarkSingle, value: 28_315.401053)))
        XCTAssertEqual(example.points, Int(scored.rounded()))

        // Step 2: the group the example belongs to, and its three tests' points.
        let group = try XCTUnwrap(explanation.exampleGroup)
        XCTAssertEqual(group.group, .cpuSingle)
        XCTAssertEqual(group.testPoints.count, 3)
        XCTAssertEqual(group.score, scores.groups[.cpuSingle])
        // The geometric mean of the shown points lands on the group score (rounding can move it by one at most).
        let mean = exp(group.testPoints.map { log(Double($0)) }.reduce(0, +) / Double(group.testPoints.count))
        XCTAssertEqual(mean, Double(group.score), accuracy: 1)

        // Step 3: the four groups, in order, and the overall score.
        XCTAssertEqual(explanation.overallGroups.map(\.group), BenchmarkScoring.overallGroups)
        XCTAssertEqual(explanation.overallGroups.map(\.score), BenchmarkScoring.overallGroups.map { scores.groups[$0] })
        XCTAssertEqual(explanation.overallGroups.map(\.testCount), [3, 3, 4, 6])
        XCTAssertEqual(explanation.overall, scores.overall)
        XCTAssertNotNil(explanation.overall)

        // Disk stands apart, with its own score.
        XCTAssertEqual(explanation.disk?.testCount, 8)
        XCTAssertEqual(explanation.disk?.score, scores.groups[.disk])
    }

    /// A latency example reads reference ÷ measured, like the score.
    func testALatencyExampleIsTurnedAround() throws {
        let explanation = ScoreExplanation(result: result([.memoryLatency: 254]))
        let example = try XCTUnwrap(explanation.example)
        XCTAssertEqual(example.test, .memoryLatency)
        XCTAssertEqual(example.ratio, 0.5, accuracy: 1e-12)
        XCTAssertEqual(example.points, 500)
        XCTAssertNil(explanation.overall)
        XCTAssertEqual(explanation.overallGroups.filter { $0.score == nil }.map(\.group), [.cpuSingle, .cpuMulti, .gpu])
        XCTAssertNil(explanation.disk)
    }

    /// A disk-only run with a small file: nothing to work through, and the disk is said to be unscored.
    func testADiskOnlyRunWithASmallFileHasNoExample() {
        let explanation = ScoreExplanation(result: result([.diskSequentialQ1Read: 3_000, .diskSequentialQ1Write: 2_000], fileSize: 256 << 20))
        XCTAssertNil(explanation.example)
        XCTAssertNil(explanation.exampleGroup)
        XCTAssertNil(explanation.overall)
        XCTAssertEqual(explanation.disk?.testCount, 2)
        XCTAssertNil(explanation.disk?.score)
    }

    func testPercentOfReferenceFollowsTheTestsDirection() throws {
        let faster = BenchmarkMeasurement(test: .gpuFP32, value: 7.70 * 1.2)
        XCTAssertEqual(try XCTUnwrap(faster.percentOfReference(diskFileSize: nil)), 120, accuracy: 1e-9)
        // Half the latency is twice as good; double the latency is half.
        XCTAssertEqual(try XCTUnwrap(BenchmarkMeasurement(test: .memoryLatency, value: 63.5).percentOfReference(diskFileSize: nil)), 200, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(BenchmarkMeasurement(test: .memoryLatency, value: 254).percentOfReference(diskFileSize: nil)), 50, accuracy: 1e-9)
        XCTAssertNil(BenchmarkMeasurement(test: .gpuFP32, value: 0).percentOfReference(diskFileSize: nil))
    }

    /// Disk references were measured with the 1 GiB file; another size has no fair percentage.
    func testDiskPercentOnlyWithTheReferenceFileSize() throws {
        let read = BenchmarkMeasurement(test: .diskSequentialQ1Read, value: 3_426)
        XCTAssertEqual(try XCTUnwrap(read.percentOfReference(diskFileSize: DiskBenchmark.defaultFileSize)), 100, accuracy: 1e-9)
        XCTAssertNil(read.percentOfReference(diskFileSize: 256 << 20))
        XCTAssertNil(read.percentOfReference(diskFileSize: 4 << 30))
    }

    func testEveryNonDiskTestHasAMeaning() {
        for test in BenchmarkTestID.allCases {
            if test.category == .disk { XCTAssertNil(test.meaning) } else { XCTAssertFalse(test.meaning?.isEmpty ?? true, "\(test)") }
        }
    }

    // MARK: Bu disk ne kaldırır?

    /// The ProRes white paper's target rates (Mb/s), divided by 8.
    func testFormatsCarryThePublishedRates() {
        XCTAssertEqual(DiskVideoFit.formats.map(\.megabitsPerSecond), [884, 1_768, 3_771, 7_542, 16_970])
        XCTAssertEqual(DiskVideoFit.formats[0].megabytesPerSecond, 110.5)
        XCTAssertEqual(DiskVideoFit.formats[4].megabytesPerSecond, 2_121.25)
    }

    func testVerdictThresholds() {
        let required = 1_000.0
        XCTAssertEqual(DiskVideoFit.fit(measured: 990, required: required)?.verdict, .insufficient)
        XCTAssertEqual(DiskVideoFit.fit(measured: 1_000, required: required)?.verdict, .borderline)
        XCTAssertEqual(DiskVideoFit.fit(measured: 1_490, required: required)?.verdict, .borderline)
        XCTAssertEqual(DiskVideoFit.fit(measured: 1_500, required: required)?.verdict, .comfortable)
        XCTAssertNil(DiskVideoFit.fit(measured: 0, required: required))
        XCTAssertNil(DiskVideoFit.fit(measured: .nan, required: required))
    }

    /// 1.49× must not read "1.5×" next to "Sınırda", nor 0.99× "1.0×" next to "Yetmez".
    func testShownRatioNeverCrossesAThreshold() {
        XCTAssertEqual(DiskVideoFit.fit(measured: 1_490, required: 1_000)?.shownRatio, 1.4)
        XCTAssertEqual(DiskVideoFit.fit(measured: 999, required: 1_000)?.shownRatio, 0.9)
        XCTAssertEqual(DiskVideoFit.fit(measured: 1_500, required: 1_000)?.shownRatio, 1.5)
    }

    /// The development Mac's internal SSD against 8K ProRes 4444 XQ 60p: 3 268.8 ÷ 2 121.25 = 1.54 → comfortable.
    func testARealDriveAgainstTheHeaviestFormat() throws {
        let heaviest = try XCTUnwrap(DiskVideoFit.formats.last)
        let fit = try XCTUnwrap(DiskVideoFit.fit(measured: 3_268.8, required: heaviest.megabytesPerSecond))
        XCTAssertEqual(fit.verdict, .comfortable)
        XCTAssertEqual(fit.shownRatio, 1.5)
    }
}
