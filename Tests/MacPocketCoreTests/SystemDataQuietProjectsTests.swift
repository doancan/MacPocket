import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataQuietProjectsTests {
    private typealias Quiet = SystemDataQuietProjects

    // MARK: Git

    @Test func gitStatusReadsBranchUpstreamAheadAndChanges() {
        let pushed = "# branch.oid abc\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -2\n"
        #expect(Quiet.gitStatus(pushed) == .init(branch: "main", hasUpstream: true, ahead: 0, isClean: true))
        #expect(Quiet.isCleanAndPushed(Quiet.gitStatus(pushed)))
        #expect(!Quiet.isCleanAndPushed(Quiet.gitStatus(pushed.replacingOccurrences(of: "+0", with: "+3"))))
        #expect(!Quiet.isCleanAndPushed(Quiet.gitStatus(pushed + "1 .M N... 100644 100644 100644 a b src/app.ts\n")))
        #expect(!Quiet.isCleanAndPushed(Quiet.gitStatus(pushed + "? notes.txt\n")), "an untracked file is work that is nowhere else")
        #expect(!Quiet.isCleanAndPushed(Quiet.gitStatus("# branch.oid abc\n# branch.head main\n")), "no upstream, nothing pushed")
        #expect(!Quiet.isCleanAndPushed(Quiet.gitStatus("# branch.oid abc\n# branch.head (detached)\n")))
        #expect(Quiet.gitStatus("fatal: not a git repository") == nil)
        #expect(!Quiet.isCleanAndPushed(nil))
    }

    @Test func worktreeListSkipsDetachedAndKeepsTheMainCheckoutFirst() {
        let output = """
        worktree /r/main
        HEAD abc
        branch refs/heads/main

        worktree /r/.tmp/wt-a
        HEAD def
        branch refs/heads/feat/a

        worktree /r/.tmp/wt-b
        HEAD 123
        detached

        """
        #expect(Quiet.worktrees(output) == [.init(path: "/r/main", branch: "main"), .init(path: "/r/.tmp/wt-a", branch: "feat/a"),
                                             .init(path: "/r/.tmp/wt-b", branch: nil)])
    }

    // MARK: Editors

    @Test func vsCodeStorageNamesOpenFoldersAndWorkspaces() throws {
        let json = #"{"windowsState":{"lastActiveWindow":{"folder":"file:///Users/me/Projects/web"},"openedWindows":[{"folder":"file:///Users/me/Projects/api%20v2"},{"workspaceIdentifier":{"configURIPath":"file:///Users/me/Projects/mono/all.code-workspace"}}]}}"#
        let folders = try #require(Quiet.vsCodeOpenFolders(Data(json.utf8)))
        #expect(Set(folders) == ["/Users/me/Projects/web", "/Users/me/Projects/api v2", "/Users/me/Projects/mono"])
        #expect(Quiet.vsCodeOpenFolders(Data("{}".utf8)) == nil)
    }

    @Test func jetBrainsRecentProjectsListOnlyTheOpenOnes() {
        let xml = """
        <application><component name="RecentProjectsManager"><option name="additionalInfo"><map>
        <entry key="$USER_HOME$/Projects/app"><value><RecentProjectMetaInfo opened="true" frameTitle="app"><option name="build" value="x" /></RecentProjectMetaInfo></value></entry>
        <entry key="$USER_HOME$/Projects/old"><value><RecentProjectMetaInfo frameTitle="old"></RecentProjectMetaInfo></value></entry>
        </map></option></component></application>
        """
        #expect(Quiet.jetBrainsOpenProjects(xml, home: "/Users/me") == ["/Users/me/Projects/app"])
    }

    @Test func anOpenFolderCoversItsProjectsAndAProjectCoversItsOpenSubfolders() {
        let open = Quiet.OpenFolders(paths: ["/p/mono"], xcodeWorkspaces: ["/p/ios/App"])
        #expect(open.contains("/p/mono/web") && open.contains("/p/mono") && open.contains("/p/ios"))
        #expect(!open.contains("/p/monorail"))
    }

    // MARK: Verdict

    private func evidence(_ change: (inout Quiet.Evidence) -> Void = { _ in }) -> Quiet.Evidence {
        var value = Quiet.Evidence(hasLockfile: true, idleDays: 45, cleanAndPushed: true, buildFolderIgnored: true,
                                   mergedCleanWorktree: false, processInside: false, openInEditor: false)
        change(&value)
        return value
    }

    @Test func everyConditionMustHold() {
        #expect(Quiet.isQuiet(evidence()))
        #expect(!Quiet.isQuiet(evidence { $0.hasLockfile = false }))
        #expect(!Quiet.isQuiet(evidence { $0.idleDays = 29 }))
        #expect(!Quiet.isQuiet(evidence { $0.idleDays = nil }))
        #expect(!Quiet.isQuiet(evidence { $0.cleanAndPushed = false }))
        #expect(!Quiet.isQuiet(evidence { $0.buildFolderIgnored = false }), "a tracked build folder is the person's files")
        #expect(!Quiet.isQuiet(evidence { $0.processInside = true }))
        #expect(!Quiet.isQuiet(evidence { $0.openInEditor = true }))
        #expect(!Quiet.isQuiet(evidence { $0.openInEditor = nil }), "an editor whose folders are unknown keeps everything")
    }

    @Test func aMergedCleanWorktreeNeedsNoUpstreamButStillWaits() {
        #expect(Quiet.isQuiet(evidence { $0.mergedCleanWorktree = true; $0.cleanAndPushed = false }))
        #expect(!Quiet.isQuiet(evidence { $0.mergedCleanWorktree = true; $0.idleDays = 0; $0.cleanAndPushed = false }),
                "a branch made a minute ago also counts as merged")
        #expect(!Quiet.isQuiet(evidence { $0.mergedCleanWorktree = true; $0.processInside = true }))
    }

    @Test func editorsWithoutAReadableListAreKnownByPrefix() {
        for id in ["dev.zed.Zed-Preview", "org.gnu.Emacs", "com.macromates.TextMate", "com.coteditor.CotEditor", "com.jetbrains.fleet",
                   "com.sublimetext.4", "com.apple.dt.Xcode-beta"] {
            #expect(Quiet.isUnreadableEditor(id), "\(id)")
        }
        #expect(!Quiet.isUnreadableEditor("com.apple.dt.Xcode") && !Quiet.isUnreadableEditor("com.microsoft.VSCode"))
    }

    @Test func openFoldersCompareTheWayTheDiskDoes() {
        let open = Quiet.OpenFolders(paths: ["/Users/Me/Projects/Web"], xcodeWorkspaces: [])
        #expect(open.contains("/Users/me/projects/web/"[...].dropLast().description))
        #expect(!open.contains("/Users/me/Projects/Api"))
    }
}

/// Project rows a scan rates from a fake home and canned git output.
@Suite struct SystemDataQuietProjectScanTests {
    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-quiet-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in home: URL, megabytes: Int = 0, age days: Int = 0) throws {
        let file = home.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: megabytes > 0 ? megabytes * 1_000_000 : 64).write(to: file)
        if days > 0 {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days) * 86_400)], ofItemAtPath: file.path)
        }
    }

    /// Dates every file and folder in `relative`, the folder too, `days` back.
    private func age(_ relative: String, in home: URL, days: Int) throws {
        let root = home.appending(path: relative).path
        let date = Date().addingTimeInterval(-Double(days) * 86_400)
        let inside = FileManager.default.enumerator(atPath: root)?.allObjects.compactMap { $0 as? String } ?? []
        for path in inside.map({ root + "/" + $0 }) + [root] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        }
    }

    private func project(_ name: String, in home: URL, lockfile: Bool = true, age days: Int = 45) throws {
        try write("Projects/\(name)/package.json", in: home, age: days)
        if lockfile { try write("Projects/\(name)/package-lock.json", in: home, age: days) }
        try write("Projects/\(name)/node_modules/dep/index.js", in: home, megabytes: 25)
        try age("Projects/\(name)/node_modules", in: home, days: 45)
        try FileManager.default.createDirectory(at: home.appending(path: "Projects/\(name)/.git"), withIntermediateDirectories: true)
        try Data("[core]\n\tbare = false\n".utf8).write(to: home.appending(path: "Projects/\(name)/.git/config"))
    }

    static let pushed = "# branch.oid abc\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0\n"

    private func scan(home: URL, git: @escaping @Sendable ([String]) -> String? = { arguments in
        if arguments.contains("check-ignore") || arguments.contains("ls-files") { return "" }
        if arguments.contains("status") { return SystemDataQuietProjectScanTests.pushed }
        return nil
    }, processes: @escaping @Sendable (String) -> [String] = { _ in [] }, running: [String] = [], now: Date = Date()) async -> SystemDataReport {
        let temp = home.appending(path: "tmp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        var environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: temp, run: { _, _ in nil },
                                                capacity: { nil }, runningApplications: { running.map { RunningApplicationInfo(bundleID: $0, name: $0) } })
        environment.processesInside = processes
        environment.now = { now }
        environment.git = ScriptedGit(answer: git)
        // A loaded test machine can take longer than the live budgets; these tests are about verdicts, not time.
        environment.projectSearchBudget = 600
        var report: SystemDataReport?
        for await event in SystemDataScanner(environment: environment, maximumDuration: 600).scan() {
            if case .finished(let finished) = event { report = finished }
        }
        return report ?? SystemDataReport(scannedAt: Date(), items: [], totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: false)
    }

    private func row(_ report: SystemDataReport, _ name: String) -> SystemDataItem? {
        report.items.first { $0.group == .projects && $0.paths.first?.hasSuffix("/Projects/\(name)/node_modules") == true }
    }

    @Test func aQuietProjectsBuildFolderIsSafeAndEligibleForTheClean() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        let item = try #require(row(await scan(home: home), "web"))
        #expect(item.safety == .safe)
        #expect(SystemDataAutoClean.eligible([item], home: home).count == 1)
    }

    @Test func eachMissingProofKeepsTheRowToPickByHand() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("nolock", in: home, lockfile: false)
        try project("fresh", in: home, age: 3)
        try project("busy", in: home)
        try project("dirty", in: home)
        let report = await scan(home: home, git: { arguments in
            if arguments.contains("check-ignore") || arguments.contains("ls-files") { return "" }
            if arguments.contains("status") {
                return arguments.contains { $0.hasSuffix("/dirty") } ? SystemDataQuietProjectScanTests.pushed + "? new.txt\n" : SystemDataQuietProjectScanTests.pushed
            }
            return nil
        }, processes: { $0.hasSuffix("/busy") ? ["zsh"] : [] })
        for name in ["nolock", "fresh", "busy", "dirty"] {
            #expect(try #require(row(report, name), "\(name)").safety == .review, "\(name)")
        }
    }

    @Test func gitThatDoesNotAnswerOrDoesNotIgnoreTheFolderKeepsIt() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        #expect(row(await scan(home: home, git: { _ in nil }), "web")?.safety == .review)
        #expect(row(await scan(home: home, git: { $0.contains("status") ? SystemDataQuietProjectScanTests.pushed : nil }), "web")?.safety == .review)
    }

    @Test func aRepositoryWhoseConfigCanStartAProgramIsNeverQuiet() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        try Data("[core]\n\tfsmonitor = ./watch.sh\n".utf8).write(to: home.appending(path: "Projects/web/.git/config"))
        let web = row(await scan(home: home), "web")
        #expect(web?.safety == .review)
        #expect(web?.detail.contains("Doğrulanamadı") == true && web?.warning != nil, "the row says why it is not Safe and what removal costs")
    }

    @Test func editorsKeepTheProjectsTheyHaveOpenAndUnknownEditorsKeepEverything() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        try project("api", in: home)
        let storage = #"{"windowsState":{"openedWindows":[{"folder":"file://\#(home.path)/Projects/web"}]}}"#
        try FileManager.default.createDirectory(at: home.appending(path: "Library/Application Support/Code/User/globalStorage"), withIntermediateDirectories: true)
        try Data(storage.utf8).write(to: home.appending(path: "Library/Application Support/Code/User/globalStorage/storage.json"))
        let withCode = await scan(home: home, running: ["com.microsoft.VSCode"])
        #expect(row(withCode, "web")?.safety == .review && row(withCode, "api")?.safety == .safe)
        let withZed = await scan(home: home, running: ["dev.zed.Zed"])
        #expect(row(withZed, "api")?.safety == .review)
        let withUnreadableJetBrains = home.appending(path: "Library/Application Support/JetBrains/IDEA2026.3/options/recentProjects.xml")
        try FileManager.default.createDirectory(at: withUnreadableJetBrains, withIntermediateDirectories: true)
        #expect(row(await scan(home: home, running: ["com.jetbrains.intellij"]), "api")?.safety == .review,
                "a recent projects list that cannot be read keeps everything")
    }

    @Test func buildFoldersOfAMergedCleanWorktreeAreSafeEvenInAHiddenFolder() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("app", in: home, age: 1)
        try FileManager.default.createDirectory(at: home.appending(path: "Projects/app/.git/worktrees/wt"), withIntermediateDirectories: true)
        try Data("../..\n".utf8).write(to: home.appending(path: "Projects/app/.git/worktrees/wt/commondir"))
        try write("Projects/app/.tmp/wt/.git", in: home)
        try Data("gitdir: \(home.path)/Projects/app/.git/worktrees/wt\n".utf8).write(to: home.appending(path: "Projects/app/.tmp/wt/.git"))
        try write("Projects/app/.tmp/wt/package.json", in: home, age: 45)
        try write("Projects/app/.tmp/wt/package-lock.json", in: home, age: 45)
        try write("Projects/app/.tmp/wt/node_modules/dep/index.js", in: home, megabytes: 25)
        try age("Projects/app/.tmp/wt/node_modules", in: home, days: 45)
        let worktree = home.path + "/Projects/app/.tmp/wt"
        let report = await scan(home: home, git: { arguments in
            if arguments.contains("worktree") { return "worktree \(home.path)/Projects/app\nbranch refs/heads/main\n\nworktree \(worktree)\nbranch refs/heads/feat/x\n" }
            if arguments.contains("symbolic-ref") { return "origin/main\n" }
            if arguments.contains("--merged") { return "main\nfeat/x\n" }
            if arguments.contains("check-ignore") || arguments.contains("ls-files") { return "" }
            if arguments.contains("--porcelain") && arguments.contains(worktree) { return "" }
            if arguments.contains("status") { return SystemDataQuietProjectScanTests.pushed }
            return nil
        })
        let worktreeRow = try #require(report.items.first { $0.paths.first == worktree + "/node_modules" })
        #expect(worktreeRow.safety == .safe)
        #expect(row(report, "app")?.safety == .review, "the main checkout was touched a day ago")
    }

    @Test func aSafeProjectRowIsNotRemovedOnceItIsNoLongerQuiet() async {
        let item = SystemDataItem(id: "project./p/web/node_modules", group: .projects, title: "node_modules — web", detail: "", safety: .safe,
                                  regeneration: .downloadsAgain, paths: ["/p/web/node_modules"], sizeBytes: 1, action: .removeFolder, projectPath: "/p/web")
        #expect(await SystemDataReproof.decide(item, env: SystemDataEnvironment(run: { _, _ in nil })) == nil,
                "the project rule is asked again before removal, and a folder it cannot read is unknown, never Safe")
    }

    @Test func aQuietNextProjectWithAnIdleCacheGetsTwoSafeRowsThatNeverOverlap() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("site", in: home)
        try write("Projects/site/.next/cache/webpack/pack", in: home, megabytes: 25)
        try write("Projects/site/.next/server/app.js", in: home, megabytes: 25)
        try age("Projects/site/.next/server", in: home, days: 45)
        let old = Date().addingTimeInterval(-30 * 86_400)
        for path in ["cache/webpack/pack", "cache/webpack", "cache"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home.path + "/Projects/site/.next/" + path)
        }
        // The cache counts as used when it was added to its folder, which is now; a month on it is idle.
        let report = await scan(home: home, now: Date().addingTimeInterval(31 * 86_400))
        let next = home.path + "/Projects/site/.next"
        let cache = try #require(report.items.first { $0.id == SystemDataToolchainRules.nextCacheIDPrefix + next })
        let rest = try #require(report.items.first { $0.id == "project." + next })
        #expect(cache.safety == .safe && cache.paths == [next + "/cache"])
        #expect(rest.safety == .safe && rest.paths == [next + "/server"], "the quiet `.next` row lists only what the cache row does not")
        #expect(rest.sizeBytes < 30_000_000 && cache.sizeBytes < 30_000_000, "each row counts its own 25 MB once")
        #expect(Set(SystemDataAutoClean.eligible(report.items, home: home).map(\.id)).isSuperset(of: [cache.id, rest.id]))
        #expect(!SystemDataQuietProjects.isQuietProjectRow(cache), "the cache row keeps its own idle check")
        #expect(SystemDataQuietProjects.buildFolder(of: rest) == next)
    }

    @Test func onlyTheWholeFolderOrTheEntriesDirectlyInsideANextFolderBelongToAQuietRow() {
        func item(_ id: String, _ paths: [String]) -> SystemDataItem {
            SystemDataItem(id: id, group: .projects, title: "t", detail: "", safety: .safe, regeneration: .rebuildsLocally,
                           paths: paths, sizeBytes: 1, action: .removeFolder, projectPath: "/p/web")
        }
        #expect(SystemDataQuietProjects.buildFolder(of: item("project./p/web/node_modules", ["/p/web/node_modules"])) == "/p/web/node_modules")
        #expect(SystemDataQuietProjects.buildFolder(of: item("project./p/web/.next", ["/p/web/.next/server", "/p/web/.next/BUILD_ID"])) == "/p/web/.next")
        #expect(SystemDataQuietProjects.buildFolder(of: item("project./p/web/.next", ["/p/web/.next/server", "/p/web/src"])) == nil)
        #expect(SystemDataQuietProjects.buildFolder(of: item("project./p/web/node_modules", ["/p/web/node_modules/a", "/p/web/node_modules/b"])) == nil)
        #expect(SystemDataQuietProjects.buildFolder(of: item("project./p/web/.next", ["/p/web/.next/server/deep"])) == nil)
        #expect(SystemDataQuietProjects.buildFolder(of: item("project./p/web/.next", [])) == nil)
        #expect(SystemDataQuietProjects.buildFolder(of: item("project./p/other/node_modules", ["/p/other/node_modules"])) == nil,
                "the folder lies in the row's own project")
    }

    @Test func aQuietRustProjectKeepsItsTargetAsOneSafeRow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("tool", in: home)
        try FileManager.default.removeItem(at: home.appending(path: "Projects/tool/node_modules"))
        for file in ["Cargo.toml", "Cargo.lock", "target/debug/.cargo-lock"] { try write("Projects/tool/" + file, in: home, age: 45) }
        try write("Projects/tool/target/debug/deps/a.rlib", in: home, megabytes: 25)
        try write("Projects/tool/target/debug/incremental/a/b", in: home, megabytes: 25)
        try age("Projects/tool/target", in: home, days: 45)
        let target = home.path + "/Projects/tool/target"
        let found = await scan(home: home).items.filter { $0.group == .projects }
        #expect(found.map(\.id) == ["project." + target] && found.first?.paths == [target])
        #expect(found.first?.safety == .safe && (found.first?.sizeBytes ?? 0) >= 50_000_000)
    }

    @Test func aProjectItsEnclosingRepositoryDoesNotTrackIsNeverQuiet() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        // A home folder kept in git that ignores everything: clean, pushed and ignoring the build folder, but
        // it tracks nothing of the project.
        try FileManager.default.removeItem(at: home.appending(path: "Projects/web/.git"))
        try FileManager.default.createDirectory(at: home.appending(path: ".git"), withIntermediateDirectories: true)
        try Data("[core]\n\tbare = false\n".utf8).write(to: home.appending(path: ".git/config"))
        let web = try #require(row(await scan(home: home, git: { arguments in
            if arguments.contains("check-ignore") { return "" }
            if arguments.contains("status") { return SystemDataQuietProjectScanTests.pushed }
            return nil
        }), "web"))
        #expect(web.safety == .review && web.detail.contains("Doğrulanamadı"))
    }

    @Test func aBuildFolderChangedRecentlyKeepsTheProjectFromBeingQuiet() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        try write("Projects/web/node_modules/dep/built.js", in: home)
        #expect(row(await scan(home: home), "web")?.safety == .review, "a build or a run wrote into it today")
    }

    @Test func aRecentIndexOfTheEnclosingRepositoryKeepsAMonorepoProjectFromBeingQuiet() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        try FileManager.default.removeItem(at: home.appending(path: "Projects/web/.git"))
        try FileManager.default.createDirectory(at: home.appending(path: "Projects/.git"), withIntermediateDirectories: true)
        try Data("[core]\n\tbare = false\n".utf8).write(to: home.appending(path: "Projects/.git/config"))
        try write("Projects/.git/index", in: home, age: 45)
        #expect(row(await scan(home: home), "web")?.safety == .safe)
        try write("Projects/.git/index", in: home)
        #expect(row(await scan(home: home), "web")?.safety == .review, "something was staged or checked out in the repository today")
    }

    @Test func theIdleNextCacheRowIsCheckedAgainByItsOwnRuleNotTheProjectOne() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Projects/site/.next/cache/pack", in: home, megabytes: 1)
        let old = Date().addingTimeInterval(-30 * 86_400)
        for path in ["cache/pack", "cache"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home.path + "/Projects/site/.next/" + path)
        }
        let next = home.path + "/Projects/site/.next"
        let cache = SystemDataItem(id: SystemDataToolchainRules.nextCacheIDPrefix + next, group: .projects, title: "t", detail: "", safety: .safe,
                                   regeneration: .rebuildsLocally, paths: [next + "/cache"], sizeBytes: 1, action: .removeIfUntouched(days: 14),
                                   projectPath: home.path + "/Projects/site")
        // No git and no lockfile: the project rule would refuse, the cache rule only looks at the cache.
        var environment = SystemDataEnvironment(home: home, run: { _, _ in nil })
        environment.now = { Date().addingTimeInterval(15 * 86_400) }
        #expect(await SystemDataReproof.decide(cache, env: environment) == true)
    }

    // MARK: Budget

    @Test func theSearchStopsAtItsDeadlineOrAStopAndSaysItIsIncomplete() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        let full = SystemDataProjectFinder.find(home: home, roots: ["Projects"], control: StorageScanControl())
        #expect(full.complete && full.folders.count == 1)
        let late = SystemDataProjectFinder.find(home: home, roots: ["Projects"], control: StorageScanControl(), deadline: .distantPast)
        #expect(!late.complete && late.folders.isEmpty)
        let stopped = StorageScanControl()
        stopped.stop()
        #expect(!SystemDataProjectFinder.find(home: home, roots: ["Projects"], control: stopped).complete)
        let tight = StorageScanControl(maximumEntries: 1)
        #expect(!SystemDataProjectFinder.find(home: home, roots: ["Projects"], control: tight).complete, "each folder counts against the scan's budget")
    }

    @Test func aProjectTheBudgetLeftUncheckedIsListedButNeverSafe() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try project("web", in: home)
        for index in 0..<300 { try write("Projects/web/node_modules/dep/file\(index).js", in: home) }
        var environment = SystemDataEnvironment(home: home, temporaryDirectory: home, run: { _, _ in nil }, capacity: { nil })
        environment.git = ScriptedGit { arguments in
            if arguments.contains("check-ignore") || arguments.contains("ls-files") { return "" }
            return arguments.contains("status") ? Self.pushed : nil
        }
        // Enough budget to find the project, not enough to measure its 300 files (the sizer counts in batches of 256).
        let control = StorageScanControl(maximumEntries: 20)
        let items = await SystemDataScanner.projectItems(env: environment, control: control, links: HardLinkRegistry(), completeness: ScanCompleteness())
        let item = try #require(items.first)
        #expect(item.safety == .review && !item.sizeKnown && item.detail.contains("Doğrulanamadı"))
        #expect(SystemDataAutoClean.eligible(items, home: home).isEmpty)

        let none = await SystemDataScanner.projectItems(env: environment, control: StorageScanControl(), links: HardLinkRegistry(),
                                                        completeness: ScanCompleteness(), searchBudget: 0)
        #expect(none.allSatisfy { $0.safety != .safe }, "with no time left nothing is checked, so nothing is Safe")
    }
}

@Suite struct SystemDataExternalCleanupTests {
    @Test func onlyEligibleAPFSDrivesAreCleanedAndExFATIsFlagged() {
        func volume(_ fileSystem: String, timeMachine: Bool = false) -> SystemDataExternalVolumes.Volume {
            .init(url: URL(fileURLWithPath: "/Volumes/Ext"), isLocal: true, isInternal: false, isReadOnly: false, isRootFileSystem: false,
                  isTimeMachineDestination: timeMachine, fileSystem: fileSystem)
        }
        #expect(SystemDataExternalVolumes.isCleanupEligible(volume("apfs")))
        #expect(!SystemDataExternalVolumes.isCleanupEligible(volume("exfat")) && volume("exfat").isUnsuitableForDevelopment)
        #expect(volume("msdos").isUnsuitableForDevelopment && !volume("apfs").isUnsuitableForDevelopment)
        #expect(!SystemDataExternalVolumes.isCleanupEligible(volume("apfs", timeMachine: true)))
    }

    @Test func timeMachineMountPointsComeFromTmutil() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Destinations</key><array>
        <dict><key>MountPoint</key><string>/Volumes/Backup</string><key>Kind</key><string>Local</string></dict>
        <dict><key>Kind</key><string>Network</string></dict></array></dict></plist>
        """
        #expect(SystemDataExternalVolumes.timeMachineMountPoints(plist) == ["/Volumes/Backup"])
        #expect(SystemDataExternalVolumes.timeMachineMountPoints("garbage") == nil, "an unreadable answer is not \"no backup disks\"")
        let none = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict></dict></plist>"#
        #expect(SystemDataExternalVolumes.timeMachineMountPoints(none) == [])
    }

    @Test func aDrivesTrashIsListedOnlyWhenSwitchedOnAndNeverForTimeMachine() async throws {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "system-data-ext-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home"), drive = root.appending(path: "Drive"), backup = root.appending(path: "Backup")
        for volume in [drive, backup] {
            let trash = volume.appending(path: ".Trashes/\(getuid())")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try Data(count: 2_000_000).write(to: trash.appending(path: "old.mov"))
        }
        try FileManager.default.createDirectory(at: home.appending(path: "tmp"), withIntermediateDirectories: true)
        func scan(on: Bool) async -> [SystemDataItem] {
            var environment = SystemDataEnvironment(home: home, systemRoot: root.appending(path: "system"),
                                                    temporaryDirectory: home.appending(path: "tmp"), run: { executable, _ in
                executable == "/usr/bin/tmutil"
                    ? #"<plist version="1.0"><dict><key>Destinations</key><array><dict><key>MountPoint</key><string>\#(backup.path)</string></dict></array></dict></plist>"#
                    : nil
            }, capacity: { nil })
            environment.cleanupVolumes = { [drive, backup] }
            environment.includeExternalCleanup = on
            environment.projectSearchBudget = 600
            var items: [SystemDataItem] = []
            for await event in SystemDataScanner(environment: environment, maximumDuration: 600).scan() {
                if case .finished(let report) = event { items = report.items }
            }
            return items
        }
        #expect(!(await scan(on: false)).contains { $0.id.hasPrefix("external.") })
        let items = await scan(on: true)
        let trash = try #require(items.first { $0.id == "external.trash.\(drive.path)" })
        #expect(trash.group == .trash && trash.sizeBytes >= 2_000_000)
        #expect(SystemDataAutoClean.eligible([trash]).isEmpty, "a drive's Trash is never emptied without the person")
        #expect(!items.contains { $0.id == "external.trash.\(backup.path)" })
    }
}

@Suite struct SystemDataLowSpaceCleanTests {
    private static let gb: Int64 = 1_000_000_000
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func report(freeGB: Int64, reviewGB: Int64 = 12) -> SystemDataReport {
        let safe = SystemDataItem(id: "cache", group: .packages, title: "c", detail: "", safety: .safe, regeneration: .rebuildsLocally,
                                  paths: ["/x"], sizeBytes: 3 * Self.gb, action: .removeContents)
        let review = SystemDataItem(id: "venv", group: .projects, title: "v", detail: "", safety: .review, regeneration: .downloadsAgain,
                                    paths: ["/y"], sizeBytes: reviewGB * Self.gb, action: .removeFolder)
        let manual = SystemDataItem(id: "vm", group: .virtualMachines, title: "m", detail: "", safety: .review, regeneration: .doesNotReturn,
                                    paths: ["/z"], sizeBytes: 50 * Self.gb, action: .manual(hint: "x"))
        return SystemDataReport(scannedAt: now, items: [safe, review, manual], totalBytes: 500 * Self.gb, freeBytes: freeGB * Self.gb,
                                purgeableBytes: 0, complete: true)
    }

    private var settings: SystemDataAutomationSettings {
        var value = SystemDataAutomationSettings()
        value.lowSpaceClean = true
        value.autoClean = true
        return value
    }

    @Test func belowTheLineTheCleanRunsOnceAndNamesWhatConfirmingWouldFree() {
        var state = SystemDataAutomationState()
        state.lastAutoClean = now
        let first = SystemDataAutomationPolicy.decide(settings: settings, state: &state, report: report(freeGB: 15), history: SystemDataHistory(),
                                                      watching: false, now: now)
        #expect(first == [.lowSpaceClean(freeBytes: 15 * Self.gb, reviewBytes: 12 * Self.gb)], "manual rows are not counted")
        #expect(state.lowSpaceCleanFired)
        #expect(SystemDataAutomationPolicy.decide(settings: settings, state: &state, report: report(freeGB: 14), history: SystemDataHistory(),
                                                  watching: false, now: now).isEmpty)
        _ = SystemDataAutomationPolicy.decide(settings: settings, state: &state, report: report(freeGB: 25), history: SystemDataHistory(), watching: false, now: now)
        #expect(!state.lowSpaceCleanFired, "back above the line arms it again")
    }

    @Test func itNeverRunsUnderSomeonesEyesOrWhenOff() {
        var state = SystemDataAutomationState()
        #expect(!SystemDataAutomationPolicy.decide(settings: settings, state: &state, report: report(freeGB: 5), history: SystemDataHistory(),
                                                   watching: true, now: now).contains { if case .lowSpaceClean = $0 { true } else { false } })
        var off = SystemDataAutomationSettings()
        off.lowSpaceAlert = false
        #expect(SystemDataAutomationPolicy.decide(settings: off, state: &state, report: report(freeGB: 5), history: SystemDataHistory(),
                                                  watching: false, now: now).isEmpty)
    }

    @Test func theWeeklyCleanDoesNotRunTwiceInTheSamePass() {
        var state = SystemDataAutomationState()
        let actions = SystemDataAutomationPolicy.decide(settings: settings, state: &state, report: report(freeGB: 5), history: SystemDataHistory(),
                                                        watching: false, now: now)
        #expect(!actions.contains(.autoClean) && actions.count == 1)
    }

    @Test func theCheapCheckBetweenScansFollowsTheLineAndTheFiredFlag() {
        var state = SystemDataAutomationState()
        #expect(SystemDataAutomationPolicy.isLowSpaceCleanDue(settings, state: state, freeBytes: 19 * Self.gb))
        #expect(!SystemDataAutomationPolicy.isLowSpaceCleanDue(settings, state: state, freeBytes: 21 * Self.gb))
        #expect(!SystemDataAutomationPolicy.isLowSpaceCleanDue(settings, state: state, freeBytes: nil))
        #expect(!SystemDataAutomationPolicy.isLowSpaceCleanDue(SystemDataAutomationSettings(), state: state, freeBytes: Self.gb), "off by default")
        state.lowSpaceCleanFired = true
        #expect(!SystemDataAutomationPolicy.isLowSpaceCleanDue(settings, state: state, freeBytes: Self.gb))
    }

    @Test func settingsSavedBeforeTheTriggerKeepTheirValuesAndGetTheDefaults() throws {
        let old = Data(#"{"dailyScan":true,"lowSpaceAlert":true,"lowSpaceGigabytes":50,"growthAlert":false,"weeklySummary":true,"autoClean":true}"#.utf8)
        let decoded = try #require(SystemDataAutomationSettings.decodeKeepingStoredValues(from: old))
        #expect(decoded.dailyScan && decoded.lowSpaceAlert && decoded.lowSpaceGigabytes == 50 && decoded.autoClean)
        #expect(!decoded.lowSpaceClean && decoded.lowSpaceCleanGigabytes == 20 && decoded.lowSpaceCleanBytes == 20 * Self.gb)
    }
}

/// Answers git commands from a script, after the real `SafeGit` check of the repository: a hostile config in a
/// fixture is refused the way it would be on a Mac.
struct ScriptedGit: GitRunning {
    let answer: @Sendable ([String]) -> String?

    func refusal(for repository: String) async -> SafeGit.Refusal? { await SafeGit().refusal(for: repository) }

    /// The script sees `-C <repository>` followed by the arguments, as git would.
    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        if let refusal = await refusal(for: repository) { throw .refused(refusal) }
        guard let output = answer(["-C", repository] + arguments) else { throw .failed("no scripted answer") }
        return output
    }
}
