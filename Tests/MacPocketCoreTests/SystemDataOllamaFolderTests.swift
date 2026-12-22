import Foundation
import Testing
@testable import MacPocketCore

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
        // Real bytes: the unexplained-folder scan compares allocated sizes, so a sparse file would stay under the threshold.
        try Data(count: Int(Self.modelBytes)).write(to: blobs.appending(path: "sha256-model"))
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
