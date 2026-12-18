@testable import MacPocketCore
import XCTest
@testable import MacPocketApp

/// Readings that sample the system over time (the stress test) take only a current snapshot: one kept while
/// monitoring is paused, or left from long ago, would be recorded as a flat, frozen line.
@MainActor
final class LiveSystemReadingTests: XCTestCase {
    private let taken = Date(timeIntervalSince1970: 1_700_000_000)

    private func model() -> PocketModel {
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        model.refreshSeconds = 2
        model.system = SystemSnapshot(
            capturedAt: taken, hardwareModel: "fixture", logicalCPUCount: 8, cpuUserPercent: 5, cpuSystemPercent: 4,
            cpuIdlePercent: 91, physicalMemoryBytes: 16 << 30, freeMemoryBytes: 8 << 30, wiredMemoryBytes: 1 << 30,
            compressedMemoryBytes: 0, appMemoryBytes: 4 << 30, swapUsedBytes: 0, uptimeSeconds: 100, thermalState: "nominal",
            volumes: [], power: PowerSnapshot(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil,
                                              lowPowerMode: false, minutesRemaining: nil))
        model.lastUpdate = taken
        return model
    }

    func testARecentReadingIsLive() {
        XCTAssertNotNil(model().liveSystem(now: taken.addingTimeInterval(3)))
    }

    func testNothingIsLiveWhileMonitoringIsPaused() {
        let model = model()
        model.paused = true
        XCTAssertNil(model.liveSystem(now: taken.addingTimeInterval(1)))
    }

    func testAReadingOlderThanAFewRefreshesIsNotLive() {
        XCTAssertNil(model().liveSystem(now: taken.addingTimeInterval(7)))
    }
}
