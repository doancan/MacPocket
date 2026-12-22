import SwiftUI
import XCTest
@testable import MacPocketApp

/// Images of Pencere Yerleşimi with its size presets, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class WindowSizePresetsRenderTests: XCTestCase {
    func testWindowLayoutPageRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 2_200, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 2_200, dark: true)]
        try PageRenderHarness.render(WindowLayoutView(), name: "window-layout-sizes", into: directory, variants: variants)
    }
}
