import XCTest
@testable import MacPocketCore

final class CommandSearchTests: XCTestCase {
    func testTurkishKeyboardVariantsAndMultipleTerms() {
        let entries: [CommandSearchEntry] = [
            .init(id: "layout", title: "Pencere Yerleşimi", subtitle: "Ekranlar arasında taşı", kind: .tool),
            .init(id: "screenshot", title: "Ekran Görüntüsü", keywords: "screenshot capture", kind: .tool)
        ]
        XCTAssertEqual(CommandSearch.results(entries, query: "PENCERE YERLESIMI").map(\.id), ["layout"])
        XCTAssertEqual(CommandSearch.results(entries, query: "goruntusu ekran").map(\.id), ["screenshot"])
        XCTAssertEqual(CommandSearch.results(entries, query: "screenshot").map(\.id), ["screenshot"])
        XCTAssertEqual(CommandSearch.normalize("  İŞLEM\n  ışık  "), "islem isik")
        XCTAssertTrue(CommandSearch.results(entries, query: "ekran bilinmeyen").isEmpty)
    }

    func testRelevanceWinsOverHabitsAndTiesKeepCatalogOrder() {
        let entries: [CommandSearchEntry] = [
            .init(id: "a", title: "JSON Dönüştürücü", kind: .tool),
            .init(id: "b", title: "JSON", kind: .tool),
            .init(id: "c", title: "JSON Notları", kind: .clipboard)
        ]
        XCTAssertEqual(CommandSearch.results(entries, query: "json", recent: ["a"], pinned: ["c"]).first?.id, "b")
        XCTAssertEqual(CommandSearch.results(entries, query: "").map(\.id), ["a", "b", "c"])
        XCTAssertEqual(CommandSearch.results(entries, query: "", recent: ["c", "c", "a"], pinned: ["b"]).map(\.id), ["b", "c", "a"])
        XCTAssertEqual(CommandSearch.results(entries, query: "json", kind: .clipboard).map(\.id), ["c"])
    }

    func testWordInitialsFindMultiWordTitlesBetweenWordStartAndContains() {
        let entries: [CommandSearchEntry] = [
            .init(id: "contains", title: "Vscode Helper", kind: .application),
            .init(id: "initials", title: "Visual Studio Code", kind: .application),
            .init(id: "chrome", title: "Google Chrome", kind: .application),
            .init(id: "word", title: "My Vsc Notes", kind: .application)
        ]
        XCTAssertEqual(CommandSearch.results(entries, query: "vsc").map(\.id), ["contains", "word", "initials"])
        XCTAssertEqual(CommandSearch.results(entries, query: "gc").map(\.id), ["chrome"])
        XCTAssertEqual(CommandSearch.results(entries, query: "GC").map(\.id), ["chrome"])
        XCTAssertTrue(CommandSearch.results(entries, query: "gx").isEmpty)
    }

    func testInitialsNeedTwoLettersAndAMultiWordTitle() {
        let entries: [CommandSearchEntry] = [.init(id: "chrome", title: "Google Chrome", kind: .application),
                                             .init(id: "single", title: "Terminal", kind: .application)]
        XCTAssertEqual(CommandSearch.results(entries, query: "g").map(\.id), ["chrome"])
        XCTAssertTrue(CommandSearch.results(entries, query: "tt").isEmpty)
    }

    func testBoundsAndDuplicateIdentities() {
        let entry = CommandSearchEntry(id: "a", title: "Test", kind: .tool)
        XCTAssertEqual(CommandSearch.results([entry, entry], query: "", limit: 500).count, 1)
        XCTAssertTrue(CommandSearch.results([entry], query: "", limit: -1).isEmpty)
        XCTAssertEqual(CommandSearch.results((0..<250).map { .init(id: "\($0)", title: "Test", kind: .tool) }, query: "", limit: 1000).count, 200)
    }

    func testOnlyCompleteBoundedParameterCommandsExecute() {
        XCTAssertEqual(ParameterCommand.parse("Parlaklık 40%"), .brightness(40))
        XCTAssertEqual(ParameterCommand.parse("brightness 100"), .brightness(100))
        XCTAssertEqual(ParameterCommand.parse("Parlaklık %40"), .brightness(40), "Turkish writes the sign first")
        XCTAssertEqual(ParameterCommand.parse("brightness % 40"), .brightness(40))
        XCTAssertEqual(ParameterCommand.parse("uyanık tut 30 dk"), .keepAwake(minutes: 30))
        XCTAssertEqual(ParameterCommand.parse("keep awake 1440 minutes"), .keepAwake(minutes: 1440))
        for text in ["brightness", "brightness -1", "brightness 101", "brightness 1.5", "awake 0", "awake 1441",
                     "awake 999999999999999999999999999999", "brightness 20; rm -rf", "awake 5 now",
                     "parlaklık %40%", "parlaklık %%40", "parlaklık 40%%", "parlaklık %", "parlaklık %101", "uyanık tut %5"] {
            XCTAssertNil(ParameterCommand.parse(text), text)
        }
    }
}

final class CommandSearchCacheTests: XCTestCase {
    private struct Item { let id: Int; var text: String; var secret = false }

    private func entry(_ item: Item) -> CommandSearchEntry {
        CommandSearchEntry(id: "clipboard:\(item.id)", title: item.secret ? "Key · ••••" : item.text, keywords: item.text, kind: .clipboard)
    }

    private struct Source: Equatable { let text: String; let secret: Bool }

    func testEntriesAreBuiltOncePerKeyAndKeysThatLeaveAreDropped() {
        var cache = CommandSearchCache<Int, Source>()
        var built = 0
        let make: (Item) -> CommandSearchEntry = { built += 1; return self.entry($0) }
        let source: (Item) -> Source = { Source(text: $0.text, secret: $0.secret) }
        let items = (0..<1000).map { Item(id: $0, text: "text \($0)") }
        XCTAssertEqual(cache.entries(for: items, key: \.id, source: source, make: make).count, 1000)
        XCTAssertEqual(built, 1000)

        built = 0
        // A new copy arrives at the front and the oldest one leaves the history.
        let next = [Item(id: 1000, text: "new")] + items.prefix(999)
        XCTAssertEqual(cache.entries(for: next, key: \.id, source: source, make: make).map(\.id), next.map { "clipboard:\($0.id)" })
        XCTAssertEqual(built, 1)

        built = 0
        _ = cache.entries(for: [items[999]], key: \.id, source: source, make: make)
        XCTAssertEqual(built, 1, "an entry that left the history is built again when it comes back")
    }

    func testAnItemMarkedSecretUnderTheSameIDIsBuiltAgain() {
        var cache = CommandSearchCache<Int, Source>()
        let source: (Item) -> Source = { Source(text: $0.text, secret: $0.secret) }
        var item = Item(id: 7, text: "sk-live-1234567890")
        XCTAssertEqual(cache.entries(for: [item], key: \.id, source: source, make: entry).first?.title, "sk-live-1234567890")
        item.secret = true
        XCTAssertEqual(cache.entries(for: [item], key: \.id, source: source, make: entry).first?.title, "Key · ••••")
        item.text = "https://example.com/clean"
        XCTAssertEqual(cache.entries(for: [item], key: \.id, source: source, make: entry).first?.subtitle, "")
        XCTAssertEqual(CommandSearch.results(cache.entries(for: [item], key: \.id, source: source, make: entry), query: "clean").count, 1)
    }

    func testAToolIsFoundByThePageNameAfterLongKeywords() {
        let keywords = Array(repeating: "ayar", count: 200).joined(separator: " ") + " Ağ Yönetimi"
        let entries = [CommandSearchEntry(id: "tool", title: "DNS", keywords: keywords, kind: .tool)]
        XCTAssertEqual(CommandSearch.results(entries, query: "ag yonetimi").map(\.id), ["tool"])
    }
}
