import XCTest
@testable import MacPocketApp

/// How a display is driven after a detection. Nothing here reaches a real monitor.
@MainActor
final class DisplayDetectionTests: XCTestCase {
    private func detect(_ preference: DisplayBrightnessService.Method = .automatic, channel: Bool = true,
                        brightness: DisplayBrightnessService.Reading? = nil,
                        before: DisplayBrightnessService.Detection? = nil, stored: Double? = nil) -> DisplayBrightnessService.Detection {
        DisplayBrightnessService.detection(preference: preference, hasChannel: channel, brightness: brightness, contrast: nil,
                                           answeredBefore: before, storedLevel: stored)
    }

    func testAMonitorThatMissesOneDetectionIsNotAlsoDimmedInSoftware() {
        let awake = detect(brightness: (40, 80), stored: 0.9)
        XCTAssertEqual(awake.active, .hardware)
        XCTAssertEqual(awake.level, 0.5)
        let waking = detect(before: awake, stored: 0.9)
        XCTAssertEqual(waking, awake)
    }

    func testAMonitorThatNeverAnsweredIsDimmedInSoftware() {
        let silent = detect(stored: 0.4)
        XCTAssertEqual(silent.active, .software)
        XCTAssertEqual(silent.level, 0.4)
        XCTAssertFalse(silent.answered)
    }

    func testAChosenMethodIsKept() {
        let writeOnly = detect(.hardware)
        XCTAssertEqual(writeOnly.active, .hardware)
        XCTAssertEqual(writeOnly.maximums, .init(brightness: 100, contrast: 100))
        XCTAssertEqual(detect(.software).active, .software)
        XCTAssertEqual(detect(.hardware, channel: false).active, .software)
    }

    /// The morning's level was refused while the monitor woke: what it still reports is last night's, not a new day level.
    func testARefusedLevelDoesNotTurnTheNightLevelIntoTheDayLevel() {
        let found = DisplayBrightnessService.detection(preference: .automatic, hasChannel: true, brightness: (30, 100), contrast: nil,
                                                       answeredBefore: nil, unsentLevel: 0.8, storedLevel: 0.8)
        let day = NightModeService.dayLevels(stored: ["monitor": 0.8], levels: [("monitor", found.level)], lastApplied: ["monitor": 0.8], night: 0)
        XCTAssertEqual(day, ["monitor": 0.8])
    }

    func testAMonitorWithoutItsChannelIsDimmedInSoftware() {
        XCTAssertEqual(detect(channel: false, before: detect(brightness: (40, 80))).active, .software)
    }
}
