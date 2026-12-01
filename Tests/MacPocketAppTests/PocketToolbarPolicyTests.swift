import SwiftUI
import XCTest
@testable import MacPocketApp

/// The toolbar carries only what the page in view uses, and Settings has exactly one visible entry.
@MainActor
final class PocketToolbarPolicyTests: XCTestCase {
    func testMonitoringControlsOnlyWhereLiveMonitoringIsShown() {
        for page in [PocketPage.overview, .performance, .power, .menuBar, .network] {
            XCTAssertTrue(PocketToolbarPolicy.showsMonitoringControls(page: page, tool: nil), "\(page)")
        }
        for page in [PocketPage.diskManager, .applications, .ssh, .benchmark] {
            XCTAssertFalse(PocketToolbarPolicy.showsMonitoringControls(page: page, tool: nil), "\(page)")
        }
        XCTAssertFalse(PocketToolbarPolicy.showsMonitoringControls(page: .tools, tool: .practical))
    }

    func testSettingsAppearsInTheToolbarOnlyWhenTheSidebarIsHidden() {
        XCTAssertFalse(PocketToolbarPolicy.showsSettingsButton(sidebar: .all), "the sidebar already has Settings")
        XCTAssertFalse(PocketToolbarPolicy.showsSettingsButton(sidebar: .doubleColumn))
        XCTAssertTrue(PocketToolbarPolicy.showsSettingsButton(sidebar: .detailOnly))
    }
}
