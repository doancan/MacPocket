import Foundation
import Testing
@testable import MacPocketCore

/// Gives a new file `bytes` of allocated disk without writing them. The unexplained-folder scan compares allocated
/// sizes, so a sparse file would stay under its threshold, and writing hundreds of megabytes would make these
/// tests slow.
private func reserveDisk(_ bytes: Int64, at url: URL) throws {
    let descriptor = open(url.path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { close(descriptor) }
    var store = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: bytes, fst_bytesalloc: 0)
    guard fcntl(descriptor, F_PREALLOCATE, &store) == 0, ftruncate(descriptor, bytes) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/// `~/.ollama` holds the models the Ollama rows remove one by one, plus Ollama's key pair and history. The
/// unexplained-folder scan must not count it again or offer to delete it whole.
@Suite struct SystemDataOllamaFolderTests {
    private struct Fixture {
        let root: URL
        var home: URL { root.appending(path: "home", directoryHint: .isDirectory) }
        var tools: URL { root.appending(path: "tools", directoryHint: .isDirectory) }
        var ollamaFolder: String { home.appending(path: ".ollama").path }
    }

    private static let modelName = "llama3:latest"
    private static let modelBytes = SystemDataScanner.homeFolderThreshold + 1_000_000

    private func makeFixture() throws -> Fixture {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let fixture = Fixture(root: URL(fileURLWithPath: base).appending(path: "system-data-ollama-\(UUID().uuidString)", directoryHint: .isDirectory))
        let blobs = fixture.home.appending(path: ".ollama/models/blobs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fixture.home.appending(path: "tmp"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fixture.tools, withIntermediateDirectories: true)
        try reserveDisk(Self.modelBytes, at: blobs.appending(path: "sha256-model"))
        try Data("private key".utf8).write(to: fixture.home.appending(path: ".ollama/id_ed25519"))
        return fixture
    }

    private func installOllama(in fixture: Fixture) throws -> String {
        let path = fixture.tools.appending(path: "ollama").path
        try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    private func scan(_ fixture: Fixture, ollama: String?) async -> [SystemDataItem] {
        let listing = "NAME             ID              SIZE      MODIFIED\n\(Self.modelName)    365c0bd3c000    501 MB    2 weeks ago\n"
        let environment = SystemDataEnvironment(
            home: fixture.home, systemRoot: fixture.root.appending(path: "system", directoryHint: .isDirectory),
            temporaryDirectory: fixture.home.appending(path: "tmp"), toolSearchPaths: [fixture.tools.path],
            externalVolumes: { [] }, run: { executable, arguments in executable == ollama && arguments == ["list"] ? listing : nil },
            capacity: { nil })
        var items: [SystemDataItem] = []
        for await event in SystemDataScanner(environment: environment).scan() { if case .finished(let report) = event { items = report.items } }
        return items
    }

    private func rowsReaching(_ folder: String, in items: [SystemDataItem]) -> [SystemDataItem] {
        items.filter { $0.paths.contains { $0 == folder || $0.hasPrefix(folder + "/") } }
    }

    @Test func theModelsAreCountedOnceAndTheFolderIsNotOfferedWhole() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let items = await scan(fixture, ollama: try installOllama(in: fixture))

        let model = try #require(items.first { $0.id == "ollama.\(Self.modelName)" })
        #expect(model.sizeBytes == 501_000_000)
        #expect(model.action == .run(SystemDataCommand(fixture.tools.appending(path: "ollama").path, ["rm", Self.modelName])))
        #expect(rowsReaching(fixture.ollamaFolder, in: items).isEmpty, "the model rows already explain the folder; no second row counts or deletes it")
    }

    /// Without the tool nothing can remove a model the way Ollama expects, and deleting the folder would also take
    /// Ollama's key pair: the folder is never an unexplained folder to delete.
    @Test func withoutOllamaTheFolderIsStillNotOfferedForRemoval() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let items = await scan(fixture, ollama: nil)

        #expect(!items.contains { $0.id.hasPrefix("ollama.") })
        #expect(rowsReaching(fixture.ollamaFolder, in: items).isEmpty)
    }
}

/// Rancher Desktop and Podman keep their machines' disks (every image, container and volume) in these folders; the
/// Docker rows explain what is inside them, and the folders are never offered whole as unexplained ones.
@Suite struct SystemDataContainerMachineFolderTests {
    @Test(arguments: [("Library/Application Support/rancher-desktop/lima/0", SystemDataScanner.libraryFolderThreshold),
                      (".local/share/containers/podman/machine", SystemDataScanner.homeFolderThreshold)])
    func aMachineFolderIsNotOfferedAsAnUnexplainedFolder(_ disk: String, threshold: Int64) async throws {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "system-data-machines-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        let folder = home.appending(path: disk, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        try reserveDisk(threshold + 1_000_000, at: folder.appending(path: "diffdisk"))
        let environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system", directoryHint: .isDirectory),
                                                temporaryDirectory: home.appending(path: "tmp"), toolSearchPaths: [],
                                                externalVolumes: { [] }, run: { _, _ in nil }, capacity: { nil })
        var items: [SystemDataItem] = []
        for await event in SystemDataScanner(environment: environment).scan() { if case .finished(let report) = event { items = report.items } }

        let offered = items.filter { $0.isRemovable && SystemDataScanner.touches($0, [folder.path]) }
        #expect(offered.isEmpty, "no row offers the machine's disk for removal: \(offered.map(\.id))")
    }
}
