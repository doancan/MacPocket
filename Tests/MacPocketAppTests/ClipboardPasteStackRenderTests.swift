import AppKit
import SwiftUI
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
@testable import MacPocketApp
import MacPocketTestSupport

/// Images of the paste stack counter and its settings, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class ClipboardPasteStackRenderTests: XCTestCase {
    func testCounterAndSettingsRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [PageRenderHarness.Variant(name: "light", width: 340, height: 64, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 340, height: 64, dark: true)]
        var stack = ClipboardPasteStack()
        try PageRenderHarness.render(ClipboardPasteStackCounter(stack: stack, pasteNext: {}, end: {}),
                                     name: "paste-stack-empty", into: directory, variants: variants)
        (0..<5).forEach { _ in stack.add(UUID()) }
        _ = stack.takeNext { _ in true }
        try PageRenderHarness.render(ClipboardPasteStackCounter(stack: stack, pasteNext: {}, end: {}),
                                     name: "paste-stack-progress", into: directory, variants: variants)

        let suite = "MacPocket.ClipboardPasteStackRender." + UUID().uuidString
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        settings.pasteStackShortcut = KeyCombo(keyCode: 9, modifiers: [.control, .option])
        settings.save(to: defaults)
        let service = ClipboardService(host: .app, defaults: defaults, archive: ClipboardArchive(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(suite)), pasteboard: NSPasteboard(name: .init(suite)))
        addTeardownBlock { await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() } }
        service.runWithoutSystemHooksForTesting()
        try PageRenderHarness.render(ClipboardSettingsForm(service: service), name: "paste-stack-settings", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                .init(name: "dark", width: 1_000, height: 900, dark: true)])
    }
}
