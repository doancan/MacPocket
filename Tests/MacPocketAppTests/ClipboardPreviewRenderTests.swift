import AppKit
import SwiftUI
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
@testable import MacPocketApp
import MacPocketTestSupport

/// Images of the clipboard panel's full preview (⌘Y) for a long text and a link, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class ClipboardPreviewRenderTests: XCTestCase {
    func testPanelPreviewRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let suite = "MacPocket.ClipboardPreviewRender." + UUID().uuidString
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
        let text = (1...40).map { "\($0). Toplantı notu: çeyrek sonu raporu, İstanbul ofisi ve şube bütçeleri gözden geçirilecek." }
            .joined(separator: "\n")
        board.clearContents()
        board.setString(text, forType: .string)
        service.poll()
        let state = ClipboardSearchModel(service: service)
        state.previewing = true
        let size = ClipboardPanelController.size
        let variants = [PageRenderHarness.Variant(name: "light", width: size.width, height: size.height, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: size.width, height: size.height, dark: true)]
        try PageRenderHarness.render(ClipboardPanelView(state: state) { _, _ in }, name: "clipboard-panel-preview", into: directory, variants: variants)
        board.clearContents()
        board.setString("https://www.example.com/haberler/2026/istanbul", forType: .string)
        service.poll()
        state.selectedIndex = 0
        try PageRenderHarness.render(ClipboardPanelView(state: state) { _, _ in }, name: "clipboard-panel-preview-link", into: directory, variants: variants)
    }
}
