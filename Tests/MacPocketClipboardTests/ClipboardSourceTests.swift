import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

@MainActor final class ClipboardSourceTests: XCTestCase {
    private func fixture(_ configure: (inout ClipboardSettings) -> Void = { _ in }) -> (ClipboardService, NSPasteboard) {
        let suite = "MacPocket.ClipboardSource." + UUID().uuidString
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        configure(&settings)
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock { await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() } }
        let archive = ClipboardArchive(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
        let service = ClipboardService(host: .idle, defaults: defaults, archive: archive, pasteboard: board)
        service.runWithoutSystemHooksForTesting()
        return (service, board)
    }

    private func put(_ text: String, extra: [String: String], on board: NSPasteboard) {
        board.clearContents()
        board.declareTypes([.string] + extra.keys.map { NSPasteboard.PasteboardType($0) }, owner: nil)
        board.setString(text, forType: .string)
        for (type, value) in extra { board.setString(value, forType: .init(type)) }
    }

    /// A copy from an excluded password manager is skipped even when another app is in front.
    func testCopyMarkedWithAnExcludedWriterIsNotKept() {
        let (service, board) = fixture()
        put("hunter2", extra: ["org.nspasteboard.source": "org.keepassxc.keepassxc"], on: board)
        service.poll()
        XCTAssertTrue(service.history.items.isEmpty)
    }

    /// Cleaning rewrites the pasteboard, which an excluded app's copy must never see.
    func testLinkCopiedFromAnExcludedAppIsLeftUncleaned() {
        let (service, board) = fixture { $0.cleanCopiedLinks = true }
        let link = "https://example.com/page?utm_source=news&id=7"
        put(link, extra: ["org.nspasteboard.source": "org.keepassxc.keepassxc"], on: board)
        let changeCount = board.changeCount
        service.poll()
        XCTAssertEqual(board.string(forType: .string), link)
        XCTAssertEqual(board.changeCount, changeCount)
        XCTAssertTrue(service.history.items.isEmpty)
    }

    func testLinkCopiedFromAnotherAppIsStillCleaned() {
        let (service, board) = fixture { $0.cleanCopiedLinks = true }
        put("https://example.com/page?utm_source=news&id=7", extra: ["org.nspasteboard.source": "com.example.browser"], on: board)
        service.poll()
        XCTAssertEqual(board.string(forType: .string), "https://example.com/page?id=7")
    }

    func testMarkedWriterIsRecordedAsTheSource() throws {
        let (service, board) = fixture()
        put("from a helper", extra: ["org.nspasteboard.source": "com.example.menubar-helper"], on: board)
        service.poll()
        XCTAssertEqual(try XCTUnwrap(service.history.items.first).sourceBundleID, "com.example.menubar-helper")
    }

    func testOlderTransientMarkersAreNotKept() {
        let (service, board) = fixture()
        for marker in ["de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping", "Pasteboard generator type"] {
            put("expanded \(marker)", extra: [marker: ""], on: board)
            service.poll()
        }
        XCTAssertTrue(service.history.items.isEmpty)
    }
}
