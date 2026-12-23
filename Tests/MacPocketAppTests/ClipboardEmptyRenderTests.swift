import SwiftUI
import XCTest
@testable import MacPocketClipboard
import MacPocketTestSupport

/// Images of the history page without rows: nothing copied yet, history off, and a search without a match. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor final class ClipboardEmptyRenderTests: XCTestCase {
    func testEmptyStatesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let states = VStack(spacing: 16) {
            ForEach([ClipboardEmptyReason.nothingCopied, .off, .noMatch], id: \.self) { ClipboardEmptyView(reason: $0) {} }
        }.padding()
        let variants = [PageRenderHarness.Variant(name: "light", width: 640, height: 860, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 640, height: 860, dark: true)]
        try PageRenderHarness.render(states, name: "clipboard-empty", into: directory, variants: variants)
    }
}
