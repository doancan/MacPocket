import XCTest
@testable import MacPocketApp

final class RecordingOutcomeTests: XCTestCase {
    func testWaitRunningOutIsNotReportedAsSavedEvenWhenTheFileExists() {
        XCTAssertEqual(RecordingOutcome(failure: nil, fileExists: true, writerConfirmed: false, stopReason: nil), .mayBeIncomplete)
        XCTAssertEqual(RecordingOutcome(failure: nil, fileExists: true, writerConfirmed: false, stopReason: "Stopped"), .mayBeIncomplete)
    }

    func testConfirmedFileIsSavedWithTheSystemStopReason() {
        XCTAssertEqual(RecordingOutcome(failure: nil, fileExists: true, writerConfirmed: true, stopReason: nil), .saved(stopReason: nil))
        XCTAssertEqual(RecordingOutcome(failure: nil, fileExists: true, writerConfirmed: true, stopReason: "Display removed"),
                       .saved(stopReason: "Display removed"))
    }

    func testFailureAndMissingFileWin() {
        XCTAssertEqual(RecordingOutcome(failure: "Disk full", fileExists: true, writerConfirmed: true, stopReason: nil), .failed("Disk full"))
        XCTAssertEqual(RecordingOutcome(failure: nil, fileExists: false, writerConfirmed: false, stopReason: nil), .missing)
        XCTAssertEqual(RecordingOutcome(failure: nil, fileExists: false, writerConfirmed: true, stopReason: nil), .missing)
    }
}
