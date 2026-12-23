import XCTest
@testable import MacPocketApp

final class RecordingEndReportTests: XCTestCase {
    private let video = URL(fileURLWithPath: "/tmp/Recording.mov")

    func testAFailureIsOneNoticeWithEverythingThatIsKnown() throws {
        let report = RecordingEndReport(outcome: .failed("Disk full."), file: video, notes: ["It is elsewhere."], pageInFront: false)
        let message = try XCTUnwrap(report.message)
        XCTAssertTrue(message.contains("Disk full. It is elsewhere."), message)
        XCTAssertEqual(report.notice, .failure(message))
    }

    func testTheOpenPageShowsAProblemByItself() {
        for outcome in [RecordingOutcome.failed("Disk full."), .missing] {
            let report = RecordingEndReport(outcome: outcome, file: nil, notes: [], pageInFront: true)
            XCTAssertNotNil(report.message)
            XCTAssertNil(report.notice)
        }
    }

    func testASavedRecordingNamesItsFile() throws {
        for file in [video, URL(fileURLWithPath: "/tmp/Recording.gif")] {
            let report = RecordingEndReport(outcome: .saved(stopReason: nil), file: file, notes: [], pageInFront: false)
            XCTAssertNil(report.message)
            let notice = try XCTUnwrap(report.notice)
            XCTAssertTrue(notice.text.contains(file.lastPathComponent), notice.text)
        }
    }

    /// The recorded window closed, or macOS stopped the recording: that is what the person needs to hear.
    func testASavedRecordingWithANoteTellsTheNoteOnce() throws {
        let away = RecordingEndReport(outcome: .saved(stopReason: "Display removed"), file: video, notes: ["The window closed."], pageInFront: false)
        XCTAssertEqual(away.message, "The window closed.")
        XCTAssertEqual(away.notice?.text, "The window closed.")
        let onPage = RecordingEndReport(outcome: .saved(stopReason: "Display removed"), file: video, notes: ["The window closed."], pageInFront: true)
        XCTAssertEqual(onPage.message, "The window closed.")
        XCTAssertTrue(try XCTUnwrap(onPage.notice).text.contains(video.lastPathComponent))
    }
}
