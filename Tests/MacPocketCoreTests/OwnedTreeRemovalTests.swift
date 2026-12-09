import Foundation
import Testing
@testable import MacPocketCore

/// Trees the person owns but a tool wrote read-only (Go's module cache) are removed whole, and nothing outside
/// the item, behind a link or owned by someone else has its permissions changed.
@Suite struct OwnedTreeRemovalTests {
    private func fixture() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "owned-tree-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Gives every folder back its write bit so the fixture can always be cleaned up.
    private func cleanUp(_ url: URL) {
        if let walker = FileManager.default.enumerator(atPath: url.path) {
            for case let relative as String in walker {
                let path = url.appending(path: relative).path
                chflags(path, 0)
                if lstatIdentity(path)?.isDirectory == true { chmod(path, 0o755) }
            }
        }
        chmod(url.path, 0o755)
        try? FileManager.default.removeItem(at: url)
    }

    private func write(_ relative: String, in root: URL, bytes: Int = 4_096) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    private func mode(_ path: String) -> UInt16? { lstatIdentity(path).map { $0.mode & 0o7777 } }

    /// A module folder as Go leaves it: folders and files without write permission.
    private func readOnlyModule(at folder: URL, adding extra: (URL) throws -> Void = { _ in }) throws {
        try write("sub/deep/file.go", in: folder)
        try write("go.mod", in: folder)
        try extra(folder)
        for path in ["sub/deep", "sub", ""] { #expect(chmod(folder.appending(path: path).path, 0o555) == 0) }
    }

    @Test func permanentDeleteRemovesAReadOnlyTreeTheUserOwns() async throws {
        let root = try fixture()
        defer { cleanUp(root) }
        let item = root.appending(path: "mod")
        try readOnlyModule(at: item.appending(path: "github.com/a/b@v1.0.0"))
        let service = FileTrashService(move: { _ in throw FileServiceError.unreadable })
        let results = await service.remove([FileTrashRequest(url: item, identity: try .read(item), root: root)], mode: .deletePermanently)
        #expect(results.count == 1)
        #expect(results.first?.succeeded == true, "\(results.first?.error ?? "")")
        #expect(lstatIdentity(item.path) == nil)
    }

    @Test func aTreeThatStillRefusesReachesTheAdministratorRetryUnchanged() async throws {
        let root = try fixture()
        defer { cleanUp(root) }
        let item = root.appending(path: "mod")
        try readOnlyModule(at: item) { module in
            try write("sub/locked", in: module)
            #expect(chflags(module.appending(path: "sub/locked").path, UInt32(UF_IMMUTABLE)) == 0)
        }
        let request = FileTrashRequest(url: item, identity: try .read(item), root: root)
        let asked = Box()
        let administrator = AdministratorRemover { _ in asked.mark(); return .init(status: 0, output: "", errorOutput: "") }
        let service = FileTrashService(move: { _ in throw FileServiceError.unreadable }, administrator: administrator)
        let results = await service.remove([request], mode: .deletePermanently, administratorPrompt: "x")
        // The item's own mode is put back, so the check before the password prompt still sees the scanned item.
        #expect(asked.marked)
        #expect(mode(item.path) == 0o555)
        #expect(results.first?.succeeded == false)
    }

    @Test func aLinkInsideTheItemIsRemovedButWhatItPointsToKeepsItsMode() throws {
        let root = try fixture(), outside = try fixture()
        defer { cleanUp(root); cleanUp(outside) }
        let target = outside.appending(path: "shared")
        try readOnlyModule(at: target)
        let item = root.appending(path: "cache")
        try readOnlyModule(at: item.appending(path: "module")) { module in
            try FileManager.default.createSymbolicLink(at: module.appending(path: "sub/link"), withDestinationURL: target)
        }
        #expect(chmod(item.path, 0o555) == 0)

        try OwnedTreeAccess.deleteOwned(item)

        #expect(lstatIdentity(item.path) == nil)
        #expect(mode(target.path) == 0o555)
        #expect(mode(target.appending(path: "sub").path) == 0o555)
        #expect(FileManager.default.fileExists(atPath: target.appending(path: "sub/deep/file.go").path))
    }

    @Test func foldersOfAnotherOwnerAreNeverChanged() throws {
        let root = try fixture()
        defer { cleanUp(root) }
        let item = root.appending(path: "cache")
        try readOnlyModule(at: item)
        // Seen as another user's tree, nothing is changed and the permission error stands.
        #expect(try OwnedTreeAccess.grantOwnerAccess(to: item, recursive: true, owner: getuid() + 1) == 0)
        #expect(mode(item.path) == 0o555)
        #expect(throws: (any Error).self) { try OwnedTreeAccess.deleteOwned(item, owner: getuid() + 1) }
        #expect(FileManager.default.fileExists(atPath: item.appending(path: "go.mod").path))
    }

    @Test func movingToTheTrashUnlocksOnlyTheFolderThatMoves() throws {
        let root = try fixture()
        defer { cleanUp(root) }
        let item = root.appending(path: "cache")
        try readOnlyModule(at: item)
        #expect(try OwnedTreeAccess.grantOwnerAccess(to: item, recursive: false) == 1)
        #expect(mode(item.path) == 0o755)
        #expect(mode(item.appending(path: "sub").path) == 0o555)
    }

    @Test func aFileOrLinkIsNeverChanged() throws {
        let root = try fixture()
        defer { cleanUp(root) }
        try write("file", in: root)
        #expect(chmod(root.appending(path: "file").path, 0o444) == 0)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: root.appending(path: "file"))
        #expect(try OwnedTreeAccess.grantOwnerAccess(to: root.appending(path: "file"), recursive: true) == 0)
        #expect(try OwnedTreeAccess.grantOwnerAccess(to: root.appending(path: "link"), recursive: true) == 0)
        #expect(mode(root.appending(path: "file").path) == 0o444)
    }

    @Test func aRemovalThatStopsPartwaySaysWhatIsLeft() async throws {
        let root = try fixture()
        defer { cleanUp(root) }
        let cache = root.appending(path: "cache")
        try write("big/big.bin", in: cache, bytes: 400_000)
        try write("locked/locked.bin", in: cache, bytes: 4_096)
        // An immutable file refuses deletion even for its owner, so the row can only be partly removed.
        #expect(chflags(cache.appending(path: "locked/locked.bin").path, UInt32(UF_IMMUTABLE)) == 0)
        let item = SystemDataItem(id: "cache", group: .packages, title: "cache", detail: "", safety: .review, regeneration: .downloadsAgain,
                                  paths: [cache.path], sizeBytes: 500_000, action: .removeContents)
        let outcome = try #require(await SystemDataRemover(runCommand: { _, _ in (0, "") })
            .remove([item], mode: .deletePermanently, administratorPrompt: nil).first)
        #expect(outcome.status == .failed)
        let reason = try #require(outcome.error)
        #expect(reason.hasPrefix("Kısmen silindi"), "\(reason)")
        #expect(!FileManager.default.fileExists(atPath: cache.appending(path: "big").path))
        #expect(FileManager.default.fileExists(atPath: cache.appending(path: "locked/locked.bin").path))
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func mark() { lock.withLock { value = true } }
    var marked: Bool { lock.withLock { value } }
}
