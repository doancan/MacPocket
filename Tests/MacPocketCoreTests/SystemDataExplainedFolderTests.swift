import Foundation
import Testing
@testable import MacPocketCore

/// A report saved by an older version can offer a folder as unexplained that a newer scan explains (and so never
/// offers whole). Such a row is dropped when the report is restored and refused if it still reaches the remover.
@Suite struct SystemDataExplainedFolderTests {
    private struct Fixture {
        let root: URL
        var home: URL { root.appending(path: "home", directoryHint: .isDirectory) }
        var system: URL { root.appending(path: "system", directoryHint: .isDirectory) }
        func path(_ relative: String) -> String { home.appending(path: relative).path }
    }

    private func makeFixture() throws -> Fixture {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let fixture = Fixture(root: URL(fileURLWithPath: base).appending(path: "system-data-explained-\(UUID().uuidString)", directoryHint: .isDirectory))
        for folder in [".ollama/models", "big"] {
            try FileManager.default.createDirectory(at: fixture.home.appending(path: folder), withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(at: fixture.system, withIntermediateDirectories: true)
        try Data("private key".utf8).write(to: fixture.home.appending(path: ".ollama/id_ed25519"))
        return fixture
    }

    /// The row an older catch-all made for a folder.
    private func unexplainedRow(_ path: String) -> SystemDataItem {
        SystemDataItem(id: "other." + path, group: .other, title: (path as NSString).lastPathComponent,
                       detail: "", safety: .review, regeneration: .doesNotReturn, paths: [path], sizeBytes: 600_000_000, action: .removeFolder)
    }

    @Test func aRestoredReportDropsAFolderAScanNowExplains() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let explained = SystemDataScanner.explainedLocations(home: fixture.home, systemRoot: fixture.system)
        let ollama = unexplainedRow(fixture.path(".ollama")), big = unexplainedRow(fixture.path("big"))
        let saved = SystemDataReport(scannedAt: Date(), items: [ollama, big], totalBytes: 1, freeBytes: 1, purgeableBytes: 0, complete: true)

        let restored = saved.restored(hidden: [], keptPaths: [], pathExists: { _ in true }, explainedLocations: { explained }).items

        #expect(restored == [big], "only the folder no other row explains is still offered")
    }

    @Test func theRemoverRefusesAFolderAScanNowExplains() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let explained = SystemDataScanner.explainedLocations(home: fixture.home, systemRoot: fixture.system)
        let remover = SystemDataRemover(explainedLocations: { explained })

        let outcome = await remover.remove([unexplainedRow(fixture.path(".ollama"))], mode: .deletePermanently, administratorPrompt: nil)

        #expect(outcome.first?.status == .skipped)
        #expect(outcome.first?.error == SystemDataRemovalError.notRemovable.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: fixture.path(".ollama/id_ed25519")))
    }
}
