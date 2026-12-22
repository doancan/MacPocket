import AppKit
import SwiftUI
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
@testable import MacPocketApp
import MacPocketTestSupport

/// Images of a history with a copied credential (rows and settings), light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class ClipboardSecretRenderTests: XCTestCase {
    func testCredentialRowsAndSettingRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let suite = "MacPocket.ClipboardSecretRender." + UUID().uuidString
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock { await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() } }
        let service = ClipboardService(host: .app, defaults: defaults, archive: ClipboardArchive(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(suite)), pasteboard: board)
        service.runWithoutSystemHooksForTesting()
        for text in ["Toplantı notları: yarın 10:00", "sk-proj-" + String(repeating: "x", count: 36) + "a91f",
                     "DATABASE_PASSWORD=" + "correcthorse9f3e"] {
            board.clearContents()
            board.setString(text, forType: .string)
            service.poll()
        }
        let rows = VStack(alignment: .leading, spacing: 2) {
            ForEach(service.history.items) { ClipboardItemRow(item: $0, service: service) }
        }.padding()
        let variants = [PageRenderHarness.Variant(name: "light", width: 460, height: 200, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 460, height: 200, dark: true)]
        try PageRenderHarness.render(rows, name: "clipboard-secret-rows", into: directory, variants: variants)
        let form = [PageRenderHarness.Variant(name: "light", width: 760, height: 1_500, dark: false),
                    PageRenderHarness.Variant(name: "dark", width: 760, height: 1_500, dark: true)]
        try PageRenderHarness.render(ClipboardSettingsForm(service: service), name: "clipboard-secret-settings", into: directory, variants: form)
    }
}
