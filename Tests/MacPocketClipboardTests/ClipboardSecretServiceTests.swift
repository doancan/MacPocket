import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

/// A credential copied from a terminal reaches the history masked, never the history file, and leaves on time.
@MainActor final class ClipboardSecretServiceTests: XCTestCase {
    private let token = "ghp_" + String(repeating: "x", count: 32) + "a91f"

    func testACopiedCredentialStaysOutOfTheFileAndLeavesOnTime() throws {
        let suite = "MacPocket.ClipboardSecret." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = true
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock {
            await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() }
            try? FileManager.default.removeItem(at: directory)
        }
        let archive = ClipboardArchive(directory: directory)
        let service = ClipboardService(host: .idle, defaults: defaults, archive: archive, pasteboard: board)
        service.runWithoutSystemHooksForTesting()
        service.loadStoredHistory() // As starting the module does: the file is written only once it was read.

        for text in ["first note", token] {
            board.clearContents()
            board.setString(text, forType: .string)
            service.poll()
        }
        XCTAssertEqual(service.history.items.first?.title, "GitHub belirteci · ghp_…a91f")
        XCTAssertEqual(service.moduleDiagnosticResources["secretTimer"], 1)
        service.flushSave()
        let file = try String(contentsOf: archive.historyFile, encoding: .utf8)
        XCTAssertTrue(file.contains("first note"))
        XCTAssertFalse(file.contains("a91f"))

        service.removeExpiredSecrets(now: Date().addingTimeInterval(ClipboardSecret.lifetime + 1))
        XCTAssertEqual(service.history.items.map(\.title), ["first note"])
        XCTAssertEqual(service.moduleDiagnosticResources["secretTimer"], 0)
    }
}
