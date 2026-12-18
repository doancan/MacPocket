import XCTest
@testable import MacPocketCore

/// While monitoring is paused, the items that show sampled readings are dimmed; the others keep their own sources.
final class MenuBarPausedDimmingTests: XCTestCase {
    func testSampledReadingsAreDimmedWhilePaused() {
        let sampled: [MenuBarModule] = [.overview, .cpu, .gpu, .memory, .disk, .network, .power, .health]
        XCTAssertEqual(MenuBarModule.allCases.filter(\.showsMonitoringSamples), sampled)
    }

    func testItemsWithTheirOwnSourceStayAsTheyAre() {
        for module: MenuBarModule in [.clock, .awake, .weather, .aiUsage, .bluetooth, .display, .clipboard, .launcher, .timeline] {
            XCTAssertFalse(module.showsMonitoringSamples, "\(module)")
        }
    }
}
