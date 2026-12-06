import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Araçlar hub and of every tool page, light and dark, for review. Opt-in
/// (`MACPOCKET_RENDER_DIR`). The pages are drawn from their current state; nothing is started or changed.
@MainActor
final class ToolPageRenderTests: XCTestCase {
    private let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 1_100, dark: false),
                            PageRenderHarness.Variant(name: "dark", width: 1_000, height: 1_100, dark: true)]

    func testHubAndEveryToolPageRender() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        try PageRenderHarness.render(ToolsHubView(model: model), name: "tools-hub", into: directory, variants: variants)
        for tool in PocketTool.allCases {
            let files = try PageRenderHarness.render(ToolPage(tool: tool, navigation: model.navigation),
                                                     name: "tool-\(tool.renderName)", into: directory, variants: variants)
            XCTAssertEqual(files.count, variants.count, tool.rawValue)
        }
    }
}

private extension PocketTool {
    /// An ASCII file name: the raw values are Turkish titles.
    var renderName: String {
        String(describing: self)
    }
}
