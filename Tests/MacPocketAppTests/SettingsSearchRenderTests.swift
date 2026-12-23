import AppKit
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp

/// Writes images of the Settings sidebar search (results, no results) and a marked row, in light and dark at 1x, for
/// review. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class SettingsSearchRenderTests: XCTestCase {
    private func variants(width: CGFloat) -> [PageRenderHarness.Variant] {
        [PageRenderHarness.Variant(name: "light", width: width, height: 620, dark: false, scale: 1),
         PageRenderHarness.Variant(name: "dark", width: width, height: 620, dark: true, scale: 1)]
    }

    func testSidebarSearchAndAMarkedRowRender() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        var files: [URL] = []
        for (name, query) in [("results", "menü"), ("empty", "zzqx"), ("pages", "")] {
            files += try await PageRenderHarness.capture(PocketSettingsSidebar(navigation: PocketSettingsNavigation.shared, query: query),
                                                         name: "settings-search-\(name)", into: directory, variants: variants(width: 240))
        }
        let marked = PocketMonitoringSettings(model: PocketModel(startMonitoring: false))
            .environment(\.settingsSearchHighlight, "monitoring.refresh")
        files += try await PageRenderHarness.capture(marked, name: "settings-search-marked", into: directory, variants: variants(width: 660))
        XCTAssertEqual(files.count, 8)
    }
}
