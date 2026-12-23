import XCTest

final class EnglishPluralStringsTests: XCTestCase {
    private var bundle: Bundle!

    override func setUpWithError() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/en.lproj")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EnglishPlurals-" + UUID().uuidString, isDirectory: true)
        let lproj = root.appendingPathComponent("en.lproj", isDirectory: true)
        try FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
        for name in ["Localizable.strings", "Localizable.stringsdict"] {
            try FileManager.default.copyItem(at: resources.appendingPathComponent(name), to: lproj.appendingPathComponent(name))
        }
        bundle = try XCTUnwrap(Bundle(path: root.path))
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    }

    private func english(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: bundle.localizedString(forKey: key, value: nil, table: nil), locale: Locale(identifier: "en"), arguments: arguments)
    }

    func testTasksSelectedAgreesWithTheCount() {
        XCTAssertEqual(english("%lld görev seçili", 1), "1 task selected")
        XCTAssertEqual(english("%lld görev seçili", 3), "3 tasks selected")
    }

    func testCountsBesideAHeadingAgreeWithTheCount() {
        for (key, one, other) in [("%lld olay", "1 event", "2 events"), ("%lld cihaz", "1 device", "2 devices"), ("%lld ping", "1 ping", "2 pings"),
                                  ("%lld farklı üretici", "1 manufacturer", "2 manufacturers"), ("%lld süreç", "1 process", "2 processes"),
                                  ("%lld öğe kaldırılamadı:", "1 item couldn’t be removed:", "2 items couldn’t be removed:")] {
            XCTAssertEqual(english(key, 1), one)
            XCTAssertEqual(english(key, 2), other)
        }
    }

    func testOpenFilesWarningAgreesWithTheCount() {
        let key = "Önce diski çıkar: %lld açık dosya var. Çekersen kaydedilmemiş veri kaybolabilir."
        XCTAssertEqual(english(key, 1), "Eject the disk first: 1 file is open. Unplugging now can lose unsaved data.")
        XCTAssertEqual(english(key, 2), "Eject the disk first: 2 files are open. Unplugging now can lose unsaved data.")
    }

    func testRemovalSummariesAgreeWithTheCount() {
        let deleted = "%lld öğe kalıcı olarak silindi (%@). Alan hemen açıldı; işlem geri alınamaz."
        XCTAssertEqual(english(deleted, 1, "2 MB"), "Permanently deleted 1 item (2 MB). The space is free now; this cannot be undone.")
        XCTAssertTrue(english(deleted, 4, "2 MB").hasPrefix("Permanently deleted 4 items (2 MB)."))
        let trashed = "%lld öğe Çöp Sepeti’ne taşındı (%@). Finder’daki Çöp Sepeti’nden geri alabilirsin; alan Çöp Sepeti boşaltılınca açılır."
        XCTAssertTrue(english(trashed, 1, "2 MB").hasPrefix("Moved to Trash: 1 item (2 MB)."))
        XCTAssertTrue(english(trashed, 4, "2 MB").hasPrefix("Moved to Trash: 4 items (2 MB)."))
    }
}
