import Darwin
import Foundation
import Testing
@testable import MacPocketCore

/// The weekly temporary-files clean leaves alone what a running app still listens on and what the Metro row owns.
@Suite struct TemporaryFolderRulesTests {
    /// A short folder name: a socket's whole path must fit in 104 bytes.
    private func fixture() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "s-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ name: String, in directory: URL, bytes: Int = 1_024) throws {
        let file = directory.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    private func age(_ url: URL, days: Int) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days) * 86_400)], ofItemAtPath: url.path)
    }

    /// A listening Unix socket, as an app's single-instance or helper socket; close the returned descriptor.
    private func listen(at url: URL) throws -> Int32 {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(descriptor >= 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8)
        try #require(path.count < MemoryLayout.size(ofValue: address.sun_path))
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in path.enumerated() { raw[index] = byte }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        try #require(bound == 0)
        try #require(Darwin.listen(descriptor, 1) == 0)
        return descriptor
    }

    @Test func anOldFolderWithASocketAndTheMetroCacheAreLeftAlone() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appending(path: "app", directoryHint: .isDirectory)
        let socketFile = try listen(at: app.appending(path: "s"))
        defer { close(socketFile) }
        let loose = try listen(at: root.appending(path: "l"))
        defer { close(loose) }
        try write("old.bin", in: root)
        try write("metro-cache/x.bin", in: root)
        for name in ["app/s", "app", "l", "old.bin", "metro-cache/x.bin", "metro-cache"] { try age(root.appending(path: name), days: 10) }

        let item = SystemDataItem(id: "temp.user", group: .temporary, title: "t", detail: "", safety: .review, regeneration: .rebuildsLocally,
                                  paths: [root.path], sizeBytes: 1, action: .removeContentsOlderThan(days: 3))
        _ = await SystemDataRemover(runCommand: { _, _ in (0, "") }, runningAppName: { _ in nil })
            .remove([item], mode: .deletePermanently, administratorPrompt: "x")

        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)) == ["app", "l", "metro-cache"])
        #expect(FileManager.default.fileExists(atPath: app.appending(path: "s").path))
    }

    @Test func theRowDoesNotCountWhatTheCleanLeaves() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let socketFile = try listen(at: root.appending(path: "app/s"))
        defer { close(socketFile) }
        try write("app/big.bin", in: root, bytes: 3_000_000)
        try write("old.bin", in: root, bytes: 3_000_000)
        for name in ["app/s", "app/big.bin", "app", "old.bin"] { try age(root.appending(path: name), days: 10) }

        let measured = SystemDataScanner.measureChildren(of: root.path, olderThan: Date().addingTimeInterval(-3 * 86_400),
                                                         control: StorageScanControl(), links: HardLinkRegistry(),
                                                         excluding: TemporaryFolderRules.isLeftAlone)
        #expect(measured.allocatedBytes >= 3_000_000 && measured.allocatedBytes < 6_000_000)
    }

    @Test func aFolderThatCannotBeReadIsLeftAlone() throws {
        let root = try fixture()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appending(path: "locked").path)
            try? FileManager.default.removeItem(at: root)
        }
        try write("locked/inner/x.bin", in: root)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.appending(path: "locked").path)
        #expect(TemporaryFolderRules.isLeftAlone(root.appending(path: "locked").path))
        try write("plain/x.bin", in: root)
        #expect(!TemporaryFolderRules.isLeftAlone(root.appending(path: "plain").path))
        #expect(!TemporaryFolderRules.isLeftAlone(root.appending(path: "plain/x.bin").path))
    }
}
