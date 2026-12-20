import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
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
        let service = ClipboardService(host: .idle, defaults: defaults, archive: ClipboardArchive(directory: directory), pasteboard: board)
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
        let keys = KeyState()
        keys.readings = [[.maskControl, .maskAlternate], [.maskControl], [.maskAlphaShift]]
        service.heldModifiers = { keys.readings.count > 1 ? keys.readings.removeFirst() : keys.readings[0] }
        let released = await service.waitForModifierRelease(limit: .seconds(2))
        XCTAssertTrue(released, "Caps Lock alone doesn't hold the paste back")
        XCTAssertEqual(keys.readings, [.maskAlphaShift])
    }

    func testThePasteIsGivenUpWhenTheKeysStayDown() async {
        let (service, _) = fixture()
        service.heldModifiers = { [.maskControl, .maskAlternate] }
        let released = await service.waitForModifierRelease(limit: .milliseconds(100))
        XCTAssertFalse(released)
    }

    /// Pastes into a stand-in app without sending any keystroke.
    private func pastingFixture() -> (ClipboardService, NSPasteboard, () -> Int) {
        let (service, board) = fixture()
        service.settings.pasteOnSelect = true
        service.accessibilityTrusted = { true }
        let standIn = NSWorkspace.shared.runningApplications.first { $0.processIdentifier != getpid() }
        service.frontmostApplication = { standIn }
        let keys = KeyState()
        service.postPasteKeystroke = { keys.sent += 1 }
        return (service, board, { keys.sent })
    }

    func testASecondPressWaitsForTheFirstPasteToLand() async throws {
        let (service, board, sent) = pastingFixture()
        let keys = KeyState()
        service.heldModifiers = { keys.held ? [.maskControl, .maskAlternate] : [] }
        service.pasteStackShortcutPressed()
        for line in ["Ad Soyad", "Çankaya"] { copy(line, on: board, into: service) }
        service.pasteStackShortcutPressed()
        service.pasteStackShortcutPressed()
        XCTAssertEqual(board.string(forType: .string), "Ad Soyad", "the second press does not replace the first item")
        XCTAssertEqual(service.pasteStack?.nextPosition, 2)

        keys.held = false
        for _ in 0..<100 where sent() == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(sent(), 1)
        XCTAssertFalse(service.stackPasteInFlight)
        service.poll()
        service.pasteStackShortcutPressed()
        XCTAssertEqual(board.string(forType: .string), "Çankaya")
    }

    func testAPasteGivenUpLeavesItsItemNext() async throws {
        let (service, board, sent) = pastingFixture()
        service.heldModifiers = { [.maskControl, .maskAlternate] }
        service.modifierReleaseLimit = .milliseconds(100)
        service.pasteStackShortcutPressed()
        for line in ["bir", "iki"] { copy(line, on: board, into: service) }
        service.pasteStackShortcutPressed()
        for _ in 0..<100 where service.stackPasteInFlight { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(service.stackPasteInFlight)
        XCTAssertEqual(sent(), 0)
        XCTAssertEqual(service.pasteStack?.nextPosition, 1, "the item that was not pasted is next again")
    }
}

/// Key states and sent keystrokes a test changes while the service reads them.
@MainActor private final class KeyState {
    var held = true
    var sent = 0
    var readings: [CGEventFlags] = []
}
