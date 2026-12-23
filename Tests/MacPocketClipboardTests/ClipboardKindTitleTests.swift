import XCTest

/// "Bağlantı" also names network connections, so the clipboard's link kind has a key of its own.
final class ClipboardKindTitleTests: XCTestCase {
    func testTheLinkKindIsCalledLinkInEnglish() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Resources/en.lproj/Localizable.strings")
        let english = try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: String])
        XCTAssertEqual(english["clipboard.kind.link"], "Link")
        XCTAssertEqual(english["Bağlantı"], "Connection")
    }
}
