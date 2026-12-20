import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

@MainActor final class ClipboardPauseServiceTests: XCTestCase {
    private func fixture() -> (ClipboardService, NSPasteboard) {
        let suite = "MacPocket.ClipboardPause." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock {
            await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() }
            try? FileManager.default.removeItem(at: directory)
        }
        let service = ClipboardService(host: .idle, defaults: defaults, archive: ClipboardArchive(directory: directory), pasteboard: board)
        service.runWithoutSystemHooksForTesting()
        return (service, board)
    }

    private func copy(_ text: String, on board: NSPasteboard, into service: ClipboardService) {
        board.clearContents()
        board.setString(text, forType: .string)
        service.poll()
    }

    func testWhilePausedNothingIsRecordedAndResumingRecordsTheNextCopy() {
        let (service, board) = fixture()
        service.pauseHistory(.lasting(.seconds(900), from: Date()))
        copy("secret from an unlisted app", on: board, into: service)
        copy("another", on: board, into: service)
        XCTAssertTrue(service.history.items.isEmpty)
        XCTAssertNotNil(service.pause)

        service.resumeHistory()
        copy("after", on: board, into: service)
        XCTAssertEqual(service.history.items.map(\.content), [.text("after")])
        XCTAssertEqual(service.moduleDiagnosticResources["pauseTimer"], 0)
    }

    func testAPauseUntilTheNextCopyLeavesOutOnlyThatCopy() {
        let (service, board) = fixture()
        service.pauseHistory(.untilNextCopy)
        copy("left out", on: board, into: service)
        XCTAssertNil(service.pause)
        copy("kept", on: board, into: service)
        XCTAssertEqual(service.history.items.map(\.content), [.text("kept")])
    }

    func testAPauseThatHasRunOutRecordsTheCopyAndEnds() {
        let (service, board) = fixture()
        service.pauseHistory(.until(Date().addingTimeInterval(-1)))
        copy("recorded", on: board, into: service)
        XCTAssertNil(service.pause)
        XCTAssertEqual(service.history.items.map(\.content), [.text("recorded")])
    }

    func testTheTimedPauseEndsOnItsOwn() async throws {
        let (service, _) = fixture()
        service.pauseHistory(.until(Date().addingTimeInterval(0.2)))
        XCTAssertEqual(service.moduleDiagnosticResources["pauseTimer"], 1)
        for _ in 0..<100 where service.pause != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(service.pause)
    }

    func testTurningHistoryOffEndsThePause() {
        let (service, _) = fixture()
        service.pauseHistory(.untilNextCopy)
        service.settings.enabled = false
        XCTAssertNil(service.pause)
    }
}
