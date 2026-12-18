import Foundation
import Testing
@testable import MacPocketCore

/// Coding session logs go, the memory notes Claude Code keeps next to them never do.
@Suite struct SystemDataCodingSessionsTests {
    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-sessions-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in root: URL, bytes: Int = 40_000) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: file)
    }

    /// Dates every file and folder under `root` `days` back, so only what is written afterwards reads as in use.
    private func age(_ root: URL, days: Int = 10) throws {
        let date = Date().addingTimeInterval(-Double(days) * 86_400)
        let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: []))
        var paths = [root]
        for case let url as URL in walker { paths.append(url) }
        for url in paths.reversed() where lstatIdentity(url.path)?.isSymbolicLink != true {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
    }

    private func exists(_ relative: String, in root: URL) -> Bool { lstatIdentity(root.appending(path: relative).path) != nil }

    private var probe: SystemDataProbe { SystemDataCatalog.probes().first { $0.id == "ai.codingSessions" }! }

    private func measure(home: URL) async -> SystemDataItem? {
        let env = SystemDataEnvironment(home: home, systemRoot: home, temporaryDirectory: home.appending(path: "tmp"),
                                        toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        return await SystemDataScanner.measure(probe, env: env, control: StorageScanControl(maximumDuration: 30), links: HardLinkRegistry(),
                                               completeness: ScanCompleteness())
    }

    /// Two projects, one with memory notes; a Codex session; notes elsewhere reached only through a link.
    private func sessions(in home: URL, outside: URL) throws {
        try write(".claude/projects/-Users-me-app/1111.jsonl", in: home)
        try write(".claude/projects/-Users-me-app/1111/subagents/a.jsonl", in: home)
        try write(".claude/projects/-Users-me-app/memory/MEMORY.md", in: home, bytes: 300_000)
        try write(".claude/projects/-Users-me-app/memory/rules.md", in: home, bytes: 2_000)
        try write(".claude/projects/-Users-me-old/2222.jsonl", in: home)
        try write(".claude/projects/-Users-me-caps/4444.jsonl", in: home)
        try write(".claude/projects/-Users-me-caps/Memory/notes.md", in: home, bytes: 2_000)
        try write(".codex/sessions/2026/12/01/rollout.jsonl", in: home)
        try write("notes/MEMORY.md", in: outside)
        try FileManager.default.createDirectory(at: home.appending(path: ".claude/projects/-Users-me-linked"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appending(path: ".claude/projects/-Users-me-linked/memory"),
                                                   withDestinationURL: outside.appending(path: "notes"))
        try age(home)
    }

    @Test func theRowWarnsThatSessionsCannotBeResumedAndKeepsMemory() {
        #expect(probe.action == .removeContentsKeepingNested("memory"))
        #expect(probe.warning?.contains("--resume") == true)
    }

    @Test func memoryNotesAreLeftOutOfTheSize() async throws {
        let home = try makeHome(), outside = try makeHome()
        defer { try? FileManager.default.removeItem(at: home); try? FileManager.default.removeItem(at: outside) }
        try sessions(in: home, outside: outside)
        let item = try #require(await measure(home: home))
        // Five 40 kB logs; the 300 kB memory note would dominate the total if it were counted.
        #expect(item.sizeBytes >= 200_000)
        #expect(item.sizeBytes < 300_000)
    }

    @Test func removalDeletesSessionsAndKeepsEveryMemoryFolderByteForByte() async throws {
        let home = try makeHome(), outside = try makeHome()
        defer { try? FileManager.default.removeItem(at: home); try? FileManager.default.removeItem(at: outside) }
        try sessions(in: home, outside: outside)
        let note = try Data(contentsOf: home.appending(path: ".claude/projects/-Users-me-app/memory/MEMORY.md"))
        let item = try #require(await measure(home: home))
        let outcomes = await SystemDataRemover(runCommand: { _, _ in (0, "") })
            .remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcomes.first?.status == .removed, "\(outcomes.first?.error ?? "")")

        #expect(!exists(".claude/projects/-Users-me-app/1111.jsonl", in: home))
        #expect(!exists(".claude/projects/-Users-me-app/1111", in: home))
        #expect(!exists(".claude/projects/-Users-me-old", in: home))
        #expect(!exists(".codex/sessions/2026", in: home))
        #expect(try Data(contentsOf: home.appending(path: ".claude/projects/-Users-me-app/memory/MEMORY.md")) == note)
        #expect(exists(".claude/projects/-Users-me-app/memory/rules.md", in: home))
        #expect(!exists(".claude/projects/-Users-me-caps/4444.jsonl", in: home))
        #expect(exists(".claude/projects/-Users-me-caps/Memory/notes.md", in: home))
        // The linked notes folder stays a link, and what it points to is untouched.
        #expect(lstatIdentity(home.appending(path: ".claude/projects/-Users-me-linked/memory").path)?.isSymbolicLink == true)
        #expect(exists("notes/MEMORY.md", in: outside))
    }

    @Test func aMemoryFolderCreatedAfterTheScanIsKeptToo() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".claude/projects/-Users-me-new/3333.jsonl", in: home)
        try age(home)
        let item = try #require(await measure(home: home))
        try write(".claude/projects/-Users-me-new/memory/MEMORY.md", in: home, bytes: 100)
        _ = await SystemDataRemover(runCommand: { _, _ in (0, "") }).remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(!exists(".claude/projects/-Users-me-new/3333.jsonl", in: home))
        #expect(exists(".claude/projects/-Users-me-new/memory/MEMORY.md", in: home))
    }

    /// A CLI appends to its transcript and closes it, so a session open in a terminal shows only as a recent change.
    @Test func aSessionChangedInTheLastDayIsKeptAndItsOldSiblingsGo() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".claude/projects/-Users-me-app/old.jsonl", in: home)
        try write(".claude/projects/-Users-me-app/old/subagents/a.jsonl", in: home)
        try write(".claude/projects/-Users-me-quiet/q.jsonl", in: home)
        try write(".codex/sessions/2026/11/02/rollout.jsonl", in: home)
        try age(home)
        try write(".claude/projects/-Users-me-app/live.jsonl", in: home)
        try write(".claude/projects/-Users-me-app/live/subagents/b.jsonl", in: home)
        try write(".codex/sessions/2026/12/18/rollout.jsonl", in: home)

        let item = try #require(await measure(home: home))
        // Four old 40 kB logs; the three live ones are not offered.
        #expect(item.sizeBytes >= 160_000 && item.sizeBytes < 240_000, "\(item.sizeBytes)")
        let outcomes = await SystemDataRemover(runCommand: { _, _ in (0, "") }).remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcomes.first?.status == .removed, "\(outcomes.first?.error ?? "")")

        #expect(exists(".claude/projects/-Users-me-app/live.jsonl", in: home))
        #expect(exists(".claude/projects/-Users-me-app/live/subagents/b.jsonl", in: home))
        #expect(!exists(".claude/projects/-Users-me-app/old.jsonl", in: home))
        #expect(!exists(".claude/projects/-Users-me-app/old", in: home))
        #expect(!exists(".claude/projects/-Users-me-quiet", in: home))
        #expect(exists(".codex/sessions/2026/12/18/rollout.jsonl", in: home))
        #expect(!exists(".codex/sessions/2026/11", in: home))
    }

    /// A session is its transcript and the folder of the same name beside it (tool results, subagents); the
    /// newer of the two decides, so an open session never loses half of itself.
    @Test(arguments: [true, false])
    func aSessionsTranscriptAndFolderStayTogether(transcriptIsFresh: Bool) async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let project = ".claude/projects/-Users-me-app/"
        try write(project + "gone.jsonl", in: home)
        try write(project + (transcriptIsFresh ? "live/tool-results/r.txt" : "live.jsonl"), in: home)
        try age(home)
        try write(project + (transcriptIsFresh ? "live.jsonl" : "live/subagents/b.jsonl"), in: home)

        let item = try #require(await measure(home: home))
        // Only the old 40 kB transcript is offered.
        #expect(item.sizeBytes >= 40_000 && item.sizeBytes < 80_000, "\(item.sizeBytes)")
        _ = await SystemDataRemover(runCommand: { _, _ in (0, "") }).remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(exists(project + "live.jsonl", in: home))
        #expect(exists(project + (transcriptIsFresh ? "live/tool-results/r.txt" : "live/subagents/b.jsonl"), in: home))
        #expect(!exists(project + "gone.jsonl", in: home))
    }

    @Test func thePlanSaysTheMemoryFoldersStay() throws {
        let item = SystemDataItem(id: "ai.codingSessions", group: .aiModels, title: "t", detail: "", safety: .review, regeneration: .doesNotReturn,
                                  paths: ["/Users/me/.claude/projects"], sizeBytes: 1, action: .removeContentsKeepingNested("memory"))
        let line = try #require(SystemDataRemovalPlanner.preview(items: [item], mode: .deletePermanently, home: URL(fileURLWithPath: "/Users/me")).lines.first)
        #expect(line.operations.count == 1)
        #expect(line.operations[0].contains("memory"))
        #expect(!line.operations[0].contains("rm -rf"))
        #expect(line.operations.joined().contains("24"))
    }
}
