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

    func testBoundsAndDuplicateIdentities() {
        let entry = CommandSearchEntry(id: "a", title: "Test", kind: .tool)
        XCTAssertEqual(CommandSearch.results([entry, entry], query: "", limit: 500).count, 1)
        XCTAssertTrue(CommandSearch.results([entry], query: "", limit: -1).isEmpty)
        XCTAssertEqual(CommandSearch.results((0..<250).map { .init(id: "\($0)", title: "Test", kind: .tool) }, query: "", limit: 1000).count, 200)
    }

    func testOnlyCompleteBoundedParameterCommandsExecute() {
        XCTAssertEqual(ParameterCommand.parse("Parlaklık 40%"), .brightness(40))
        XCTAssertEqual(ParameterCommand.parse("brightness 100"), .brightness(100))
        XCTAssertEqual(ParameterCommand.parse("uyanık tut 30 dk"), .keepAwake(minutes: 30))
        XCTAssertEqual(ParameterCommand.parse("keep awake 1440 minutes"), .keepAwake(minutes: 1440))
        for text in ["brightness", "brightness -1", "brightness 101", "brightness 1.5", "awake 0", "awake 1441",
                     "awake 999999999999999999999999999999", "brightness 20; rm -rf", "awake 5 now"] {
            XCTAssertNil(ParameterCommand.parse(text), text)
        }
    }
}

final class CommandSearchCacheTests: XCTestCase {
    private func entry(_ id: Int) -> CommandSearchEntry {
        CommandSearchEntry(id: "clipboard:\(id)", title: "item \(id)", keywords: "text \(id)", kind: .clipboard)
    }

    func testEntriesAreBuiltOncePerKeyAndKeysThatLeaveAreDropped() {
        var cache = CommandSearchCache<Int>()
        var built = 0
        let make: (Int) -> CommandSearchEntry = { built += 1; return self.entry($0) }
        XCTAssertEqual(cache.entries(for: Array(0..<1000), key: { $0 }, make: make).count, 1000)
        XCTAssertEqual(built, 1000)

        built = 0
        // A new copy arrives at the front and the oldest one leaves the history.
        let next = [1000] + Array(0..<999)
        XCTAssertEqual(cache.entries(for: next, key: { $0 }, make: make).map(\.id), next.map { "clipboard:\($0)" })
        XCTAssertEqual(built, 1)

        built = 0
        _ = cache.entries(for: [999], key: { $0 }, make: make)
        XCTAssertEqual(built, 1, "an entry that left the history is built again when it comes back")
    }

    func testLongTextIsFoundByItsBeginningOnly() {
        let text = String(repeating: "a", count: CommandSearch.maximumFieldCharacters - 7) + " needle " + String(repeating: "b", count: 10_000) + " haystack"
        let entries = [CommandSearchEntry(id: "x", title: "Copied", keywords: text, kind: .clipboard)]
        XCTAssertEqual(CommandSearch.results(entries, query: "needle").map(\.id), ["x"])
        XCTAssertTrue(CommandSearch.results(entries, query: "haystack").isEmpty)
    }

    /// 1,000 clipboard entries of 4 KB each: what opening the Command Bar paid on every opening before the cache.
    func testBuildingAThousandLongEntriesTime() {
        let words = ["Merhaba", "dünya", "İstanbul", "çalışma", "şöyle", "ağaç", "lorem", "ipsum", "dolor"]
        let texts = (0..<1000).map { index in String((0..<700).map { words[($0 + index) % words.count] }.joined(separator: " ").prefix(4096)) }
        measure {
            _ = texts.enumerated().map { CommandSearchEntry(id: "clipboard:\($0.offset)", title: String($0.element.prefix(200)), subtitle: "Pano Geçmişi",
                                                            keywords: String($0.element.prefix(CommandSearch.maximumFieldCharacters)), kind: .clipboard) }
        }
    }

    func testSearchingAThousandLongEntriesTime() {
        let words = ["Merhaba", "dünya", "İstanbul", "çalışma", "şöyle", "ağaç", "lorem", "ipsum", "dolor"]
        let entries = (0..<1000).map { index in
            let text = String((0..<700).map { words[($0 + index) % words.count] }.joined(separator: " ").prefix(4096))
            return CommandSearchEntry(id: "clipboard:\(index)", title: String(text.prefix(200)), subtitle: "Pano Geçmişi",
                                      keywords: String(text.prefix(CommandSearch.maximumFieldCharacters)), kind: .clipboard)
        }
        measure { _ = CommandSearch.results(entries, query: "agac zzz") }
    }
}
