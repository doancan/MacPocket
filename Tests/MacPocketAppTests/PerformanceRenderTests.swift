import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of every Sistem İzleme tab with this Mac's live data, for review. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class PerformanceRenderTests: XCTestCase {
    func testEveryTabRendersAtEveryWidth() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        // Process CPU and per-core load are rates: they need two samples; charts need a few more.
        for index in 0..<3 {
            await model.refresh(includeProcesses: true)
            if index < 2 { try await Task.sleep(for: .seconds(2)) }
        }
        model.appPIDs = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        for tab in PerformanceTab.allCases {
            model.navigation.open(tab)
            let files = try PageRenderHarness.render(PerformanceView(model: model), name: "performance-\(tab.rawValue)", into: directory)
            XCTAssertEqual(files.count, PageRenderHarness.Variant.standard.count)
        }
    }
}
