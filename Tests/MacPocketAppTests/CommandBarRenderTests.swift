import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp

/// Images of the Command Bar with a result and without one, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`). The panel
/// is never opened: the result comes from the typed text alone.
@MainActor
final class CommandBarRenderTests: XCTestCase {
    func testTheBarRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let service = CommandBarService.shared
        addTeardownBlock { @MainActor in service.query = "" }
        for (name, query) in [("result", "12*7"), ("empty", "zzqx")] {
            service.query = query
            try await PageRenderHarness.capture(CommandBarView(service: service), name: "command-bar-\(name)", into: directory,
                                                variants: [.init(name: "light", width: 700, height: 520, dark: false, scale: 1),
                                                           .init(name: "dark", width: 700, height: 520, dark: true, scale: 1)])
        }
    }
}
