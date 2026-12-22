import SwiftUI
import XCTest
import MacPocketCore
@testable import MacPocketApp
import MacPocketTestSupport

/// The Window Layout card for windows per display setup, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class WindowArrangementRenderTests: XCTestCase {
    func testTheArrangementCardRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let defaults = temporaryDefaults()
        let empty = WindowArrangementService(defaults: defaults)
        try PageRenderHarness.render(WindowArrangementCard(layout: WindowLayoutService.shared, arrangements: empty, trusted: true)
                                        .padding(), name: "window-arrangement-empty", into: directory,
                                     variants: [.init(name: "light", width: 900, height: 360, dark: false),
                                                .init(name: "dark", width: 900, height: 360, dark: true)])
        var store = WindowArrangementStore()
        store.save(WindowArrangement(setup: empty.currentSetup, windows: Array(repeating: ArrangedWindow(bundleID: "com.apple.Notes", title: "Notlar",
                                                                                                          frame: .zero), count: 14),
                                     savedAt: Date()))
        store.save(to: defaults)
        let saved = WindowArrangementService(defaults: defaults)
        try PageRenderHarness.render(WindowArrangementCard(layout: WindowLayoutService.shared, arrangements: saved, trusted: true)
                                        .padding(), name: "window-arrangement-saved", into: directory,
                                     variants: [.init(name: "light", width: 900, height: 360, dark: false),
                                                .init(name: "dark", width: 900, height: 360, dark: true)])
    }
}
