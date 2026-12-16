import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// The Homebrew search fields sit in the window's toolbar, as in the main window: a split view whose sidebar has its
/// own search and whose detail has toolbar buttons.
@MainActor
final class HomebrewSearchPlacementTests: XCTestCase {
    private func searchItems(for section: HomebrewModel.Section) async throws -> [NSSearchToolbarItem] {
        let brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let model = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: temporaryDefaults(), busy: { _ in })
        await model.load()
        model.section = section
        let root = NavigationSplitView {
            List { Text("Sayfa") }.searchable(text: .constant(""), placement: .sidebar)
        } detail: {
            DeveloperHomebrewView(model: model)
                .toolbar(id: "test.main") { ToolbarItem(id: "refresh", placement: .primaryAction) { Button("Yenile") {} } }
        }
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1_100, height: 800),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentViewController = NSHostingController(rootView: root)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        return (window.toolbar?.items ?? []).compactMap { $0 as? NSSearchToolbarItem }
    }

    func testDiscoverSearchesFromTheToolbar() async throws {
        let items = try await searchItems(for: .discover)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.searchField.placeholderString, "Formül ya da cask ara")
    }

    func testInstalledSearchesFromTheToolbar() async throws {
        let items = try await searchItems(for: .installed)
        XCTAssertEqual(items.first?.searchField.placeholderString, "Paket ara")
    }

    func testOtherSectionsHaveNoSearchField() async throws {
        let items = try await searchItems(for: .overview)
        XCTAssertTrue(items.isEmpty)
    }
}
