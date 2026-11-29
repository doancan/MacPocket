import MacPocketBenchmark
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

@MainActor
final class BenchmarkPresentationTests: XCTestCase {
    private func result(measurements: [BenchmarkMeasurement], conditions: BenchmarkConditions? = nil) -> BenchmarkResult {
        BenchmarkResult(date: Date(timeIntervalSince1970: 1_800_000_000), suiteVersion: BenchmarkSuite.version,
                        device: BenchmarkDevice(modelIdentifier: "Mac14,6", chip: "Apple M1 Max", performanceCores: 8, efficiencyCores: 2,
                                                gpuName: "Apple M1 Max", gpuCores: 24, memoryBytes: 32 << 30, systemVersion: "27.2.0"),
                        conditions: conditions ?? BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal",
                                                                      lowPowerMode: false, powerSource: .adapter),
                        measurements: measurements,
                        diskTarget: BenchmarkDiskTarget(volumeName: "Macintosh HD", volumePath: "/", fileSizeBytes: 1 << 30),
                        durationSeconds: 170)
    }

    func testSummaryListsDeviceMeasurementsAndTheCoreMarkReportLine() {
        let coreMark = "CoreMark 1.0 : 31436.416209 / Apple LLVM 21.0.0 (clang-2100.4.1.1) -O3 / Heap / 1:PThreads"
        let text = BenchmarkFormat.summary(result(measurements: [
            BenchmarkMeasurement(test: .coreMarkSingle, value: 31_436.4, standardReport: coreMark),
            BenchmarkMeasurement(test: .diskRandomQ1Read, value: 57.2, iops: 13_962),
        ]))
        XCTAssertTrue(text.contains("Apple M1 Max"))
        XCTAssertTrue(text.contains("8P + 2E"))
        XCTAssertTrue(text.contains(coreMark), "the standard result line is quoted verbatim")
        XCTAssertTrue(text.contains("RND4K Q1T1"))
        XCTAssertTrue(text.contains("IOPS"))
        XCTAssertTrue(text.contains("Macintosh HD"))
        XCTAssertFalse(text.contains("Not:"), "normal conditions carry no warning")
    }

    func testSummaryWarnsAboutConditionsThatLowerResults() {
        let battery = BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal", lowPowerMode: false, powerSource: .battery)
        let text = BenchmarkFormat.summary(result(measurements: [BenchmarkMeasurement(test: .gpuFP32, value: 7.8)], conditions: battery))
        XCTAssertTrue(text.contains(String(localized: "Not: Ölçüm koşulları sonuçları düşürmüş olabilir (pil, Düşük Güç Modu veya ısınma).")))
    }

    func testChangeIsSignedAndCompact() {
        XCTAssertTrue(BenchmarkFormat.change(0.042).hasPrefix("+"))
        XCTAssertTrue(BenchmarkFormat.change(-0.25).hasPrefix("−"))
        XCTAssertTrue(BenchmarkFormat.change(-0.25).contains("%"))
    }

    func testDurationFormatting() {
        XCTAssertEqual(BenchmarkFormat.duration(125), "2:05")
        XCTAssertEqual(BenchmarkFormat.duration(3_600), "60:00")
    }

    func testEveryTestAndGroupHasATitle() {
        for test in BenchmarkTestID.allCases {
            XCTAssertFalse(test.title.isEmpty)
            XCTAssertNotEqual(test.title, test.rawValue, "\(test) falls back to its identifier")
            XCTAssertFalse(test.explanation.isEmpty)
        }
        for group in BenchmarkScoreGroup.allCases { XCTAssertFalse(group.title.isEmpty) }
    }

    func testBenchmarkPageIsRememberedAsTheLastVisitedPage() {
        let defaults = temporaryDefaults()
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .benchmark, tool: nil, networkTab: nil).remember(in: defaults)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).page, .benchmark)
    }

    func testBenchmarkPageKeepsTheFirstNinePagesShortcuts() {
        XCTAssertFalse(PocketPage.allCases.prefix(9).contains(.benchmark), "⌘1…⌘9 keep their existing pages")
    }
}
