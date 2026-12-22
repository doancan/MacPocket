import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Genel Bakış with this Mac's live readings, for review. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class OverviewRenderTests: XCTestCase {
    func testOverviewRendersAtEveryWidth() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        // CPU, disk and network are rates: they need two samples, and the graphs a few more. The app's status item
        // controller feeds the menu bar history from every snapshot; here the test does it.
        for index in 0..<8 {
            if index > 0 { try await Task.sleep(for: .seconds(1)) }
            await model.refresh(includeProcesses: index == 0)
            if let snapshot = model.system { MenuBarHistory.shared.record(snapshot) }
        }
        let files = try PageRenderHarness.render(
            OverviewView(model: model, applications: model.applications, navigation: model.navigation),
            name: "overview", into: directory)
        XCTAssertEqual(files.count, PageRenderHarness.Variant.standard.count)
        // Without the clipboard module: eleven tiles, the last one spanning the free columns at every width.
        let withoutClipboard = Set(PocketModule.allCases).subtracting([.clipboard])
        try PageRenderHarness.render(
            OverviewView(model: model, applications: model.applications, navigation: model.navigation, availableModules: withoutClipboard),
            name: "overview-without-clipboard", into: directory,
            variants: PageRenderHarness.Variant.standard + [PageRenderHarness.Variant(name: "extra-wide", width: 1_500, height: 1_100, dark: false)])
    }
}
