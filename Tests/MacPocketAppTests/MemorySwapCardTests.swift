import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

final class MemorySwapCardTests: XCTestCase {

    // MARK: - Breakdown

    func testMemoryPartsAddUpToPhysicalMemory() {
        let parts = MemoryBreakdown.parts(of: snapshot(physical: 100, wired: 10, compressed: 5, app: 30, cached: 20))
        XCTAssertEqual(parts.map(\.bytes), [30, 10, 5, 20, 35])
        XCTAssertEqual(parts.reduce(0) { $0 + $1.bytes }, 100)
    }

    func testMemoryPartsNeverExceedPhysicalMemory() {
        // Counters read at slightly different moments can add up to more than the physical memory.
        let parts = MemoryBreakdown.parts(of: snapshot(physical: 100, wired: 60, compressed: 30, app: 40, cached: 50))
        XCTAssertEqual(parts.map(\.bytes), [40, 60, 0, 0, 0], "each piece takes what is left")
        XCTAssertEqual(parts.reduce(0) { $0 + $1.bytes }, 100)
    }

    /// Every legend label is a Turkish source key, so Turkish shows Turkish and English has a translation.
    func testMemoryPartTitlesAreTurkishSourceKeys() {
        let parts = MemoryBreakdown.parts(of: snapshot(physical: 100, wired: 10, compressed: 5, app: 30, cached: 20))
        XCTAssertEqual(parts.map(\.title), ["Uygulama belleği", "Kalıcı bellek", "Sıkıştırılmış", "Önbellekteki dosyalar", "Boş"])
    }

    func testWithoutCachedFilesTheRemainderIsOneItem() {
        let parts = MemoryBreakdown.parts(of: snapshot(physical: 100, wired: 10, compressed: 5, app: nil, cached: nil))
        XCTAssertEqual(parts.map(\.bytes), [10, 5, 85])
    }

    func testPressureLevelsMapToTones() {
        XCTAssertEqual(MemoryBreakdown.pressureTone(1), .success)
        XCTAssertEqual(MemoryBreakdown.pressureTone(2), .warning)
        XCTAssertEqual(MemoryBreakdown.pressureTone(4), .critical)
    }


    private func snapshot(physical: UInt64, wired: UInt64, compressed: UInt64, app: UInt64?, cached: UInt64?) -> SystemSnapshot {
        var snapshot = SystemSnapshot(
            capturedAt: Date(timeIntervalSince1970: 0), hardwareModel: "fixture", logicalCPUCount: 8,
            cpuUserPercent: 1, cpuSystemPercent: 1, cpuIdlePercent: 98, physicalMemoryBytes: physical,
            freeMemoryBytes: 0, wiredMemoryBytes: wired, compressedMemoryBytes: compressed,
            appMemoryBytes: app, swapUsedBytes: 0, uptimeSeconds: 1, thermalState: "nominal", volumes: [],
            power: PowerSnapshot(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil,
                                 lowPowerMode: false, minutesRemaining: nil))
        snapshot.cachedFilesBytes = cached
        return snapshot
    }

    func testZeroPhysicalMemoryYieldsNoFreeOrCachedBytes() {
        let parts = MemoryBreakdown.parts(of: snapshot(physical: 0, wired: 5, compressed: 5, app: 5, cached: 5))
        XCTAssertEqual(parts.suffix(2).map(\.bytes), [0, 0])
    }

    func testCountersThatOverflowWhenAddedDoNotInventFreeMemory() {
        // Corrupt counters (wired + compressed wraps past UInt64.max) must still leave nothing for free/cached.
        let parts = MemoryBreakdown.parts(of: snapshot(physical: 100, wired: UInt64.max, compressed: 2, app: nil, cached: 50))
        XCTAssertEqual(parts.suffix(2).map(\.bytes), [0, 0])
        let noCache = MemoryBreakdown.parts(of: snapshot(physical: 100, wired: UInt64.max, compressed: 2, app: UInt64.max, cached: nil))
        XCTAssertEqual(noCache.last?.bytes, 0)
    }

    func testCachedLargerThanTheRemainderIsClampedAndFreeIsZero() {
        let parts = MemoryBreakdown.parts(of: snapshot(physical: 100, wired: 10, compressed: 10, app: 10, cached: UInt64.max))
        XCTAssertEqual(parts.map(\.bytes), [10, 10, 10, 70, 0])
    }

    /// Only 1, 2 and 4 are kernel levels; anything else reads as unknown (neutral, "Bilinmiyor"), never as
    /// healthy or critical, and titles agree with tones.
    func testPressureLevelsOutsideTheKernelValuesAreUnknown() {
        for odd in [0, -1, 3, Int.min, Int.max] {
            XCTAssertEqual(MemoryBreakdown.pressureTone(odd), .neutral, "level \(odd)")
            XCTAssertEqual(MemoryBreakdown.pressureTitle(odd), StatusScale.memoryPressureTitle(nil), "level \(odd)")
        }
        XCTAssertNotEqual(MemoryBreakdown.pressureTitle(1), MemoryBreakdown.pressureTitle(2))
        XCTAssertNotEqual(MemoryBreakdown.pressureTitle(2), MemoryBreakdown.pressureTitle(4))
    }
}
