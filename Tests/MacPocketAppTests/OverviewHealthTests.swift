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

    /// The badge speaks only when something needs the user now; warnings stay in the menu bar's Health item.
    func testWarningsLeaveTheBadgeAtAllGood() {
        XCTAssertEqual(verdict(snapshot(pressure: 2)).tone, .success, "memory pressure warning")
        XCTAssertEqual(verdict(snapshot(load: 17)).tone, .success, "a load just above the core count")
        XCTAssertEqual(verdict(snapshot(freeShare: 0.09)).tone, .success, "a disk 91 % full")
    }

    func testTheDiskFillForecastNeverReachesTheBadge() {
        let report = SystemHealth.evaluate(snapshot(), diskDaysLeft: 0.5)
        XCTAssertTrue(report.issues.contains { $0.kind == .diskFillingSoon && $0.severity == .critical }, "the menu bar still has it")
        XCTAssertEqual(OverviewVerdict.make(report: report).tone, .success)
    }

    func testCriticalMemoryPressureShows() {
        XCTAssertEqual(verdict(snapshot(pressure: 4)).tone, .critical)
    }

    func testAVeryBusyCPUIsCritical() {
        let busy = verdict(snapshot(load: 25))
        XCTAssertEqual(busy.tone, .critical)
        XCTAssertEqual(busy.title, HealthIssue(kind: .cpuBusy, severity: .critical).title)
    }

    func testLittleFreeDiskWarnsAndVeryLittleIsCritical() {
        XCTAssertEqual(verdict(snapshot(freeShare: 0.12)).tone, .success)
        XCTAssertEqual(verdict(snapshot(freeShare: 0.09)).tone, .success, "a warning stays out of the badge")
        XCTAssertEqual(verdict(snapshot(freeShare: 0.04)).tone, .critical)
    }

    func testTheMostSeriousIssueNamesTheBadgeAndOtherCriticalOnesAreCounted() {
        // serious heat (critical) + a very busy CPU (critical) + memory pressure (warning, left out)
        let report = verdict(snapshot(load: 25, pressure: 2, thermal: "serious"))
        XCTAssertEqual(report.tone, .critical)
        XCTAssertTrue(report.title.hasSuffix(" +1"))
        XCTAssertEqual(report.details.count, 2, "the help text lists every critical issue, not the warning")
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
        XCTAssertEqual(SystemHealth.diskLevel(availableBytes: 100, totalBytes: total), .warning, "90 % full is already a warning on the bar")
    }
}
