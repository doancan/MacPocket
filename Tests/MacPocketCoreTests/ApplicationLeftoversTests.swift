import XCTest
@testable import MacPocketCore

final class ApplicationLeftoversTests: XCTestCase {
    func testCandidatesExcludeInstalledAppleSharedAndSymlinks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = root.appendingPathComponent("Library/Caches")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for id in ["com.example.removed", "com.example.installed", "com.example.installed.Helper", "COM.EXAMPLE.Installed-Helper",
                   "com.apple.system", "Shared Vendor"] {
            try FileManager.default.createDirectory(at: cache.appendingPathComponent(id), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: cache.appendingPathComponent("com.example.alias"), withDestinationURL: cache.appendingPathComponent("com.example.removed"))
        let rows = try await ApplicationLeftoverScanner().scan(installedIDs: ["com.example.installed"], home: root).candidates
        XCTAssertEqual(rows.map(\.bundleID), ["com.example.removed"])
        XCTAssertTrue(rows[0].sharedVendor)
        XCTAssertNoThrow(try rows[0].request.validate())
    }

    func testSymlinkedSourceFolderIsNotScanned() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("com.example.removed"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Library"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Library/Caches"), withDestinationURL: outside)
        let rows = try await ApplicationLeftoverScanner().scan(installedIDs: [], home: root).candidates
        XCTAssertTrue(rows.isEmpty)
    }
    func testPreferencesRequiresPlistAndSavedStateRequiresSuffix() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = root.appendingPathComponent("Library/Preferences")
        let state = root.appendingPathComponent("Library/Saved Application State")
        try FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: preferences.appendingPathComponent("com.example.backup.json"))
        try Data().write(to: preferences.appendingPathComponent("com.example.removed.plist"))
        try FileManager.default.createDirectory(at: state.appendingPathComponent("com.example.unrelated"), withIntermediateDirectories: true)
        let rows = try await ApplicationLeftoverScanner().scan(installedIDs: [], home: root).candidates
        XCTAssertEqual(rows.map(\.bundleID), ["com.example.removed"])
    }

    func testAppleGroupPreferencesAndNonBundleNamesAreNotCandidates() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = root.appendingPathComponent("Library/Preferences")
        let caches = root.appendingPathComponent("Library/Caches")
        try FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["group.com.apple.mail", "systemgroup.com.apple.icloud.searchpartyd.sharedsettings", "GROUP.COM.APPLE.Y",
                     "ABCDE12345.com.apple.notes", "COM.APPLE.Upper", "MacPocketTests.menubar.0F8C", "group.com.example.shared",
                     "com.example.removed"] {
            try Data().write(to: preferences.appendingPathComponent(name + ".plist"))
        }
        try FileManager.default.createDirectory(at: caches.appendingPathComponent("main.kts.compiled.cache"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caches.appendingPathComponent("sh.example.tool"), withIntermediateDirectories: true)
        let rows = try await ApplicationLeftoverScanner().scan(installedIDs: [], home: root).candidates
        XCTAssertEqual(rows.map(\.bundleID), ["com.example.removed", "sh.example.tool"])
    }

    func testAFolderThatCannotBeListedIsNamed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let caches = root.appendingPathComponent("Library/Caches"), logs = root.appendingPathComponent("Library/Logs")
        for folder in [caches, logs] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("com.example.removed"), withIntermediateDirectories: true)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: logs.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: logs.path)
            try? FileManager.default.removeItem(at: root)
        }
        let scan = try await ApplicationLeftoverScanner().scan(installedIDs: [], home: root)
        XCTAssertEqual(scan.candidates.map(\.category).count, 1)
        XCTAssertEqual(scan.unreadableFolders, ["Logs"], "folders that do not exist are not a problem")
        XCTAssertEqual(scan.truncatedFolders, [])
    }

    func testAMissingLibraryIsNamed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try await ApplicationLeftoverScanner().scan(installedIDs: [], home: root)
        XCTAssertEqual(scan.unreadableFolders, ["Library"])
    }

    func testAFolderWithMoreItemsThanTheLimitIsNamed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["Caches/com.example.a", "Caches/com.example.b", "Caches/com.example.c", "Logs/com.example.a", "Logs/com.example.b"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Library/" + path), withIntermediateDirectories: true)
        }
        let scan = try await ApplicationLeftoverScanner(folderLimit: 2).scan(installedIDs: [], home: root)
        XCTAssertEqual(scan.candidates.count, 4)
        XCTAssertEqual(scan.truncatedFolders, ["Caches"])
    }
}
