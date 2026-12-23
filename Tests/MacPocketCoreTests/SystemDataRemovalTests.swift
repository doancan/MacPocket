import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataRemovalTests {
    /// A fresh folder under the per-user temporary directory, the one scope the removal validator accepts for
    /// fixtures.
    private func fixture() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-removal-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ name: String, in directory: URL, bytes: Int = 1_024, age days: Int? = nil) throws {
        let file = directory.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
        if let days {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days) * 86_400)], ofItemAtPath: file.path)
        }
    }

    private func item(_ id: String, paths: [String], action: SystemDataAction, busy: [String] = []) -> SystemDataItem {
        SystemDataItem(id: id, group: .packages, title: id, detail: "", safety: .safe, regeneration: .rebuildsLocally,
                       paths: paths, sizeBytes: 1_024, action: action, busyBundleIDs: busy)
    }

    private func remover(runCommand: @escaping SystemDataRemover.CommandRunner = { _, _ in (0, "") },
                         running: @escaping @Sendable (String) -> String? = { _ in nil }) -> SystemDataRemover {
        SystemDataRemover(runCommand: runCommand, runningAppName: running)
    }

    @Test func removeContentsDeletesChildrenButKeepsTheFolder() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("a/file.bin", in: root)
        try write("b.bin", in: root)
        let result = await remover().remove([item("cache", paths: [root.path], action: .removeContents)], mode: .deletePermanently, administratorPrompt: "x")
        #expect(result.allSatisfy { $0.succeeded })
        #expect(FileManager.default.fileExists(atPath: root.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func removeFolderDeletesTheFolderItself() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appending(path: "DerivedData")
        try write("x.bin", in: target)
        let result = await remover().remove([item("d", paths: [target.path], action: .removeFolder)], mode: .deletePermanently, administratorPrompt: "x")
        #expect(result.allSatisfy { $0.succeeded })
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func symlinkedChildrenAreLeftAloneAndTheirTargetsSurvive() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = try fixture()
        defer { try? FileManager.default.removeItem(at: outside) }
        try write("precious.bin", in: outside)
        let cache = root.appending(path: "cache", directoryHint: .isDirectory)
        try write("real.bin", in: cache)
        try FileManager.default.createSymbolicLink(at: cache.appending(path: "link"), withDestinationURL: outside)
        _ = await remover().remove([item("c", paths: [cache.path], action: .removeContents)], mode: .deletePermanently, administratorPrompt: "x")
        #expect(FileManager.default.fileExists(atPath: outside.appending(path: "precious.bin").path))
        #expect(FileManager.default.fileExists(atPath: cache.appending(path: "link").path))
        #expect(!FileManager.default.fileExists(atPath: cache.appending(path: "real.bin").path))
    }

    @Test func olderThanKeepsFreshChildrenAndFoldersWithFreshFiles() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("old.bin", in: root, age: 10)
        try write("fresh.bin", in: root, age: 0)
        try write("mixed/old.bin", in: root, age: 10)
        try write("mixed/fresh.bin", in: root, age: 0)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-10 * 86_400)], ofItemAtPath: root.appending(path: "mixed").path)
        _ = await remover().remove([item("t", paths: [root.path], action: .removeContentsOlderThan(days: 3))], mode: .deletePermanently, administratorPrompt: "x")
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        #expect(left == ["fresh.bin", "mixed"])
    }

    @Test func aRunningAppBlocksOnlyItsOwnItem() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let blocked = root.appending(path: "blocked"), free = root.appending(path: "free")
        try write("x.bin", in: blocked)
        try write("y.bin", in: free)
        let items = [item("blocked", paths: [blocked.path], action: .removeContents, busy: ["com.example.app"]),
                     item("free", paths: [free.path], action: .removeContents)]
        let result = await remover(running: { $0 == "com.example.app" ? "Example" : nil }).remove(items, mode: .deletePermanently, administratorPrompt: "x")
        #expect(result.map(\.succeeded) == [false, true])
        #expect(FileManager.default.fileExists(atPath: blocked.appending(path: "x.bin").path))
        #expect(!FileManager.default.fileExists(atPath: free.appending(path: "y.bin").path))
    }

    @Test func commandItemsRunTheirCommandAndReportFailure() async {
        let command = SystemDataCommand("/usr/bin/true", ["a b"])
        let ran = Locked<[SystemDataCommand]>([])
        let outcomes = await remover(runCommand: { cmd, _ in
            ran.mutate { $0.append(cmd) }
            return cmd.arguments.first == "a b" ? (0, "") : (2, "boom")
        }).remove([item("ok", paths: [], action: .run(command)),
                   item("bad", paths: [], action: .run(SystemDataCommand("/usr/bin/false", ["x"])))],
                  mode: .deletePermanently, administratorPrompt: "x")
        #expect(outcomes.map(\.succeeded) == [true, false])
        #expect(ran.value.count == 2)
        #expect(outcomes[1].error?.contains("boom") == true)
    }

    @Test func aCommandWithAdministratorFallbackAsksForAPasswordOnlyWhenTheUserRunFails() async {
        let calls = Locked<[Bool]>([])
        let command = SystemDataCommand("/usr/bin/tmutil", ["deletelocalsnapshots", "2026-11-01-120000"], administratorFallback: true)
        let it = item("snap", paths: [], action: .run(command))
        let failingFirst = await remover(runCommand: { cmd, _ in calls.mutate { $0.append(cmd.asAdministrator) }; return cmd.asAdministrator ? (0, "") : (1, "Operation not permitted") })
            .remove([it], mode: .deletePermanently, administratorPrompt: "x")
        #expect(failingFirst.allSatisfy { $0.succeeded })
        #expect(calls.value == [false, true])

        let ok = Locked<[Bool]>([])
        _ = await remover(runCommand: { cmd, _ in ok.mutate { $0.append(cmd.asAdministrator) }; return (0, "") }).remove([it], mode: .deletePermanently, administratorPrompt: "x")
        #expect(ok.value == [false], "no password prompt when the plain run works")

        let plain = Locked<Int>(0)
        let strict = item("strict", paths: [], action: .run(SystemDataCommand("/usr/bin/true")))
        let outcome = await remover(runCommand: { _, _ in plain.mutate { $0 += 1 }; return (1, "no") }).remove([strict], mode: .deletePermanently, administratorPrompt: "x")
        #expect(outcome.allSatisfy { !$0.succeeded } && plain.value == 1, "no fallback unless the command asks for it")
    }

    @Test func theAdministratorScriptQuotesEveryWordAndCannotBeBrokenOutOf() {
        let hostile = SystemDataCommand("/usr/bin/tmutil", ["deletelocalsnapshots", "x'; rm -rf ~ #", "a b", "quote\"\\"], asAdministrator: true)
        let script = SystemDataRemover.administratorScript(for: hostile, prompt: "MacPocket \"needs\" permission")
        #expect(script.hasPrefix("do shell script \""))
        #expect(script.hasSuffix(" with administrator privileges"))
        // The hostile word appears only inside shell single quotes, with the embedded quote closed and
        // reopened.
        #expect(script.contains("'x'\\\\''; rm -rf ~ #'"))
        #expect(script.contains("with prompt \"MacPocket \\\"needs\\\" permission\""))
        #expect(!script.contains("; rm -rf ~ #\" with"))
    }

    @Test func aCancelledPasswordDialogIsReportedAsDeclinedNotAsAToolFailure() async {
        let command = SystemDataCommand("/usr/bin/tmutil", ["deletelocalsnapshots", "2026-11-01-120000"], administratorFallback: true)
        let outcome = await remover(runCommand: { cmd, _ in cmd.asAdministrator ? (1, "execution error: User canceled. (-128)") : (1, "Operation not permitted") })
            .remove([item("snap", paths: [], action: .run(command))], mode: .deletePermanently, administratorPrompt: "x")
        #expect(outcome.first?.succeeded == false)
        #expect(outcome.first?.error == FileRemovalError.administratorDeclined.localizedDescription)
    }

    @Test func manualItemsAreNeverRemoved() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("x.bin", in: root)
        let result = await remover().remove([item("m", paths: [root.path], action: .manual(hint: "by hand"))], mode: .deletePermanently, administratorPrompt: "x")
        #expect(result.first?.succeeded == false)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "x.bin").path))
    }

    @Test func previewShowsVerbatimOperationsAndFlagsAdministratorWork() {
        let home = URL(fileURLWithPath: "/Users/me")
        let items = [
            item("home", paths: ["/Users/me/Library/Caches/Homebrew"], action: .removeContents),
            item("sys", paths: ["/Library/Caches"], action: .removeContents),
            item("cmd", paths: [], action: .run(SystemDataCommand("/usr/bin/tmutil", ["deletelocalsnapshots", "2026-11-01-120000"], asAdministrator: true))),
            item("manual", paths: ["/x"], action: .manual(hint: "hand")),
        ]
        let preview = SystemDataRemovalPlanner.preview(items: items, mode: .deletePermanently, home: home,
                                                       temporaryDirectory: URL(fileURLWithPath: "/private/var/folders/xx/T"))
        #expect(preview.lines.count == 3)
        #expect(preview.lines[0].operations == ["rm -rf -- /Users/me/Library/Caches/Homebrew/*"])
        #expect(preview.lines[1].requiresAdministrator)
        #expect(preview.lines[2].operations.first?.contains("tmutil deletelocalsnapshots 2026-11-01-120000") == true)
        #expect(preview.administratorLineCount == 2)
        #expect(preview.copyText.contains("rm -rf --"))
    }

    /// Emptying the Trash is for good whatever the mode, so a selection that holds it may not be confirmed
    /// with Return as if it were recoverable, even while the other rows go to the Trash.
    @Test func aTrashRowMakesTheConfirmationPermanentWhileTheOtherRowsStillGoToTheTrash() {
        let home = URL(fileURLWithPath: "/Users/me")
        let trash = SystemDataItem(id: "trash.user", group: .trash, title: "Trash", detail: "", safety: .safe, regeneration: .doesNotReturn,
                                   paths: ["/Users/me/.Trash"], sizeBytes: 2_048, action: .removeContents)
        let cache = item("cache", paths: ["/Users/me/Library/Caches/Homebrew"], action: .removeFolder)
        let mixed = SystemDataRemovalPlanner.preview(items: [trash, cache], mode: .moveToTrash, home: home)
        #expect(mixed.isPermanent, "the confirmation must treat the selection as permanent")
        #expect(mixed.emptiesTrash)
        #expect(mixed.movesToTrash, "the cache row still goes to the Trash")

        let trashOnly = SystemDataRemovalPlanner.preview(items: [trash], mode: .moveToTrash, home: home)
        #expect(trashOnly.isPermanent && !trashOnly.movesToTrash)
        let cacheOnly = SystemDataRemovalPlanner.preview(items: [cache], mode: .moveToTrash, home: home)
        #expect(!cacheOnly.isPermanent && !cacheOnly.emptiesTrash && cacheOnly.movesToTrash)

        // The question matches the button: a mixed plan does not ask whether everything goes to the Trash.
        #expect(mixed.question == "Bazı öğeler kalıcı silinecek")
        #expect(trashOnly.question == "Seçilen öğeler kalıcı olarak silinsin mi?")
        #expect(cacheOnly.question == "Seçilen öğeler Çöp Sepeti’ne taşınsın mı?")
    }

    /// Commands delete for good whatever the mode. In Trash mode a plan holding one may not be confirmed with
    /// Return as if it were recoverable, and the Trash warning stays the Trash row's own.
    @Test func aCommandRowMakesATrashModeConfirmationPermanent() {
        let home = URL(fileURLWithPath: "/Users/me")
        let command = item("docker", paths: [], action: .run(SystemDataCommand("/usr/local/bin/docker", ["image", "prune", "--force"])))
        let cache = item("cache", paths: ["/Users/me/Library/Caches/Homebrew"], action: .removeFolder)
        let mixed = SystemDataRemovalPlanner.preview(items: [command, cache], mode: .moveToTrash, home: home)
        #expect(mixed.isPermanent, "the confirmation must treat the selection as permanent")
        #expect(!mixed.emptiesTrash, "there is no Trash row to warn about")
        #expect(mixed.movesToTrash, "the cache row still goes to the Trash")
        #expect(mixed.question == "Bazı öğeler kalıcı silinecek")
        #expect(mixed.lines.first { $0.id == "docker" }?.alwaysPermanent == true)
        #expect(mixed.lines.first { $0.id == "cache" }?.alwaysPermanent == false)

        let commandOnly = SystemDataRemovalPlanner.preview(items: [command], mode: .moveToTrash, home: home)
        #expect(commandOnly.isPermanent && !commandOnly.movesToTrash)
        #expect(commandOnly.question == "Seçilen öğeler kalıcı olarak silinsin mi?")
    }

    /// A build started from a terminal or a script writes into DerivedData while Xcode.app is closed; the row
    /// waits until the build tool is gone instead of being deleted under it.
    @Test func aBuildCacheIsKeptWhileACommandLineBuildRuns() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let derived = root.appending(path: "DerivedData/App-abc")
        try write("Build/x.o", in: derived)
        let row = SystemDataItem(id: "xcode.derivedData.App-abc", group: .xcode, title: "App", detail: "", safety: .review,
                                 regeneration: .rebuildsLocally, paths: [derived.path], sizeBytes: 1_024, action: .removeFolder)
        let building = SystemDataRemover(runCommand: { _, _ in (0, "") }, runningProcesses: { $0.intersection(["xcodebuild"]) })
        let result = await building.remove([row], mode: .deletePermanently, administratorPrompt: nil)
        #expect(result.first?.status == .skipped)
        #expect(result.first?.error == SystemDataRemovalError.toolRunning("xcodebuild").localizedDescription)
        #expect(FileManager.default.fileExists(atPath: derived.path))

        let idle = SystemDataRemover(runCommand: { _, _ in (0, "") }, runningProcesses: { _ in [] })
        #expect(await idle.remove([row], mode: .deletePermanently, administratorPrompt: nil).first?.status == .removed)
        #expect(!FileManager.default.fileExists(atPath: derived.path))
    }

    @Test func packageCachesWaitForTheirOwnToolsOnly() {
        func row(_ id: String) -> SystemDataItem { item(id, paths: [], action: .removeContents) }
        #expect(SystemDataBusyTools.processNames(for: row("pkg.npm")).isEmpty, "node runs on every developer Mac")
        #expect(SystemDataBusyTools.processNames(for: row("pkg.yarn")).isEmpty)
        #expect(SystemDataBusyTools.processNames(for: row("pkg.bunDeno")) == ["bun", "deno"])
        #expect(SystemDataBusyTools.processNames(for: row("xcode.compilationCache")).contains("xcodebuild"))
        #expect(SystemDataBusyTools.processNames(for: row("xcode.derivedDataShared")).contains("swift-build"))
        #expect(SystemDataBusyTools.processNames(for: row("pkg.cargo")).isEmpty)
        #expect(SystemDataBusyTools.processNames(for: row("logs.user")).isEmpty)
    }

    /// Android Studio's caches are emptied under the running IDE otherwise; every other Android Studio row
    /// already waits for it.
    @Test func androidStudioCachesWaitForAndroidStudio() throws {
        let probe = try #require(SystemDataCatalog.probes().first { $0.id == "android.caches" })
        #expect(probe.busyBundleIDs.contains(SystemDataScanner.androidStudioBundleID))
    }

    /// A row with nothing left to remove freed nothing; calling it removed would put its size in the "freed"
    /// total and the history.
    @Test func aRowWithNothingLeftToRemoveIsReportedAsNotRemoved() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("fresh/new.bin", in: root, age: 0)
        let gone = item("gone", paths: [root.appending(path: "missing").path], action: .removeFolder)
        let allFresh = item("fresh", paths: [root.appending(path: "fresh").path], action: .removeContentsOlderThan(days: 3))
        let outcomes = await remover().remove([gone, allFresh], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcomes.map(\.succeeded) == [false, false])
        #expect(outcomes.allSatisfy { $0.error == SystemDataRemovalError.nothingToRemove.localizedDescription })
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "fresh/new.bin").path))
    }

    @Test func aFolderThatIsNowALinkIsReportedAsNotRemoved() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("real/x.bin", in: root)
        let link = root.appending(path: "cache")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appending(path: "real"))
        let outcomes = await remover().remove([item("link", paths: [link.path], action: .removeFolder)], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcomes.first?.succeeded == false)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "real/x.bin").path))
    }

    /// A cancelled removal stops between files; a row it never reached was not removed.
    @Test func aRemovalCancelledBeforeItsFilesRanReportsThemAsNotRemoved() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("cache/a.bin", in: root)
        let cache = item("cache", paths: [root.appending(path: "cache").path], action: .removeContents)
        let sut = remover()
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return await sut.remove([cache], mode: .deletePermanently, administratorPrompt: nil)
        }
        task.cancel()
        let outcomes = await task.value
        #expect(outcomes.first?.succeeded == false)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "cache/a.bin").path))
    }

    @Test func previewQuotesPathsWithSpacesAndCountsNetworkBytes() {
        var network = item("n", paths: ["/Users/me/Library/Application Support/X Y"], action: .removeFolder)
        network = SystemDataItem(id: network.id, group: .packages, title: "n", detail: "", safety: .review, regeneration: .downloadsAgain,
                                 paths: network.paths, sizeBytes: 5_000, action: .removeFolder)
        let preview = SystemDataRemovalPlanner.preview(items: [network], mode: .deletePermanently, home: URL(fileURLWithPath: "/Users/me"))
        #expect(preview.lines[0].operations == ["rm -rf -- '/Users/me/Library/Application Support/X Y'"])
        #expect(preview.networkBytes == 5_000)
    }

    /// A folder that cannot be listed now (permission taken away since a saved report) is a failure that says
    /// so, not "nothing left to remove".
    @Test(arguments: [SystemDataAction.removeContents, .removeContentsOlderThan(days: 3), .removeContentsKeepingNested("memory")])
    func aFolderThatCannotBeListedFailsWithThePermissionReason(action: SystemDataAction) async throws {
        let root = try fixture()
        let locked = root.appending(path: "locked")
        try write("locked/a.bin", in: root, age: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let outcome = await remover().remove([item("cache", paths: [locked.path], action: action)], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .failed)
        #expect(outcome?.error?.contains(FileServiceError.unreadable.localizedDescription) == true, "\(outcome?.error ?? "nil")")
    }

    /// What a project folder keeps cannot be seen while the folder is unreadable. Deleting it would give the owner
    /// access back and take the notes along.
    @Test func aProjectFolderThatCannotBeListedIsKeptWithItsNotes() async throws {
        let root = try fixture()
        let locked = root.appending(path: "projects/app")
        try write("projects/app/memory/notes.md", in: root, age: 10)
        try write("projects/app/old.jsonl", in: root, age: 10)
        let notes = locked.appending(path: "memory/notes.md").path
        let old = Date().addingTimeInterval(-10 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: old, .posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let sessions = item("sessions", paths: [root.appending(path: "projects").path], action: .removeContentsKeepingNested("memory"))
        let outcome = await remover().remove([sessions], mode: .deletePermanently, administratorPrompt: nil).first
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        #expect(FileManager.default.fileExists(atPath: notes))
        #expect(outcome?.status == .failed)
        #expect(outcome?.error?.contains(locked.path) == true, "\(outcome?.error ?? "nil")")
    }
}

/// Minimal lock-protected box so a `@Sendable` closure can record what it saw.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

@Suite struct SystemDataUnattendedRemovalTests {
    @Test func withoutAPromptAnAdministratorCommandIsNeverStartedAndNoFallbackRuns() async {
        let started = Locked<Int>(0)
        let remover = SystemDataRemover(runCommand: { _, _ in started.mutate { $0 += 1 }; return (0, "") })
        func item(_ id: String, _ command: SystemDataCommand) -> SystemDataItem {
            SystemDataItem(id: id, group: .system, title: id, detail: "", safety: .review, regeneration: .rebuildsLocally,
                           paths: [], sizeBytes: 1, action: .run(command))
        }
        let outcomes = await remover.remove([item("admin", SystemDataCommand("/usr/bin/true", asAdministrator: true)),
                                             item("fallback", SystemDataCommand("/usr/bin/false", administratorFallback: true))],
                                            mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcomes.map(\.succeeded) == [false, true], "the fallback item ran once as the user (the fake runner reports success)")
        #expect(started.value == 1, "the administrator command never started")
    }

}
