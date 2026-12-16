import XCTest
@testable import MacPocketApp

final class ToolsHubFilterTests: XCTestCase {
    private func ids(_ query: String, category: HubCategory = .all, favoritesOnly: Bool = false,
                     favorites: Set<String> = []) -> [String] {
        HubTool.filtered(category: category, favoritesOnly: favoritesOnly, favorites: favorites, query: query).map(\.id)
    }

    func testFindsToolsByAsciiSpellingOfTurkishTitles() {
        XCTAssertTrue(ids("gecis").contains("window-switcher"))
        XCTAssertTrue(ids("pano gecmisi").contains("clipboard"))
        XCTAssertTrue(ids("PANO GEÇMİŞİ").contains("clipboard"), "case and dotted capitals fold like the sidebar")
    }

    /// The runner carries no translations, so the app's English table is loaded first; the tools are built after
    /// that because a title resource keeps the bundle it was created with.
    @MainActor
    func testFindsToolsByEnglishTitles() throws {
        try SiteLanguage.use("en", in: self)
        let tools: [HubTool] = [
            .init(id: "clipboard", title: "Pano Geçmişi", description: "", icon: "", category: .desktop),
            .init(id: "mouse", title: "Fare", description: "", icon: "", category: .input),
            .init(id: "window-switcher", title: "Pencere Geçişi", description: "", icon: "", category: .desktop),
        ]
        func ids(_ query: String) -> [String] {
            HubTool.filtered(tools, category: .all, favoritesOnly: false, favorites: [], query: query).map(\.id)
        }
        XCTAssertEqual(ids("clipboard"), ["clipboard"])
        XCTAssertEqual(ids("mouse"), ["mouse"])
        XCTAssertEqual(ids("window switcher"), ["window-switcher"])
    }

    /// The hub and the sidebar search the same words with the same matcher.
    @MainActor
    func testFindsTheSameToolsAsTheSidebar() {
        for query in ["gecis", "pano gecmisi", "fare", "json", "kayit"] {
            let sidebar = SidebarSearchIndex.shared.results(for: query).compactMap { item -> String? in
                guard case .tool(let id) = item.destination, HubTool.catalog.contains(where: { $0.id == id }) else { return nil }
                return id
            }
            XCTAssertEqual(Set(ids(query)), Set(sidebar), query)
        }
    }

    func testFindsToolsByDescriptionAndCategory() {
        XCTAssertTrue(ids("json").contains("practical-tools"))
        XCTAssertEqual(Set(ids("sistem ve bakim")), Set(HubTool.catalog.filter { $0.category == .system }.map(\.id)))
    }

    func testEmptyOrBlankQueryKeepsTheWholeCatalogInOrder() {
        XCTAssertEqual(ids(""), HubTool.catalog.map(\.id))
        XCTAssertEqual(ids("   "), HubTool.catalog.map(\.id))
    }

    func testMatchesKeepCatalogOrderInsteadOfScoreOrder() {
        let catalogOrder = HubTool.catalog.map(\.id)
        let result = ids("ekran")
        XCTAssertGreaterThan(result.count, 1)
        XCTAssertEqual(result, catalogOrder.filter(result.contains))
    }

    func testCategoryAndFavoritesNarrowTheSearch() {
        XCTAssertEqual(ids("", category: .input), HubTool.catalog.filter { $0.category == .input }.map(\.id))
        XCTAssertEqual(ids("", favoritesOnly: true, favorites: ["clipboard", "mouse"]), ["mouse", "clipboard"])
        XCTAssertEqual(ids("mouse", favoritesOnly: true, favorites: ["clipboard"]), [])
        XCTAssertEqual(ids("clipboard", category: .media), [])
        XCTAssertTrue(ids("", favoritesOnly: true).isEmpty)
    }

    func testNoMatchAndOversizedQueriesFindNothing() {
        XCTAssertTrue(ids("zzzqqq").isEmpty)
        XCTAssertTrue(ids(String(repeating: "a", count: 300)).isEmpty)
    }
}

final class ToolsHubFavoritesTests: XCTestCase {
    func testTogglingAFavoriteKeepsFavoritesOfToolsThatAreHidden() {
        // Clipboard's module is off, so the hub does not show it; starring another tool must not drop it.
        XCTAssertEqual(HubTool.togglingFavorite("mouse", in: "clipboard,shelf"), "clipboard,mouse,shelf")
        XCTAssertEqual(HubTool.togglingFavorite("shelf", in: "clipboard,shelf"), "clipboard")
    }

    func testTogglingAFavoriteDropsRemovedToolsAndMapsMergedOnes() {
        XCTAssertEqual(HubTool.togglingFavorite("shelf", in: "mouse-scroll,no-such-tool"), "mouse,shelf")
    }
}
