import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

@MainActor final class ClipboardServiceCaptureTests: XCTestCase {
    private func fixture(_ configure: (inout ClipboardSettings) -> Void = { _ in }) -> (ClipboardService, NSPasteboard) {
        let suite = "MacPocket.ClipboardCapture." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        configure(&settings)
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

    private func put(_ text: String, on board: NSPasteboard) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// A copy the history does not keep (here: text over the length limit) must survive the timer armed for
    /// the earlier copy; it is in no history, so clearing it would lose it.
    func testClearTimerLeavesNewerContentTheHistoryDidNotKeep() {
        let (service, board) = fixture { $0.clearClipboardAfterMinutes = 1 }
        put("first copy", on: board)
        service.poll()
        XCTAssertEqual(service.history.items.first?.content, .text("first copy"))
        let oversized = String(repeating: "x", count: ClipboardSettings.maximumTextLength + 1)
        put(oversized, on: board)
        service.poll()
        XCTAssertEqual(service.history.items.count, 1, "The oversized text is not kept")

        service.clearExpiredClipboard()

        XCTAssertEqual(board.string(forType: .string)?.count, oversized.count)
    }

    func testClearTimerEmptiesTheClipboardWhenItStillHoldsTheKeptCopy() {
        let (service, board) = fixture { $0.clearClipboardAfterMinutes = 1 }
        put("kept copy", on: board)
        service.poll()

        service.clearExpiredClipboard()

        XCTAssertNil(board.string(forType: .string))
        XCTAssertEqual(service.history.items.first?.content, .text("kept copy"), "The history keeps the cleared item")
    }

    func testClearTimerEmptiesAnItemCopiedBackFromTheHistory() throws {
        let (service, board) = fixture { $0.clearClipboardAfterMinutes = 1 }
        put("from history", on: board)
        service.poll()
        put(String(repeating: "y", count: ClipboardSettings.maximumTextLength + 1), on: board)
        service.poll()
        let item = try XCTUnwrap(service.history.items.first)
        XCTAssertTrue(service.copy(item))

        service.clearExpiredClipboard()

        XCTAssertNil(board.string(forType: .string))
    }
}
