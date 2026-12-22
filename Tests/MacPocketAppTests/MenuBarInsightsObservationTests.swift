import Observation
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The status item controller redraws every item when the event log changes, so a sample that brings no new event
/// must leave the log untouched: otherwise each sample redraws the menu bar twice.
@MainActor
final class MenuBarInsightsObservationTests: XCTestCase {
    private func snapshot(at seconds: TimeInterval, thermal: String = "nominal", freeBytes: Int64? = nil) -> SystemSnapshot {
        SystemSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000 + seconds), hardwareModel: "fixture", logicalCPUCount: 8,
            cpuUserPercent: 5, cpuSystemPercent: 4, cpuIdlePercent: 91, physicalMemoryBytes: 16 << 30,
            freeMemoryBytes: 8 << 30, wiredMemoryBytes: 2 << 30, compressedMemoryBytes: 0, appMemoryBytes: 4 << 30,
            swapUsedBytes: 0, uptimeSeconds: 100, thermalState: thermal,
            volumes: freeBytes.map { [VolumeSnapshot(name: "Macintosh HD", path: "/", totalBytes: 500 << 30, availableBytes: $0)] } ?? [],
            power: PowerSnapshot(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil,
                                 lowPowerMode: false, minutesRemaining: nil))
    }

    private func makeInsights() throws -> MenuBarInsights {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return MenuBarInsights(directory: directory)
    }

    private func eventsChange(of insights: MenuBarInsights, during work: () -> Void) -> Bool {
        let changed = Flag()
        withObservationTracking { _ = insights.events } onChange: { changed.value = true }
        work()
        return changed.value
    }

    private func diskTrendChanges(of insights: MenuBarInsights, during work: () -> Void) -> Bool {
        let changed = Flag()
        withObservationTracking { _ = (insights.history, insights.diskDaysLeft) } onChange: { changed.value = true }
        work()
        return changed.value
    }

    /// Thirteen half-hourly samples losing 1 GB each: a seven-hour shrinking trend.
    private func recordShrinkingDisk(into insights: MenuBarInsights) {
        for step in 0..<13 { insights.record(snapshot(at: Double(step) * 1_800, freeBytes: (200 - Int64(step)) << 30)) }
    }

    // The menu bar, the Overview and the Health page read the disk trend; a sample with the same free space
    // rewrote it anyway and redrew all of them on every tick.
    func testASampleWithUnchangedFreeSpaceLeavesTheDiskTrendUntouched() throws {
        let insights = try makeInsights()
        recordShrinkingDisk(into: insights)
        let last = 12 * 1_800.0
        XCTAssertNotNil(insights.diskDaysLeft)
        XCTAssertFalse(diskTrendChanges(of: insights) { insights.record(snapshot(at: last + 2, freeBytes: 188 << 30)) })
    }

    func testANewFreeSpaceReadingChangesTheDiskTrend() throws {
        let insights = try makeInsights()
        recordShrinkingDisk(into: insights)
        let before = try XCTUnwrap(insights.diskDaysLeft)
        XCTAssertTrue(diskTrendChanges(of: insights) { insights.record(snapshot(at: 12 * 1_800 + 2, freeBytes: 150 << 30)) })
        XCTAssertNotEqual(insights.diskDaysLeft, before)
    }

    func testTheDiskForecastIsAvailableRightAfterARelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let insights = MenuBarInsights(directory: directory)
        recordShrinkingDisk(into: insights)
        insights.saveBeforeQuitting()
        XCTAssertEqual(MenuBarInsights(directory: directory).diskDaysLeft, insights.diskDaysLeft)
    }

    func testASampleWithoutEventsLeavesTheEventLogUntouched() throws {
        let insights = try makeInsights()
        insights.record(snapshot(at: 0))
        XCTAssertFalse(eventsChange(of: insights) { insights.record(snapshot(at: 1)) })
    }

    func testASampleWithAnEventChangesTheEventLog() throws {
        let insights = try makeInsights()
        insights.record(snapshot(at: 0))
        XCTAssertTrue(eventsChange(of: insights) { insights.record(snapshot(at: 1, thermal: "serious")) })
    }
}

private final class Flag: @unchecked Sendable {
    // Written once from the observation callback, read after the work on the same thread.
    var value = false
}
