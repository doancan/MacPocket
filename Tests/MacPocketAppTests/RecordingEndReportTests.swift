import AppKit
import MacPocketScreenshot
import MacPocketUI
import XCTest
@testable import MacPocketApp

final class RecordingEndReportTests: XCTestCase {
    private let video = URL(fileURLWithPath: "/tmp/Recording.mov")

    func testAFailureIsOneNoticeWithEverythingThatIsKnown() throws {
        let report = RecordingEndReport(outcome: .failed("Disk full."), file: video, notes: ["It is elsewhere."], pageInFront: false)
        let message = try XCTUnwrap(report.message)
        XCTAssertTrue(message.contains("Disk full. It is elsewhere."), message)
        XCTAssertEqual(report.notice, .failure(message, file: video))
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
            XCTAssertEqual(notice.file, file)
        }
    }

    /// The recorded window closed, or macOS stopped the recording: that is what the person needs to hear.
    func testASavedRecordingWithANoteTellsTheNoteOnce() throws {
        let away = RecordingEndReport(outcome: .saved(stopReason: "Display removed"), file: video, notes: ["The window closed."], pageInFront: false)
        XCTAssertEqual(away.message, "The window closed.")
        XCTAssertEqual(away.notice?.text, "The window closed.")
        XCTAssertEqual(away.notice?.file, video)
        let onPage = RecordingEndReport(outcome: .saved(stopReason: "Display removed"), file: video, notes: ["The window closed."], pageInFront: true)
        XCTAssertEqual(onPage.message, "The window closed.")
        XCTAssertTrue(try XCTUnwrap(onPage.notice).text.contains(video.lastPathComponent))
    }

    func testWithoutAFileThereIsNothingToShowInFinder() {
        XCTAssertNil(RecordingEndReport(outcome: .failed("Disk full."), file: nil, notes: [], pageInFront: false).notice?.file)
        XCTAssertNil(RecordingEndReport(outcome: .missing, file: nil, notes: [], pageInFront: false).notice?.file)
    }

    @MainActor
    func testANoticeIsLeftOutOfScreenshots() {
        let panel = PocketToast.Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        XCTAssertTrue((panel as NSWindow) is ScreenshotChrome)
    }

    @MainActor
    func testALongNoticeWithAButtonGrowsDownwardsOnly() {
        let action = PocketToast.Action(title: "Show in Finder") {}
        let short = PocketToast.capsuleSize(.init(text: "Deleted", symbol: "trash", action: action))
        let long = PocketToast.capsuleSize(.init(text: String(repeating: "The recorded window closed. ", count: 5), symbol: "trash", action: action))
        XCTAssertEqual(short.height, 48)
        XCTAssertLessThan(short.width, 460)
        XCTAssertLessThanOrEqual(long.width, 460)
        XCTAssertGreaterThan(long.height, short.height)
    }
}
