import Combine
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore

/// Writes images of the sidebar with starred tools, one of them open, in both appearances. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class SidebarFavoritesRenderTests: XCTestCase {
    func testSidebarWithFavoritesRendersInLightAndDark() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let key = HubTool.favoritesKey
        let saved = UserDefaults.standard.object(forKey: key)
        addTeardownBlock {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set("clipboard,screenshot,audio,mouse", forKey: key)
        let everything = Set(PocketModule.allCases)
        let modules = PocketModuleAccess(available: { everything }, show: { _ in }, changes: Empty().eraseToAnyPublisher())
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview), modules: modules)
        navigation.open(.screenshot)
        let sidebar = List(selection: .constant(Optional(PocketSidebarItem.tool(.screenshot)))) {
            PocketSidebarPages(navigation: navigation, available: everything)
        }
        .listStyle(.sidebar)
        let variants = [PageRenderHarness.Variant(name: "light", width: 240, height: 860, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 240, height: 860, dark: true)]
        try await PageRenderHarness.capture(sidebar, name: "sidebar-favorites", into: directory, variants: variants)
    }
}
