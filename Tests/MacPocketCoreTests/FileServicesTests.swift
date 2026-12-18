import XCTest
@testable import MacPocketCore

final class FileServicesTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-tests-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try canonicalFileURL(root)
    }
    private func file(_ url: URL, _ contents: String) throws { try Data(contents.utf8).write(to: url) }

    func testTrashRejectsChangedFilesAndOutOfScopeItems() throws {
        let root = try fixture()
        let url = root.appendingPathComponent("item")
        try file(url, "old")
        let identity = try FileIdentity.read(url)
        try file(url, "new value")
        XCTAssertThrowsError(try FileTrashRequest(url: url, identity: identity, root: root).validate())
        let other = try fixture()
        XCTAssertThrowsError(try FileTrashRequest(url: url, identity: .read(url), root: other).validate())
    }

    /// A folder's own identity changes only with its direct children; a request that names the time of its scan
    /// also refuses a folder with anything newer deeper inside.
    func testAFolderChangedDeepInsideSinceTheScanIsRefused() throws {
        let root = try fixture()
        let folder = root.appendingPathComponent("folder")
        let deep = folder.appendingPathComponent("sub/deep")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try file(deep.appendingPathComponent("old"), "old")
        let past = Date().addingTimeInterval(-120)
        for url in [deep.appendingPathComponent("old"), deep, deep.deletingLastPathComponent(), folder] {
            try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: url.path)
        }
        let scannedAt = Date().addingTimeInterval(-60)
        let request = FileTrashRequest(url: folder, identity: try .read(folder), root: root, unchangedSince: scannedAt)
        XCTAssertNoThrow(try request.validate(), "nothing inside is newer than the scan")

        try file(deep.appendingPathComponent("new"), "saved after the scan")
        XCTAssertEqual(try FileIdentity.read(folder), request.identity, "the folder itself looks unchanged")
        XCTAssertThrowsError(try request.validate()) { XCTAssertEqual($0 as? FileServiceError, .changed) }
    }

    func testTheFailureSummaryCountsAndNamesWhatStayed() {
        XCTAssertNil(FileTrashResult.failureSummary([]))
        XCTAssertEqual(FileTrashResult.failureSummary([("a.bin", "denied")]), "a.bin: denied")
        let five = ["a", "b", "c", "d", "e"].map { (name: "\($0).bin", reason: "changed") }
        let lines = FileTrashResult.failureSummary(five)?.components(separatedBy: "\n")
        XCTAssertEqual(lines?.count, 5)
        XCTAssertEqual(lines?.first, "5 öğe kaldırılamadı:")
        XCTAssertEqual(lines?[1], "a.bin: changed")
        XCTAssertEqual(lines?.last, "… ve 2 öğe daha")
    }

    func testReplacedParentSymlinkCannotEscapeApprovedScope() throws {
        let root = try fixture()
        let folder = root.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let item = folder.appendingPathComponent("item")
        try file(item, "owned")
        let request = FileTrashRequest(url: item, identity: try .read(item), root: root)
        try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("original"))
        let outside = try fixture()
        try file(outside.appendingPathComponent("item"), "outside")
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: outside)
        XCTAssertThrowsError(try request.validate())
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("item"), encoding: .utf8), "outside")
    }

    func testProtectedRootsCannotBeTrashed() throws {
        let root = URL(fileURLWithPath: "/")
        XCTAssertThrowsError(try FileTrashRequest(url: root, identity: .read(root), root: root).validate())
    }

    func testPartialTrashResultRetainsPerItemFailure() async throws {
        let root = try fixture()
        let first = root.appendingPathComponent("a"), second = root.appendingPathComponent("b")
        try file(first, "a")
        try file(second, "b")
        let service = FileTrashService { url in
            if url.lastPathComponent == "b" { throw FileServiceError.unreadable }
            let target = url.appendingPathExtension("moved")
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
        let result = await service.trash([.init(url: first, identity: try .read(first), root: root),
                                          .init(url: second, identity: try .read(second), root: root)])
        XCTAssertNotNil(result[0].trashURL)
        XCTAssertNotNil(result[1].error)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }
}
