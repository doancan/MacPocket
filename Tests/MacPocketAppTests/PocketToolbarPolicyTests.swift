import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore

/// The toolbar carries only what the page in view uses, and Settings has exactly one visible entry.
@MainActor
final class PocketToolbarPolicyTests: XCTestCase {
    func testMonitoringControlsOnlyWhereLiveMonitoringIsShown() {
        for page in [PocketPage.overview, .performance, .power, .menuBar] {
            XCTAssertTrue(PocketToolbarPolicy.showsMonitoringControls(page: page, tool: nil), "\(page)")
        }
        for page in [PocketPage.diskManager, .applications, .ssh, .benchmark, .network, .tools, .developer] {
            XCTAssertFalse(PocketToolbarPolicy.showsMonitoringControls(page: page, tool: nil), "\(page)")
        }
        XCTAssertFalse(PocketToolbarPolicy.showsMonitoringControls(page: .tools, tool: .practical))
        XCTAssertFalse(PocketToolbarPolicy.showsMonitoringControls(page: .tools, tool: nil), "the tools hub reads no live monitoring")
    }

    func testSettingsAppearsInTheToolbarOnlyWhenTheSidebarIsHidden() {
        XCTAssertFalse(PocketToolbarPolicy.showsSettingsButton(sidebar: .all), "the sidebar already has Settings")
        XCTAssertFalse(PocketToolbarPolicy.showsSettingsButton(sidebar: .doubleColumn))
        XCTAssertTrue(PocketToolbarPolicy.showsSettingsButton(sidebar: .detailOnly))
    }

    func testTheUpdateCueMovesToTheToolbarOnlyWhileTheSidebarIsHidden() {
        XCTAssertFalse(PocketToolbarPolicy.showsUpdateButton(sidebar: .all, phase: .ready(version: "1.4.0")), "the sidebar shows it")
        XCTAssertTrue(PocketToolbarPolicy.showsUpdateButton(sidebar: .detailOnly, phase: .ready(version: "1.4.0")))
        XCTAssertTrue(PocketToolbarPolicy.showsUpdateButton(sidebar: .detailOnly, phase: .available(version: "1.4.0")))
        XCTAssertFalse(PocketToolbarPolicy.showsUpdateButton(sidebar: .detailOnly, phase: .idle))
    }
}
