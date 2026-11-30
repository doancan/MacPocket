import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Görev Yöneticisi with this Mac's live processes, for review. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class TaskManagerRenderTests: XCTestCase {
    func testTaskManagerRendersAtEveryWidth() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        // Process CPU is a rate: it needs two samples.
        await model.refresh(includeProcesses: true)
        try await Task.sleep(for: .seconds(2))
        await model.refresh(includeProcesses: true)
        let files = try PageRenderHarness.render(TaskManagerView(model: model), name: "taskmanager", into: directory)
        XCTAssertEqual(files.count, PageRenderHarness.Variant.standard.count)
    }
}
