import Observation
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The status item controller redraws every item when the event log changes, so a sample that brings no new event
/// must leave the log untouched: otherwise each sample redraws the menu bar twice.
@MainActor
final class MenuBarInsightsObservationTests: XCTestCase {
    private func snapshot(at seconds: TimeInterval, thermal: String = "nominal") -> SystemSnapshot {
        SystemSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000 + seconds), hardwareModel: "fixture", logicalCPUCount: 8,
            cpuUserPercent: 5, cpuSystemPercent: 4, cpuIdlePercent: 91, physicalMemoryBytes: 16 << 30,
            freeMemoryBytes: 8 << 30, wiredMemoryBytes: 2 << 30, compressedMemoryBytes: 0, appMemoryBytes: 4 << 30,
            swapUsedBytes: 0, uptimeSeconds: 100, thermalState: thermal, volumes: [],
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
