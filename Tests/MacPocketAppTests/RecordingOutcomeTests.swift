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

    func testAGIFIsMadeOnlyFromACompleteRecordingWhenTheMacIsNotQuitting() {
        XCTAssertEqual(GIFRecordingStep(outcome: .saved(stopReason: nil), quitting: false), .makeGIF)
        XCTAssertEqual(GIFRecordingStep(outcome: .saved(stopReason: "Display removed"), quitting: false), .makeGIF)
        // Logging out leaves no time for a GIF; the recording is kept as a video instead of being lost.
        XCTAssertEqual(GIFRecordingStep(outcome: .saved(stopReason: nil), quitting: true), .keepVideo)
        XCTAssertEqual(GIFRecordingStep(outcome: .mayBeIncomplete, quitting: false), .keepVideo)
        XCTAssertEqual(GIFRecordingStep(outcome: .failed("Disk full"), quitting: false), .keepVideo)
        XCTAssertEqual(GIFRecordingStep(outcome: .missing, quitting: false), .nothingToKeep)
    }
}
