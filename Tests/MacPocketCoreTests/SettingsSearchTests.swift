import XCTest
@testable import MacPocketCore

final class SettingsSearchTests: XCTestCase {
    private func ids(_ items: [SettingsSearchItem], _ query: String) -> [String] {
        CommandSearch.results(items.map { $0.searchEntry(page: "Genel") }, query: query).map(\.id)
    }

    func testTurkishLettersFoldBothWaysAndIgnoreCase() {
        let items = [SettingsSearchItem(id: "shortcuts", section: "Kısayollar", title: "Kısayollar"),
                     SettingsSearchItem(id: "monitoring", section: "İzleme", title: "İzleme aralığı")]
        for query in ["kisayol", "KISAYOL", "Kısayol", "KıSAYOL"] {
            XCTAssertEqual(ids(items, query), ["setting:shortcuts"], query)
        }
        for query in ["izleme", "İZLEME", "IZLEME", "ızleme"] {
            XCTAssertEqual(ids(items, query), ["setting:monitoring"], query)
        }
    }

    func testTitlePrefixAndWordStartsRankBeforeContainsAndSynonyms() {
        let items = [SettingsSearchItem(id: "synonym", section: "Bölüm", title: "Dock’ta göster", keywords: "yenileme"),
                     SettingsSearchItem(id: "contains", section: "Bölüm", title: "Ön yüklemeliyenileme"),
                     SettingsSearchItem(id: "word", section: "Bölüm", title: "Otomatik yenileme"),
                     SettingsSearchItem(id: "prefix", section: "Bölüm", title: "Yenileme aralığı")]
        XCTAssertEqual(ids(items, "yenile"), ["setting:prefix", "setting:word", "setting:contains", "setting:synonym"])
    }

    func testTheSectionAndPageAreSearchedAndShownAsThePath() {
        let item = SettingsSearchItem(id: "dock", section: "Dock ve Menü Çubuğu", title: "Dock’ta göster")
        let entry = item.searchEntry(page: "Genel")
        XCTAssertEqual(entry.kind, .setting)
        XCTAssertEqual(entry.subtitle, "Genel › Dock ve Menü Çubuğu")
        XCTAssertEqual(CommandSearch.results([entry], query: "menu cubugu").map(\.id), ["setting:dock"])
        XCTAssertEqual(CommandSearch.results([entry], query: "genel dock").map(\.id), ["setting:dock"])
        XCTAssertEqual(SettingsSearchItem(id: "page", section: "", title: "Genel").searchEntry(page: "Ayarlar").subtitle, "Ayarlar")
        XCTAssertEqual(SettingsSearchItem(id: "preset", section: "Modüller", title: "Hazır ayar").searchEntry(page: "Modüller").subtitle,
                       "Modüller", "a section named like its page is not repeated")
    }

    func testALocalizableItemIsFoundByItsSourceKeyAndItsTranslation() {
        let item = SettingsSearchItem("dock", section: "Dock ve Menü Çubuğu", title: "Dock’ta göster")
        XCTAssertEqual(item.sourceKeys, ["Dock’ta göster", "Dock ve Menü Çubuğu"])
        let entry = item.searchEntry(page: "General", translations: ["Show in Dock", "Dock and Menu Bar"])
        XCTAssertEqual(CommandSearch.results([entry], query: "show in dock").map(\.id), ["setting:dock"])
        XCTAssertEqual(CommandSearch.results([entry], query: "dock’ta goster").map(\.id), ["setting:dock"])
    }

    func testAnInternalStringKeyIsNotSearchedButItsSourceTextIs() {
        let section = LocalizedStringResource("Settings.startupSection", defaultValue: "Başlangıç")
        let item = SettingsSearchItem("launch", section: section, title: "Açılış sayfası")
        XCTAssertEqual(item.sourceKeys, ["Açılış sayfası", "Settings.startupSection"])
        XCTAssertEqual(ids([item], "startupsection"), [])
        XCTAssertEqual(ids([item], "baslangic"), ["setting:launch"])
    }

    func testSettingsKeepTheirOwnKindAndIDs() {
        let entry = SettingsSearchItem(id: "clipboard", section: "Modüller", title: "Pano").searchEntry(page: "Ayarlar")
        let tool = CommandSearchEntry(id: "tool:clipboard", title: "Pano", kind: .tool)
        XCTAssertEqual(CommandSearch.results([tool, entry], query: "pano").map(\.id), ["tool:clipboard", "setting:clipboard"],
                       "a tool and a setting with the same name both stay; the tool keeps its place")
        XCTAssertEqual(CommandSearch.results([tool, entry], query: "pano", kind: .setting).map(\.id), ["setting:clipboard"])
    }
}
