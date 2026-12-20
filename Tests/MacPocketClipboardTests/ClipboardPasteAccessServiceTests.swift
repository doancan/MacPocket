import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

@MainActor final class ClipboardPasteAccessServiceTests: XCTestCase {
    private var access = ClipboardPasteAccess.allowed

    private func fixture() -> (ClipboardService, NSPasteboard) {
        let suite = "MacPocket.ClipboardPasteAccess." + UUID().uuidString
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock { await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() } }
        let archive = ClipboardArchive(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
        let service = ClipboardService(host: .idle, defaults: defaults, archive: archive, pasteboard: board,
                                       pasteAccess: { [unowned self] in self.access })
        service.runWithoutSystemHooksForTesting()
        return (service, board)
    }

    private func put(_ text: String, on board: NSPasteboard) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    func testBlockedReadingRecordsNothingAndSaysWhy() {
        let (service, board) = fixture()
        for blocked in [ClipboardPasteAccess.denied, .asksEveryTime] {
            access = blocked
            put("secret \(blocked)", on: board)
            service.poll()
            XCTAssertTrue(service.history.items.isEmpty)
            XCTAssertEqual(service.pasteAccess, blocked)
        }
    }

    func testRecordingResumesOnceMacOSAllowsIt() {
        let (service, board) = fixture()
        access = .denied
        put("while blocked", on: board)
        service.poll()
        access = .allowed
        put("after allowing", on: board)
        service.poll()
        XCTAssertEqual(service.history.items.map(\.content), [.text("after allowing")])
        XCTAssertEqual(service.pasteAccess, .allowed)
    }
}
