import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp

/// Writes images of Settings › Modules in light and dark at 1x, for review. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class ModuleSettingsRenderTests: XCTestCase {
    func testModulesPageRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [
            PageRenderHarness.Variant(name: "light", width: 700, height: 2_600, dark: false, scale: 1),
            PageRenderHarness.Variant(name: "dark", width: 700, height: 2_600, dark: true, scale: 1),
        ]
        let files = try PageRenderHarness.render(PocketModuleSettings(), name: "settings-modules", into: directory, variants: variants)
        XCTAssertEqual(files.count, variants.count)
    }
}
