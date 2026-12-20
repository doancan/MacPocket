import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketUI

/// Bars and rings take their warning colours from `StatusScale` levels, never from how full they are.
@MainActor
final class StatusColorTests: XCTestCase {
    func testAFullBluetoothBatteryKeepsItsGreen() {
        XCTAssertEqual(CapacityBar.color(fraction: 1, tint: .green, level: nil), .green)
        XCTAssertEqual(CapacityBar.color(fraction: 0.96, tint: .green, level: nil), .green)
    }

    func testAFanNearTopSpeedIsNotAWarning() {
        XCTAssertEqual(CapacityBar.color(fraction: 0.9, tint: .blue, level: nil), .blue)
    }

    func testWarningAndCriticalLevelsColourTheBar() {
        XCTAssertEqual(CapacityBar.color(fraction: 0.5, tint: .blue, level: .warning), PocketTone.warning.color)
        XCTAssertEqual(CapacityBar.color(fraction: 0.5, tint: .blue, level: .critical), PocketTone.critical.color)
        XCTAssertEqual(CapacityBar.color(fraction: 0.5, tint: .blue, level: .normal), .blue)
    }

    func testUnknownReadingsAreNeutralNotHealthy() {
        XCTAssertEqual(PocketTone(status: nil), .neutral)
        XCTAssertEqual(PocketTone(status: .normal), .success)
        XCTAssertEqual(MemoryBreakdown.pressureTone(3), .neutral)
        XCTAssertEqual(MemoryBreakdown.pressureTitle(3), StatusScale.memoryPressureTitle(nil))
    }

    /// The Wi-Fi page explains the classes with the same numbers that colour them.
    func testTheWiFiNoteQuotesTheStatusLimits() {
        let note = wifiSignalScaleNote()
        XCTAssertTrue(note.contains("−70"), note)
        XCTAssertTrue(note.contains("−80"), note)
        XCTAssertFalse(note.contains("−65"), note)
        XCTAssertFalse(note.contains("−75"), note)
    }

    /// A nearly full disk says so in words, not only in orange.
    func testDiskLevelsHaveWords() {
        XCTAssertNil(pocketDiskLevelNote(.normal))
        XCTAssertNil(pocketDiskLevelNote(nil))
        XCTAssertNotNil(pocketDiskLevelNote(.warning))
        XCTAssertNotEqual(pocketDiskLevelNote(.warning), pocketDiskLevelNote(.critical))
    }
}
