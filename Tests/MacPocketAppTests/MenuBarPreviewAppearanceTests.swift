import XCTest
@testable import MacPocketApp

final class MenuBarPreviewAppearanceTests: XCTestCase {
    func testTheAppearanceChoicesReadAsAppearancesInEnglish() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/en.lproj/Localizable.strings")
        let english = try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: String])
        let titles = MenuBarPreviewAppearance.allCases.map { english[$0.title.key] }
        XCTAssertEqual(titles, ["System", "Light", "Dark"])
    }
}
