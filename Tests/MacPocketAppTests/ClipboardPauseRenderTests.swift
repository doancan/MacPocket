import AppKit
import SwiftUI
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
@testable import MacPocketApp
import MacPocketTestSupport

/// Images of the clipboard panel with history recording and paused, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class ClipboardPauseRenderTests: XCTestCase {
    func testPanelPauseControlRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let suite = "MacPocket.ClipboardPauseRender." + UUID().uuidString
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
        for text in ["Toplantı notları: yarın 10:00", "https://example.com/rapor", "Teşekkürler!"] {
            board.clearContents()
            board.setString(text, forType: .string)
            service.poll()
        }
        let size = ClipboardPanelController.size
        let variants = [PageRenderHarness.Variant(name: "light", width: size.width, height: size.height, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: size.width, height: size.height, dark: true)]
        try PageRenderHarness.render(ClipboardPanelView(state: ClipboardSearchModel(service: service)) { _, _ in },
                                     name: "clipboard-panel-recording", into: directory, variants: variants)
        service.pauseHistory(.until(Date().addingTimeInterval(900)))
        try PageRenderHarness.render(ClipboardPanelView(state: ClipboardSearchModel(service: service)) { _, _ in },
                                     name: "clipboard-panel-paused", into: directory, variants: variants)
    }
}
