import Foundation

/// Decides when a project's build folder may be removed without asking: when the project is provably left
/// alone. Every check fails closed: an unreadable git answer, a missing upstream, an editor whose open folders
/// cannot be read, or a process working inside the project keeps the folder a row to pick by hand. Git runs
/// through `SafeGit`, so a repository whose config can start a program is never called quiet. The age, lockfile
/// and git conditions are `ProjectQuietness.isProjectQuiet`, shared with the Projects board.
public enum SystemDataQuietProjects {
    public static let idleDays = 30

    /// Files that pin what a reinstall or rebuild brings back, per build folder name. A folder kind without
    /// any entry here is never quiet.
    static let lockfiles: [String: [String]] = {
        let node = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock", "npm-shrinkwrap.json"]
        let gradle = ["gradle.lockfile", "gradle/wrapper/gradle-wrapper.properties"]
        let python = ["uv.lock", "poetry.lock", "Pipfile.lock", "pdm.lock"]
        var table: [String: [String]] = [:]
        for name in ["node_modules", ".next", ".nuxt", ".svelte-kit", ".astro", ".angular", ".turbo", ".parcel-cache", ".expo"] { table[name] = node }
        table[".build"] = ["Package.resolved"]
        table["Pods"] = ["Podfile.lock"]
        table["target"] = ["Cargo.lock"]
        table["build"] = gradle
        table[".gradle"] = gradle
        table[".venv"] = python
        table["venv"] = python
        return table
    }()

    // MARK: Git

    struct GitStatus: Equatable {
        let branch: String?
        let hasUpstream: Bool
        let ahead: Int
        let isClean: Bool
    }

    /// Reads `git status --porcelain=v2 --branch`. Nil when the output has no branch header, so garbage never
    /// reads as a clean tree.
    static func gitStatus(_ output: String) -> GitStatus? {
        var branch: String?, upstream = false, ahead: Int?, sawHead = false, clean = true
        for line in output.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("# branch.head ") {
                sawHead = true
                let name = String(line.dropFirst("# branch.head ".count))
                branch = name == "(detached)" ? nil : name
            } else if line.hasPrefix("# branch.upstream ") {
                upstream = true
            } else if line.hasPrefix("# branch.ab ") {
                ahead = line.split(separator: " ").dropFirst(2).first.flatMap { Int($0.dropFirst()) }
            } else if !line.hasPrefix("#") {
                clean = false
            }
        }
        guard sawHead else { return nil }
        return GitStatus(branch: branch, hasUpstream: upstream, ahead: ahead ?? (upstream ? 1 : 0), isClean: clean)
    }

    /// Clean, on a branch, with an upstream and nothing to push: everything in it is somewhere else too.
    static func isCleanAndPushed(_ status: GitStatus?) -> Bool {
        guard let status, status.branch != nil, status.hasUpstream else { return false }
        return status.isClean && status.ahead == 0
    }

    struct Worktree: Equatable {
        let path: String
        let branch: String?
    }

    /// Reads `git worktree list --porcelain`. The first entry is the main checkout.
    static func worktrees(_ output: String) -> [Worktree] {
        var result: [Worktree] = []
        var path: String?, branch: String?
        func flush() { if let path { result.append(Worktree(path: path, branch: branch)) }; path = nil; branch = nil }
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("worktree ") { flush(); path = String(line.dropFirst("worktree ".count)) }
            else if line.hasPrefix("branch refs/heads/") { branch = String(line.dropFirst("branch refs/heads/".count)) }
        }
        flush()
        return result
    }

    // MARK: Editors

    /// Folders an editor has open, or nil when an editor runs whose open folders cannot be read; then nothing
    /// is quiet.
    struct OpenFolders: Equatable {
        let paths: [String]
        /// Projects Xcode used recently while it runs: Xcode keeps no readable list of open windows.
        let xcodeWorkspaces: [String]

        /// Compared case-insensitively and through links, as the disk does, so a spelling difference counts as
        /// open rather than closed.
        func contains(_ project: String) -> Bool {
            let project = Self.comparable(project)
            return (paths + xcodeWorkspaces).map(Self.comparable).contains { open in
                open == project || open.hasPrefix(project + "/") || project.hasPrefix(open + "/")
            }
        }

        private static func comparable(_ path: String) -> String {
            (existingCanonicalPath(URL(fileURLWithPath: path)) ?? path).lowercased()
        }
    }

    static let vsCodeLikeEditors: [String: String] = [
        "com.microsoft.VSCode": "Code", "com.microsoft.VSCodeInsiders": "Code - Insiders", "com.todesktop.230313mzl4w4u92": "Cursor",
        "com.exafunction.windsurf": "Windsurf", "com.vscodium": "VSCodium",
    ]
    /// Editors that keep no list MacPocket can read, by bundle identifier prefix: while one runs, nothing is
    /// quiet. Editors started in a terminal are caught by the process check instead.
    static let unreadableEditorPrefixes = ["dev.zed.Zed", "com.sublimetext.", "com.panic.Nova", "com.barebones.bbedit", "com.github.atom",
                                           "com.apple.dt.Xcode-", "org.gnu.Emacs", "com.macromates.TextMate", "com.coteditor.CotEditor",
                                           "com.jetbrains.fleet", "com.lapce", "com.helix-editor", "com.neovide", "org.vim.MacVim"]
    static let jetBrainsLikeBundlePrefixes = ["com.jetbrains.", "com.google.android.studio"]

    static func isUnreadableEditor(_ bundleID: String) -> Bool {
        unreadableEditorPrefixes.contains { bundleID.hasPrefix($0) }
    }

    /// The folders and workspaces in a VS Code style `storage.json` (`windowsState`). Nil when unreadable.
    static func vsCodeOpenFolders(_ data: Data) -> [String]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let state = root["windowsState"] as? [String: Any] else { return nil }
        let windows = ((state["openedWindows"] as? [[String: Any]]) ?? []) + ((state["lastActiveWindow"] as? [String: Any]).map { [$0] } ?? [])
        return windows.compactMap { window -> String? in
            let uri = (window["folder"] as? String) ?? ((window["workspaceIdentifier"] as? [String: Any])?["configURIPath"] as? String)
            guard let uri, let url = URL(string: uri), url.isFileURL else { return nil }
            return url.pathExtension == "code-workspace" ? url.deletingLastPathComponent().path : url.path
        }
    }

    /// Projects a JetBrains IDE (or Android Studio) has open, from `options/recentProjects.xml`.
    static func jetBrainsOpenProjects(_ xml: String, home: String) -> [String] {
        // Entries nested inside an entry are self-closing, so the first closing tag ends this one.
        let entry = #/<entry key="([^"]+)">([\s\S]*?)</entry>/#
        return xml.matches(of: entry).compactMap { match -> String? in
            guard match.output.2.contains(#"opened="true""#) else { return nil }
            return String(match.output.1).replacingOccurrences(of: "$USER_HOME$", with: home)
        }
    }

    // MARK: Verdict

    /// Everything known about one build folder at one moment.
    struct Evidence: Equatable {
        var hasLockfile: Bool
        var idleDays: Int?
        var cleanAndPushed: Bool
        var buildFolderIgnored: Bool
        /// The folder sits in a worktree whose branch is merged into the default branch and has no changes.
        var mergedCleanWorktree: Bool
        var processInside: Bool
        var openInEditor: Bool?
    }

    /// A project is quiet when a reinstall brings the same thing back (lockfile), git ignores the folder, nothing
    /// runs inside, no editor has it open and it is untouched for `idleDays`, with everything pushed or, for a
    /// worktree, its branch merged and clean. A branch made a minute ago also counts as merged, so a worktree
    /// waits out the idle days too.
    static func isQuiet(_ evidence: Evidence, now: Date = Date()) -> Bool {
        guard evidence.buildFolderIgnored, !evidence.processInside, evidence.openInEditor == false else { return false }
        // A merged, clean worktree counts as clean and pushed: its commits are on the default branch.
        let pushed = evidence.mergedCleanWorktree || evidence.cleanAndPushed
        return ProjectQuietness.isProjectQuiet(hasLockfile: evidence.hasLockfile, isGitClean: pushed, isGitPushed: pushed,
                                               lastActivity: evidence.idleDays.map { now.addingTimeInterval(-Double($0) * 86_400) },
                                               idleDays: idleDays, now: now)
    }

    static func hasLockfile(project: String, folderName: String) -> Bool {
        existingLockfile(project: project, folderName: folderName) != nil
    }

    /// The path of the first lockfile the project has for this kind of build folder.
    static func existingLockfile(project: String, folderName: String) -> String? {
        (lockfiles[folderName] ?? []).lazy.map { project + "/" + $0 }.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The newest of the dates that are known.
    static func newest(_ dates: Date?...) -> Date? { dates.compactMap { $0 }.max() }

    /// When the repository's git index last changed: staging, committing, switching branches or pulling.
    static func indexChange(repository: String) -> Date? {
        var info = stat()
        guard lstat(SafeGit.gitDirectory(repository) + "/index", &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
    }
}

// MARK: - Live checks

extension SystemDataQuietProjects {
    private static let xcodeBundleID = "com.apple.dt.Xcode"

    /// What editors have open right now, read from their own state files. Nil when one runs whose list cannot
    /// be read.
    static func openFolders(env: SystemDataEnvironment) -> OpenFolders? {
        let running = Set(env.runningApplications().compactMap(\.bundleID))
        if running.contains(where: isUnreadableEditor) { return nil }
        var paths: [String] = []
        let support = env.home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        for (bundleID, folder) in vsCodeLikeEditors where running.contains(bundleID) {
            guard let data = FileManager.default.contents(atPath: support.path + "/\(folder)/User/globalStorage/storage.json"),
                  let open = vsCodeOpenFolders(data) else { return nil }
            paths += open
        }
        if running.contains(where: { id in jetBrainsLikeBundlePrefixes.contains { id.hasPrefix($0) } }) {
            let files = jetBrainsRecentProjectFiles(support: support)
            guard !files.isEmpty else { return nil }
            for file in files {
                guard let xml = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
                paths += jetBrainsOpenProjects(xml, home: env.home.path)
            }
        }
        var xcode: [String] = []
        if running.contains(xcodeBundleID) {
            guard let recent = recentXcodeWorkspaces(env: env) else { return nil }
            xcode = recent
        }
        return OpenFolders(paths: paths, xcodeWorkspaces: xcode)
    }

    private static func jetBrainsRecentProjectFiles(support: URL) -> [String] {
        ["JetBrains", "Google"].flatMap { vendor -> [String] in
            let root = support.appending(path: vendor, directoryHint: .isDirectory)
            return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).map { root.path + "/\($0)/options/recentProjects.xml" }
                .filter { FileManager.default.fileExists(atPath: $0) }
        }
    }

    /// Projects whose DerivedData folder Xcode used within `idleDays`: Xcode records that in each folder's
    /// `info.plist`, and opening a workspace updates it. Nil when DerivedData or one of those files cannot be
    /// read, since the project Xcode has open could be the one missing.
    static func recentXcodeWorkspaces(env: SystemDataEnvironment) -> [String]? {
        let root = env.home.appending(path: SystemDataDerivedData.rootPath, directoryHint: .isDirectory).path
        let cutoff = env.now().addingTimeInterval(-Double(idleDays) * 86_400)
        guard FileManager.default.fileExists(atPath: root) else { return [] }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return nil }
        var recent: [String] = []
        for name in names {
            let info = root + "/\(name)/info.plist"
            // Shared folders such as ModuleCache.noindex keep no info.plist and belong to no project.
            guard FileManager.default.fileExists(atPath: info) else { continue }
            guard let data = FileManager.default.contents(atPath: info),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let workspace = SystemDataDerivedData.workspacePath(infoPlist: data) else { return nil }
            let used = plist["LastAccessedDate"] as? Date ?? .distantFuture
            if used >= cutoff { recent.append(SystemDataDerivedData.projectFolder(workspacePath: workspace)) }
        }
        return recent
    }

    /// How long one read-only git command may take.
    static let gitTimeout: TimeInterval = 10

    /// The output of one read-only git command, or nil when git refused the repository, failed or timed out:
    /// every caller treats a missing answer as "cannot prove", never as "quiet".
    static func git(_ arguments: [String], in repository: String, env: SystemDataEnvironment) async -> String? {
        do { return try await env.git.run(arguments, in: repository, timeout: gitTimeout) } catch { return nil }
    }

    /// The nearest folder at or above `project` that holds a `.git` folder or file: a project inside a monorepo
    /// is checked through its repository.
    static func repositoryRoot(of project: String) -> String? {
        var folder = URL(fileURLWithPath: project)
        while true {
            if FileManager.default.fileExists(atPath: folder.path + "/.git") { return folder.path }
            let parent = folder.deletingLastPathComponent()
            guard parent.path != folder.path, folder.path != "/" else { return nil }
            folder = parent
        }
    }

    /// Worktrees of the repository at `repository` whose branch is merged into the default branch and that have
    /// no changes. Squash merges are not detected as merged, so their worktrees stay.
    static func mergedCleanWorktrees(repository: String, env: SystemDataEnvironment) async -> [String] {
        guard let list = await git(["worktree", "list", "--porcelain"], in: repository, env: env) else { return [] }
        let others = worktrees(list).dropFirst().filter { $0.branch != nil }
        guard !others.isEmpty,
              let base = await git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], in: repository, env: env)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !base.isEmpty,
              let mergedOutput = await git(["branch", "--merged", base, "--format=%(refname:short)"], in: repository, env: env) else { return [] }
        let merged = Set(mergedOutput.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
        var result: [String] = []
        for worktree in others where merged.contains(worktree.branch ?? "") {
            guard let status = await git(["status", "--porcelain", "--ignore-submodules=all"], in: worktree.path, env: env), status.isEmpty,
                  let canonical = existingCanonicalPath(URL(fileURLWithPath: worktree.path)) else { continue }
            result.append(canonical)
        }
        return result
    }

    /// The answer for one build folder: quiet, shown not to be, or not provable either way and why.
    enum Verdict: Equatable {
        case quiet
        case notQuiet
        case unverified(String)
    }

    /// Gathers the evidence for one build folder and decides. `mergedWorktrees` are the canonical paths
    /// `mergedCleanWorktrees` returned. `lastActivity` is the newest change known in the project and its build
    /// folder, nil when the project's own files tell nothing; the repository's git index is added here, since a
    /// linked worktree or a project inside a monorepo keeps it elsewhere.
    static func check(project: String, buildFolder: String, folderName: String, lastActivity: Date?,
                      env: SystemDataEnvironment, editors: OpenFolders?, mergedWorktrees: [String]) async -> Verdict {
        let project = existingCanonicalPath(URL(fileURLWithPath: project)) ?? project
        let repository = repositoryRoot(of: project)
        let activity = lastActivity.map { newest($0, repository.flatMap(indexChange)) ?? $0 }
        var evidence = Evidence(hasLockfile: hasLockfile(project: project, folderName: folderName),
                                idleDays: activity.map { max(0, Int(env.now().timeIntervalSince($0) / 86_400)) },
                                cleanAndPushed: false, buildFolderIgnored: false,
                                // Only the worktree's own repository: a separate repository nested inside it has
                                // to show its own clean, pushed state.
                                mergedCleanWorktree: repository.map(mergedWorktrees.contains) ?? false,
                                processInside: !env.processesInside(project).isEmpty,
                                openInEditor: editors.map { $0.contains(project) })
        // Cheap checks first: git runs only for a folder that could still pass.
        guard evidence.hasLockfile, !evidence.processInside, evidence.openInEditor != true,
              (evidence.idleDays ?? 0) >= idleDays else { return .notQuiet }
        guard evidence.openInEditor != nil else {
            return .unverified(String(localized: "açık projeleri okunamayan bir düzenleyici çalışıyor."))
        }
        guard let repository else {
            return .unverified(String(localized: "proje bir git deposunda değil."))
        }
        if let refusal = await env.git.refusal(for: repository) {
            return .unverified(String(localized: "git bu projede çalıştırılmadı: \(refusal.localizedDescription)"))
        }
        // The repository has to track the project: an outer repository that ignores it (a home folder kept in
        // git) says nothing about the project's own state.
        guard let lockfile = existingLockfile(project: project, folderName: folderName),
              await git(["ls-files", "--error-unmatch", "--", lockfile], in: repository, env: env) != nil else {
            return .unverified(String(localized: "projenin kilit dosyası git deposunda izlenmiyor."))
        }
        evidence.buildFolderIgnored = await git(["check-ignore", "-q", "--", buildFolder], in: repository, env: env) != nil
        if !evidence.mergedCleanWorktree {
            guard let status = await git(["status", "--porcelain=v2", "--branch", "--ignore-submodules=all"], in: repository, env: env)
                .flatMap(gitStatus) else {
                return .unverified(String(localized: "git durumu okunamadı."))
            }
            evidence.cleanAndPushed = isCleanAndPushed(status)
        }
        return isQuiet(evidence, now: env.now()) ? .quiet : .notQuiet
    }
}

// MARK: - Removal time

extension SystemDataQuietProjects {
    static let rowIDPrefix = "project."

    /// True for a row that was made Safe by this rule. The idle Next.js cache row shares the prefix but has a
    /// rule of its own.
    static func isQuietProjectRow(_ item: SystemDataItem) -> Bool {
        item.group == .projects && item.safety == .safe && item.id.hasPrefix(rowIDPrefix)
            && !item.id.hasPrefix(SystemDataToolchainRules.nextCacheIDPrefix)
    }

    /// The build folder a quiet row stands for, from its id. The row lists that folder, or, for a `.next` folder
    /// whose idle cache has its own row, the entries directly inside it; anything else is not this rule's row.
    static func buildFolder(of item: SystemDataItem) -> String? {
        let folder = String(item.id.dropFirst(rowIDPrefix.count))
        guard !folder.isEmpty, !item.paths.isEmpty, let project = item.projectPath, folder.hasPrefix(project + "/") else { return nil }
        let isWhole = item.paths == [folder]
        let isRemainder = URL(fileURLWithPath: folder).lastPathComponent == SystemDataToolchainRules.nextFolderName
            && item.paths.allSatisfy { ($0 as NSString).deletingLastPathComponent == folder && $0 != folder }
        return isWhole || isRemainder ? folder : nil
    }

    /// Proves again, right before removal, that a Safe project row is still quiet: a saved report can be a day
    /// old. False when it is shown not to be, nil when that cannot be told; either refuses the removal.
    public static func stillQuiet(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        guard isQuietProjectRow(item), let project = item.projectPath, let folder = buildFolder(of: item) else { return false }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: project)) ?? []
        // The build folder's own last change counts as activity too (a build or a run writes into it); a walk
        // that cannot finish, or a part that is gone, is unknown.
        let control = StorageScanControl(maximumDuration: SystemDataRemover.recheckSeconds)
        var buildActivity: Date?
        for path in item.paths {
            guard case .at(let used) = SystemDataDownloads.lastUse(path, control: control) else { return nil }
            buildActivity = newest(buildActivity, used)
        }
        let merged = await repositoryRoot(of: project).asyncMap { await mergedCleanWorktrees(repository: $0, env: env) } ?? []
        switch await check(project: project, buildFolder: folder, folderName: URL(fileURLWithPath: folder).lastPathComponent,
                           lastActivity: SystemDataProjectFinder.projectActivity(project, names: names).flatMap { newest($0, buildActivity) },
                           env: env, editors: openFolders(env: env), mergedWorktrees: merged) {
        case .quiet: return true
        case .notQuiet: return false
        case .unverified: return nil
        }
    }
}

private extension Optional {
    func asyncMap<Result>(_ transform: (Wrapped) async -> Result) async -> Result? {
        guard let self else { return nil }
        return await transform(self)
    }
}
