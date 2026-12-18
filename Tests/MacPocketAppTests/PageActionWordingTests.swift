import XCTest

/// Page actions read the same everywhere: one verb per action ("Yeniden …" / "… Again") and title case on macOS
/// buttons. The list names the action keys pages share; a new spelling of one of them fails here.
final class PageActionWordingTests: XCTestCase {
    private func english() throws -> [String: String] {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/en.lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: String])
    }

    /// Words English titles keep in lower case.
    private static let minorWords: Set<String> = ["a", "an", "and", "as", "at", "by", "for", "in", "of", "on", "or", "the", "to"]

    private static let actionKeys = [
        "Tara", "Yeniden Tara", "Yeniden Dene", "Yenile", "Durdur", "Klasör Seç…", "Başka Klasör Seç…", "%@ Klasörünü Tara",
        "Ağı Tara", "Bağlantıyı Tanıla", "Yeniden Tanıla", "Listeyi Yenile", "Ağ Adlarını Göster", "Konum Ayarlarını Aç",
    ]

    func testSharedPageActionsAreInTitleCase() throws {
        let english = try english()
        for key in Self.actionKeys {
            let value = try XCTUnwrap(english[key], "\(key) has no English title")
            let words = value.split(separator: " ").map(String.init)
            for (index, word) in words.enumerated() where index == 0 || !Self.minorWords.contains(word) {
                guard let first = word.first, first.isLetter else { continue }
                XCTAssertTrue(first.isUppercase, "“\(value)” (\(key)) is not in title case")
            }
        }
    }

    func testRetiredSpellingsAreGone() throws {
        let english = try english()
        for key in ["Yeniden tara", "Yeniden dene", "Tekrar Dene"] {
            XCTAssertNil(english[key], "use the one spelling of this action instead of “\(key)”")
        }
    }
}
