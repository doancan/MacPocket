import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The Overview badge must say what the menu bar's Health item says: one report, one verdict. It used to run its
/// own checks (memory used above 90 %, a single CPU tick above 85 %, thermal only when serious), so a Mac with
/// 88 % of its disk used, or a load of 17 on 16 cores, was "iyi durumda" here and a warning there.
final class OverviewHealthTests: XCTestCase {
    private func snapshot(load: Double = 1, pressure: Int = 1, thermal: String = "nominal", freeShare: Double = 0.4,
                          usedMemoryShare: Double = 0.5) -> SystemSnapshot {
        let total: Int64 = 1_000 << 30
        let physical: UInt64 = 64 << 30
        var snapshot = SystemSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000), hardwareModel: "fixture", logicalCPUCount: 16,
            cpuUserPercent: 5, cpuSystemPercent: 4, cpuIdlePercent: 91, physicalMemoryBytes: physical,
            freeMemoryBytes: 8 << 30, wiredMemoryBytes: 4 << 30, compressedMemoryBytes: 1 << 30,
            appMemoryBytes: UInt64(Double(physical) * usedMemoryShare), swapUsedBytes: 0, uptimeSeconds: 100, thermalState: thermal,
            volumes: [VolumeSnapshot(name: "Macintosh HD", path: "/", totalBytes: total, availableBytes: Int64(Double(total) * freeShare))],
            power: PowerSnapshot(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil,
                                 lowPowerMode: false, minutesRemaining: nil))
        snapshot.loadAverages = [load, load, load]
        snapshot.memoryPressureLevel = pressure
        return snapshot
    }

    private func verdict(_ snapshot: SystemSnapshot?) -> OverviewVerdict {
        OverviewVerdict.make(report: snapshot.map { SystemHealth.evaluate($0) })
    }

    func testNoReadingYetIsNotAClaimOfGoodHealth() {
        XCTAssertEqual(verdict(nil).tone, .neutral)
    }

    func testAHealthyMacIsGood() {
        let good = verdict(snapshot())
        XCTAssertEqual(good.tone, .success)
        XCTAssertTrue(good.details.isEmpty)
    }

    func testHighUsedMemoryWithoutPressureIsNormalOnMacOS() {
        XCTAssertEqual(verdict(snapshot(pressure: 1, usedMemoryShare: 0.95)).tone, .success, "macOS fills memory with cache on purpose")
    }

    func testRealMemoryPressureWarns() {
        XCTAssertEqual(verdict(snapshot(pressure: 2)).tone, .warning)
    }

    func testALoadAboveTheCoreCountWarnsLikeTheMenuBar() {
        let busy = verdict(snapshot(load: 17))
        XCTAssertEqual(busy.tone, .warning)
        XCTAssertEqual(busy.title, HealthIssue(kind: .cpuBusy, severity: .warning).title)
    }

    func testLittleFreeDiskWarnsAndVeryLittleIsCritical() {
        XCTAssertEqual(verdict(snapshot(freeShare: 0.12)).tone, .success)
        XCTAssertEqual(verdict(snapshot(freeShare: 0.09)).tone, .warning)
        XCTAssertEqual(verdict(snapshot(freeShare: 0.04)).tone, .critical)
    }

    func testTheMostSeriousIssueNamesTheBadgeAndTheRestAreCounted() {
        // serious heat (critical) + a busy CPU (warning)
        let report = verdict(snapshot(load: 17, thermal: "serious"))
        XCTAssertEqual(report.tone, .critical)
        XCTAssertEqual(report.title, HealthIssue(kind: .thermal, severity: .critical).title + " +1")
        XCTAssertEqual(report.details.count, 2, "the help text lists every issue")
    }

    // MARK: Bars

    func testBarsAreTheirOwnColourUnlessALevelIsGiven() {
        XCTAssertEqual(pocketStatusColor(nil, tint: .green), .green, "a charged battery or a fan near its top speed is not a warning")
        XCTAssertEqual(pocketStatusColor(.normal, tint: .green), .green)
    }

    /// The Overview's disk bar takes the health verdict's own level, so the two can't disagree.
    func testTheDiskBarUsesTheHealthVerdictsLevel() {
        let total: Int64 = 1_000
        XCTAssertEqual(SystemHealth.diskLevel(availableBytes: 101, totalBytes: total), .normal)
        XCTAssertEqual(SystemHealth.diskLevel(availableBytes: 100, totalBytes: total), .warning)
        XCTAssertEqual(SystemHealth.diskLevel(availableBytes: 50, totalBytes: total), .critical)
        XCTAssertEqual(verdict(snapshot(freeShare: 0.10)).tone, .warning, "90 % full is already a warning")
    }
}
