import MacPocketCore
import Foundation

/// MacPocket's own score, layered on the standard units. Every test is scored against the same test on one
/// reference Mac (= 1000); a group's score is the geometric mean of its tests. Twice as fast as the
/// reference is 2000. Scores are tied to `BenchmarkSuite.version`: a new version re-measures the reference.
///
/// The overall score covers the Mac itself — CPU single- and multi-core, GPU and memory. Disk is scored on
/// its own: it depends on which volume and file size were chosen, and an external drive would otherwise
/// pull down the Mac's number.
public struct BenchmarkScores: Equatable, Sendable {
    public let groups: [BenchmarkScoreGroup: Int]
    /// Only when every group in `BenchmarkScoring.overallGroups` was measured.
    public let overall: Int?
}

public enum BenchmarkScoring {
    public static let referenceScore = 1_000.0
    /// The Mac the reference values below were measured on, with `BenchmarkSuite.version` 1.
    public static let referenceDevice = "Mac Studio (Apple M1 Max, 10-core CPU, 24-core GPU, 32 GB)"

    /// Medians of three or more release-build runs on `referenceDevice`, on power, nominal thermal state, with
    /// cool-down between runs. Disk values are its internal 512 GB SSD with the default 1 GiB file.
    static let references: [BenchmarkTestID: Double] = [
        .coreMarkSingle: 31_460, .coreMarkMulti: 222_750,
        .compressionSingle: 112.4, .compressionMulti: 833,
        .hashSingle: 2_406, .hashMulti: 17_780,
        .gpuFP32: 7.70, .gpuFP16: 7.77, .gpuBandwidth: 373.5, .gpuMatrix: 6.19,
        .memoryCopy: 166.2, .memoryScale: 139.1, .memoryAdd: 147.2, .memoryTriad: 148.0, .memoryTriadSingle: 82.1,
        .memoryLatency: 127.0,
        .diskSequentialQ8Read: 5_436, .diskSequentialQ8Write: 4_787, .diskSequentialQ1Read: 3_426, .diskSequentialQ1Write: 4_748,
        .diskRandomQ32Read: 652, .diskRandomQ32Write: 170.5, .diskRandomQ1Read: 58.8, .diskRandomQ1Write: 38.6,
    ]

    /// The reference Mac's value for a test, in the test's unit; for explaining a score, not for scoring.
    public static func reference(for test: BenchmarkTestID) -> Double? { references[test] }

    /// One test's score; nil for a test without a reference or an invalid value.
    public static func score(_ measurement: BenchmarkMeasurement) -> Double? {
        guard let reference = references[measurement.test], reference > 0,
              measurement.value.isFinite, measurement.value > 0 else { return nil }
        let ratio = measurement.test.higherIsBetter ? measurement.value / reference : reference / measurement.value
        return ratio * referenceScore
    }

    public static let overallGroups: [BenchmarkScoreGroup] = [.cpuSingle, .cpuMulti, .gpu, .memory]

    public static func scores(for measurements: [BenchmarkMeasurement]) -> BenchmarkScores {
        var groups: [BenchmarkScoreGroup: Int] = [:]
        for group in BenchmarkScoreGroup.allCases {
            let values = measurements.filter { $0.test.scoreGroup == group }.compactMap(score)
            if let mean = BenchmarkStatistics.geometricMean(values) { groups[group] = Int(mean.rounded()) }
        }
        let overallValues = overallGroups.compactMap { groups[$0] }
        let overall = overallValues.count == overallGroups.count
            ? BenchmarkStatistics.geometricMean(overallValues.map(Double.init)).map { Int($0.rounded()) } : nil
        return BenchmarkScores(groups: groups, overall: overall)
    }

    /// Disk is scored only with the default test file: smaller files land in drive caches and score higher.
    public static func scores(for result: BenchmarkResult) -> BenchmarkScores {
        let comparableDisk = result.diskTarget.map { $0.fileSizeBytes == DiskBenchmark.defaultFileSize } ?? true
        return scores(for: comparableDisk ? result.measurements : result.measurements.filter { $0.test.category != .disk })
    }

    /// Relative change from `baseline` to `value` for a test, signed so that positive is always better.
    public static func improvement(_ test: BenchmarkTestID, value: Double, baseline: Double) -> Double? {
        guard baseline > 0, value > 0, value.isFinite, baseline.isFinite else { return nil }
        return test.higherIsBetter ? value / baseline - 1 : baseline / value - 1
    }
}
