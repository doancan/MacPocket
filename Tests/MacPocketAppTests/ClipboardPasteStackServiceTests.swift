import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketApp
import MacPocketTestSupport

@MainActor final class ClipboardPasteStackServiceTests: XCTestCase {
    private func fixture() -> (ClipboardService, NSPasteboard) {
        let suite = "MacPocket.ClipboardPasteStack." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        // Only copies the item back; no keystroke is sent from a test.
        settings.pasteOnSelect = false
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock {
            await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() }
            try? FileManager.default.removeItem(at: directory)
        }
        let service = ClipboardService(defaults: defaults, archive: ClipboardArchive(directory: directory), pasteboard: board)
        service.runWithoutSystemHooksForTesting()
        return (service, board)
    }

    private func copy(_ text: String, on board: NSPasteboard, into service: ClipboardService) {
        board.clearContents()
        board.setString(text, forType: .string)
        service.poll()
    }

    func testCopiesAfterTheStartArePutBackInOrderThenTheStackEnds() {
        let (service, board) = fixture()
        copy("before the stack", on: board, into: service)
        service.pasteStackShortcutPressed()
        XCTAssertNotNil(service.pasteStack)
        for line in ["Ad Soyad", "Kızılay Cd. 12", "Çankaya"] { copy(line, on: board, into: service) }
        XCTAssertEqual(service.pasteStack?.total, 3)

        var pasted: [String?] = []
        for _ in 0..<3 {
            service.pasteStackShortcutPressed()
            pasted.append(board.string(forType: .string))
            service.poll()
        }
        XCTAssertEqual(pasted, ["Ad Soyad", "Kızılay Cd. 12", "Çankaya"])
        XCTAssertNil(service.pasteStack, "the stack ends after its last item")
        XCTAssertEqual(service.history.items.count, 4, "putting items back records nothing new")
    }

    func testPausedCopiesStayOutOfTheStack() {
        let (service, board) = fixture()
        service.pasteStackShortcutPressed()
        service.pauseHistory(.untilNextCopy)
        copy("private", on: board, into: service)
        copy("kept", on: board, into: service)
        XCTAssertEqual(service.pasteStack?.total, 1)
    }

    func testTurningHistoryOffEndsTheStack() {
        let (service, board) = fixture()
        service.pasteStackShortcutPressed()
        copy("one", on: board, into: service)
        service.settings.enabled = false
        XCTAssertNil(service.pasteStack)
    }

    func testPressingWithNothingCopiedEndsTheStack() {
        let (service, _) = fixture()
        service.pasteStackShortcutPressed()
        service.pasteStackShortcutPressed()
        XCTAssertNil(service.pasteStack)
    }

    func testThePasteWaitsUntilTheShortcutsKeysAreUp() async {
        let (service, _) = fixture()
        var readings: [CGEventFlags] = [[.maskControl, .maskAlternate], [.maskControl], [.maskAlphaShift]]
        service.heldModifiers = { readings.count > 1 ? readings.removeFirst() : readings[0] }
        let released = await service.waitForModifierRelease(limit: .seconds(2))
        XCTAssertTrue(released, "Caps Lock alone doesn't hold the paste back")
        XCTAssertEqual(readings, [.maskAlphaShift])
    }

    func testThePasteIsGivenUpWhenTheKeysStayDown() async {
        let (service, _) = fixture()
        service.heldModifiers = { [.maskControl, .maskAlternate] }
        let released = await service.waitForModifierRelease(limit: .milliseconds(100))
        XCTAssertFalse(released)
    }
}
