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
        XCTAssertTrue(text.contains(BenchmarkFormat.conditionNotes(battery).joined(separator: ", ")))
        XCTAssertEqual(BenchmarkFormat.conditionNotes(battery), [String(localized: "pille ölçüldü")])
    }

    /// The note names each condition that was present, not a generic list of what might have been.
    func testConditionNotesNameOnlyWhatHappened() {
        let squeezedAndHot = BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "serious", lowPowerMode: true,
                                                 powerSource: .adapter, memoryPressureLevel: 4)
        XCTAssertEqual(BenchmarkFormat.conditionNotes(squeezedAndHot).count, 3)
        let calm = BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal", lowPowerMode: false, powerSource: .adapter)
        XCTAssertTrue(BenchmarkFormat.conditionNotes(calm).isEmpty)
    }

    func testCompletionNoticeNamesTheScoreAndTheConditions() {
        let measurements = [BenchmarkMeasurement(test: .gpuFP32, value: 7.70)]
        let calm = BenchmarkFormat.completionNotice(for: result(measurements: measurements))
        XCTAssertTrue(calm.body.contains(BenchmarkScoreGroup.gpu.title), "without an overall score the measured groups are named")
        XCTAssertFalse(calm.body.contains("\n"))
        let battery = BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal", lowPowerMode: false, powerSource: .battery)
        XCTAssertTrue(BenchmarkFormat.completionNotice(for: result(measurements: measurements, conditions: battery)).body
            .contains(String(localized: "pille ölçüldü")))
    }

    func testStressNoticeSaysHowItEndedAndTheLowestStability() {
        let samples = (1...40).map { second in StressSample(elapsed: Double(second), cpuRate: second > 30 ? 80 : 100, gpuTeraflops: nil, memoryGigabytesPerSecond: nil, memoryErrors: 0) }
        let summary = StressSummary(samples: samples, reason: .thermalCritical)
        let text = BenchmarkFormat.stressNotice(summary, plan: StressTestPlan(cpu: true, gpu: false, memory: false, durationSeconds: 60, memoryBytes: 0))
        XCTAssertTrue(text.hasPrefix(String(localized: "Kritik ısı: \(BenchmarkFormat.spokenDuration(40)) sonra durdu")))
        XCTAssertTrue(text.contains("%"), "names the stability")
    }

    func testTheCopiedStressReportNamesWhatRanHowItEndedAndTheHottestReading() {
        let samples = (1...40).map { second in StressSample(elapsed: Double(second), cpuRate: 100, gpuTeraflops: nil, memoryGigabytesPerSecond: 50, memoryErrors: 3) }
        let record = StressRecord(date: Date(timeIntervalSince1970: 1_800_000_000), summary: StressSummary(samples: samples, reason: .completed),
                                  plan: StressTestPlan(cpu: true, gpu: false, memory: true, durationSeconds: 60, memoryBytes: 0, cpuThreads: 1),
                                  peakCelsius: 91.6)
        let lines = BenchmarkFormat.stressReport(record).components(separatedBy: "\n")
        XCTAssertEqual(lines[1], BenchmarkFormat.stressNotice(record))
        XCTAssertTrue(lines[1].hasPrefix(String(localized: "Tamamlandı · \(BenchmarkFormat.spokenDuration(40))")))
        XCTAssertTrue(lines.contains { $0.hasPrefix(String(localized: "\(BenchmarkCategory.cpu.title) kararlılığı: \("")")) })
        XCTAssertFalse(lines.contains { $0.hasPrefix(BenchmarkCategory.gpu.title) }, "the GPU did not run")
        XCTAssertTrue(lines.contains(String(localized: "Hatalı okuma: \(3)")))
        XCTAssertEqual(lines.last, String(localized: "En sıcak sensör: \(MenuBarFormatter.number(91.6, fractionDigits: 0)) °C"))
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

    func testEstimatesRoundUpToWholeMinutes() {
        XCTAssertEqual(BenchmarkFormat.spokenDuration(134, estimate: true), BenchmarkFormat.spokenDuration(180))
        XCTAssertEqual(BenchmarkFormat.spokenDuration(45, estimate: true), BenchmarkFormat.spokenDuration(45))
        XCTAssertNotEqual(BenchmarkFormat.spokenDuration(134), BenchmarkFormat.spokenDuration(180))
    }

    /// A link slower than the drive is a fact about the enclosure or port, not a fault: the badge informs in a
    /// neutral tone instead of a warning triangle.
    func testABottleneckIsInformationNotAWarning() throws {
        let gen3 = DiskConnection.PCIeLink(generation: 3, lanes: 4), gen4 = DiskConnection.PCIeLink(generation: 4, lanes: 4)
        let held = DiskConnection(bus: .pcie, isExternal: true, deviceMaximumLink: gen4, negotiatedLink: gen3, slotMaximumLink: gen3,
                                  thunderbolt: .thunderbolt3)
        let badge = try XCTUnwrap(held.badges(measuredSequentialRead: nil).first { $0.text.contains(gen3.label) })
        XCTAssertNotEqual(badge.symbol, "exclamationmark.triangle.fill")
        XCTAssertNotEqual(badge.tint, .orange)
    }

    /// When the negotiated link is the bottleneck, the bottleneck badge already names it.
    func testConnectionBadgesDoNotRepeatTheLimitingLink() {
        let gen3 = DiskConnection.PCIeLink(generation: 3, lanes: 4)
        let held = DiskConnection(bus: .pcie, isExternal: true, deviceMaximumLink: .init(generation: 4, lanes: 4),
                                  negotiatedLink: gen3, slotMaximumLink: gen3, thunderbolt: .thunderbolt3)
        XCTAssertEqual(held.badges(measuredSequentialRead: 3_150).filter { $0.text.contains(gen3.label) }.count, 1)
        let free = DiskConnection(bus: .pcie, isExternal: false, deviceMaximumLink: gen3, negotiatedLink: gen3)
        XCTAssertTrue(free.badges(measuredSequentialRead: nil).contains { $0.text == gen3.label })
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
