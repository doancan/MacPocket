import Foundation
import Testing
@testable import MacPocketCore

/// A non-root user cannot set `SF_RESTRICTED`, so these tests feed the flags in instead.
@Suite struct SystemDataProtectionTests {
    private let restricted = UInt32(SF_RESTRICTED)
    private let dataVault = UInt32(UF_DATAVAULT)

    private func makeRoot() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-protect-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in root: URL, bytes: Int) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    /// Flags as `lstat` would report them for a folder holding one SIP-restricted and one data-vault child.
    private func flagReader(root: URL) -> SystemDataProtection.FlagReader {
        let restrictedPath = root.appending(path: "com.apple.restricted").path
        let vaultPath = root.appending(path: "com.apple.vault").path
        let restricted = self.restricted, dataVault = self.dataVault
        return { path in
            switch path {
            case restrictedPath: restricted
            case vaultPath: dataVault | UInt32(UF_HIDDEN)
            default: UInt32(UF_HIDDEN)   // an unrelated flag never counts as protection
            }
        }
    }

    @Test func onlyRestrictedAndDataVaultFlagsMarkAnEntryProtected() {
        #expect(SystemDataProtection.isProtected(flags: restricted))
        #expect(SystemDataProtection.isProtected(flags: dataVault))
        #expect(SystemDataProtection.isProtected(flags: restricted | dataVault | UInt32(UF_HIDDEN)))
        #expect(!SystemDataProtection.isProtected(flags: 0))
        #expect(!SystemDataProtection.isProtected(flags: UInt32(UF_HIDDEN) | UInt32(UF_NODUMP) | UInt32(SF_ARCHIVED)))
    }

    @Test func protectedChildrenAreFoundAmongDirectChildrenOnly() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("com.apple.restricted/a.bin", in: root, bytes: 10)
        try write("com.apple.vault/b.bin", in: root, bytes: 10)
        try write("Normal/c.bin", in: root, bytes: 10)
        let found = SystemDataProtection.protectedChildren(of: root.path, flags: flagReader(root: root))
        #expect(found == [root.appending(path: "com.apple.restricted").path, root.appending(path: "com.apple.vault").path])
    }

    @Test func realFilesAreNeverProtectedAndMissingFoldersYieldNothing() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("a.bin", in: root, bytes: 10)
        #expect(SystemDataProtection.protectedChildren(of: root.path).isEmpty)
        #expect(SystemDataProtection.protectedChildren(of: root.path + "/missing").isEmpty)
    }

    @Test func removalNeverRequestsProtectedChildren() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("com.apple.restricted/a.bin", in: root, bytes: 10)
        try write("com.apple.vault/b.bin", in: root, bytes: 10)
        try write("Normal/c.bin", in: root, bytes: 10)
        try write("loose.bin", in: root, bytes: 10)
        let item = SystemDataItem(id: "sys.libraryCaches", group: .system, title: "t", detail: "", safety: .review,
                                  regeneration: .rebuildsLocally, paths: [root.path], sizeBytes: 1, action: .removeContents)
        let names = SystemDataRemover.requests(for: item, now: Date(), flags: flagReader(root: root)).map { $0.url.lastPathComponent }
        #expect(names == ["Normal", "loose.bin"])
    }

    @Test func sizingLeavesOutProtectedChildren() async throws {
        let systemRoot = try makeRoot()
        defer { try? FileManager.default.removeItem(at: systemRoot) }
        let caches = systemRoot.appending(path: "Library/Caches", directoryHint: .isDirectory)
        try write("com.apple.restricted/a.bin", in: caches, bytes: 3_000_000)
        try write("com.apple.vault/b.bin", in: caches, bytes: 3_000_000)
        try write("Normal/c.bin", in: caches, bytes: 1_000_000)
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }

        func sizeOfLibraryCaches(flags: @escaping SystemDataProtection.FlagReader) async -> SystemDataItem? {
            var environment = SystemDataEnvironment(home: home, systemRoot: systemRoot, temporaryDirectory: home, run: { _, _ in nil }, capacity: { nil })
            environment.fileFlags = flags
            var item: SystemDataItem?
            for await event in SystemDataScanner(environment: environment, maximumDuration: 60).scan() {
                if case .finished(let report) = event { item = report.items.first { $0.id == "sys.libraryCaches" } }
            }
            return item
        }

        let unfiltered = try #require(await sizeOfLibraryCaches(flags: { _ in 0 }))
        let filtered = try #require(await sizeOfLibraryCaches(flags: flagReader(root: caches)))
        #expect(unfiltered.sizeBytes >= 7_000_000)
        #expect(filtered.sizeBytes >= 1_000_000 && filtered.sizeBytes < 2_000_000)
    }
}
