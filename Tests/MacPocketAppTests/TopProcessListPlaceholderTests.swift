import XCTest
@testable import MacPocketApp

/// The popover's process list never spins on "measuring" for a sample that pausing has stopped.
final class TopProcessListPlaceholderTests: XCTestCase {
    func testAPausedEmptyListSaysMonitoringIsPaused() {
        for isDisk in [false, true] {
            XCTAssertEqual(TopProcessListPlaceholder.resolve(rowsEmpty: true, isDisk: isDisk, processesEmpty: true, diskMeasured: false, paused: true),
                           .paused)
        }
    }

    func testARunningEmptyListWaitsForTheFirstSample() {
        XCTAssertEqual(TopProcessListPlaceholder.resolve(rowsEmpty: true, isDisk: false, processesEmpty: true, diskMeasured: false, paused: false),
                       .measuring)
    }

    func testAPausedListKeepsTheRowsItHas() {
        XCTAssertEqual(TopProcessListPlaceholder.resolve(rowsEmpty: false, isDisk: false, processesEmpty: false, diskMeasured: false, paused: true),
                       .none)
    }

    func testAMeasuredIdleDiskSaysNothingIsUsingIt() {
        XCTAssertEqual(TopProcessListPlaceholder.resolve(rowsEmpty: true, isDisk: true, processesEmpty: false, diskMeasured: true, paused: false),
                       .noDiskActivity)
    }
}
