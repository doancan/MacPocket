import MacPocketTestSupport
import XCTest

final class TemporaryDefaultsTests: XCTestCase {
    func testStoreLivesOutsideUserPreferencesAndIsDeletedOnRemove() throws {
        let store = try TemporaryDefaults()
        store.defaults.set(42, forKey: "value")
        XCTAssertTrue(store.defaults.synchronize())
        let preferences = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        XCTAssertFalse(FileManager.default.fileExists(atPath: preferences.appendingPathComponent(store.suiteName + ".plist").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.suiteName + ".plist"), "the plist sits in the store's own folder")
        XCTAssertEqual(try store.reopen().integer(forKey: "value"), 42)
        try store.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: (store.suiteName as NSString).deletingLastPathComponent))
    }

    func testEachStoreStartsEmpty() throws {
        let first = temporaryDefaults(), second = temporaryDefaults()
        first.set(true, forKey: "flag")
        XCTAssertNil(second.object(forKey: "flag"))
    }

    /// A named suite writes a plist into ~/Library/Preferences that outlives the test; tests use
    /// `temporaryDefaults()` or `TemporaryDefaults` instead.
    func testNoTestOpensANamedSuite() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(source.contains("(suiteName: \""), "\(file.lastPathComponent) names a suite in the user's preferences")
        }
    }
}
