import AppKit
import MacPocketCore
import MacPocketUI
import Observation

/// State of Geliştirici › Projeler: the git repositories under the project folders and what each needs.
@MainActor
@Observable
final class ProjectsBoardModel {
    /// `toolMissing`: no git is installed, so no repository can be read.
    enum Phase: Equatable { case idle, searching, loaded, toolMissing }

    enum Filter: String, CaseIterable, Identifiable {
        case all, attention
        var id: String { rawValue }
    }

    private(set) var phase = Phase.idle
    /// The most repositories one search lists.
    static let repositoryLimit = GitRepositorySearch.repositoryLimit
    private(set) var results: [GitProjectResult] = []
    /// The last search stopped at its limit, so some repositories may be missing from the list.
    private(set) var searchTruncated = false
    /// Project folders that exist but could not be listed (privacy-protected or without permission).
    private(set) var unreadableRoots: [String] = []
    private(set) var reading = false
    /// Bytes of the build folders Disk Temizleyici found inside each project; a project it has not seen is missing.
    private(set) var buildBytes: [String: Int64] = [:]
    var filter = Filter.all
    var search = ""
    /// Development servers running now: a known kind, or running inside one of the projects.
    private(set) var localServers: [LocalServer] = []
    /// Why the running servers could not be listed; the projects still show.
    private(set) var serverError: String?
    private(set) var lanAddress: String?
    struct Notice: Equatable {
        let text: String
        let tone: PocketTone
    }

    /// The last thing that happened on a row (an app that could not open a folder, a server stopped); shown until closed.
    var notice: Notice?

    private let scanner: GitProjectScanner
    /// Folders the person added to the search, and how each reads on disk now.
    private(set) var customRoots: [ProjectRoot] = []
    private let findRepositories: @Sendable ([String]) async -> GitRepositorySearchResult
    private let defaults: UserDefaults
    /// Build-folder sizes come from Disk Temizleyici's last scan; nothing is measured again here.
    private let footprints: @MainActor () -> [SystemDataProjectFootprint]
    private let scanServers: @Sendable () async throws(LocalServerScanError) -> LocalServerScan
    private var generation = 0
    private var serverGeneration = 0

    init(scanner: GitProjectScanner = GitProjectScanner(),
         findRepositories: @escaping @Sendable ([String]) async -> GitRepositorySearchResult = ProjectsBoardModel.searchProjectFolders,
         footprints: @escaping @MainActor () -> [SystemDataProjectFootprint] = { SystemDataViewModel.shared.projects },
         scanServers: @escaping @Sendable () async throws(LocalServerScanError) -> LocalServerScan = { () async throws(LocalServerScanError) in
             try await LocalServers.scan(includeUDP: false)
         },
         defaults: UserDefaults = .standard) {
        self.scanner = scanner
        self.defaults = defaults
        self.findRepositories = findRepositories
        self.footprints = footprints
        self.scanServers = scanServers
    }

    /// The usual project folders in the home folder, those of external drives when Disk Temizleyici may look there,
    /// and the folders the person added.
    nonisolated static let searchProjectFolders: @Sendable ([String]) async -> GitRepositorySearchResult = { customRoots in
        await Task.detached(priority: .utility) { GitRepositorySearch.projectFolders(customRoots: customRoots) }.value
    }

    struct ProjectRoot: Identifiable, Equatable {
        let path: String
        let state: GitSearchRootState
        var id: String { path }
    }

    static let customRootsKey = "MacPocket.developer.projects.customRoots"

    private var savedRoots: [String] { defaults.stringArray(forKey: Self.customRootsKey) ?? [] }

    /// Adds a folder to the search and searches again.
    func addRoot(_ path: String) async {
        let roots = GitRepositorySearch.adding(path, to: savedRoots)
        guard roots != savedRoots else { return }
        defaults.set(roots, forKey: Self.customRootsKey)
        await load()
    }

    /// Takes a folder out of the search; its repositories leave the list after the next search.
    func removeRoot(_ path: String) async {
        defaults.set(GitRepositorySearch.removing(path, from: savedRoots), forKey: Self.customRootsKey)
        await load()
    }

    func chooseRoot() async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Ekle")
        panel.message = String(localized: "Git projelerinin bulunduğu bir klasör seç.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        await addRoot(url.path)
    }

    func load(force: Bool = false) async {
        generation += 1
        let current = generation
        if results.isEmpty { phase = .searching }
        reading = true
        defer { if current == generation { reading = false } }
        guard scanner.isGitAvailable else {
            results = []
            phase = .toolMissing
            await loadServers()
            return
        }
        await SystemDataViewModel.shared.restoreLastReport()
        let roots = savedRoots
        let states = await Task.detached(priority: .utility) { roots.map { ProjectRoot(path: $0, state: GitSearchRootState.of($0)) } }.value
        let search = await findRepositories(roots)
        let paths = search.repositories
        let scanned = await scanner.scan(paths, force: force)
        guard current == generation, !Task.isCancelled else { return }
        results = scanned.sorted(by: Self.order)
        customRoots = states
        searchTruncated = search.truncated
        unreadableRoots = search.unreadableRoots
        buildBytes = Self.buildBytes(of: paths, footprints: footprints())
        phase = .loaded
        await loadServers()
    }

    /// Stops a development server after the person confirmed, then lists the servers again.
    func stopServer(_ server: LocalServer, using stop: (LocalServer) async -> (LocalServerStopping.Outcome, String?)) async {
        let (outcome, status) = await stop(server)
        if let status { notice = Notice(text: status, tone: outcome == .signalled ? .neutral : .warning) }
        if outcome == .signalled { try? await Task.sleep(for: .milliseconds(800)) }
        await loadServers()
    }

    /// Lists the running development servers; also used on its own by the Localhost card's refresh.
    func loadServers() async {
        serverGeneration += 1
        let current = serverGeneration
        do {
            let scan = try await scanServers()
            guard current == serverGeneration else { return }
            localServers = LocalServers.developmentServers(scan.servers, projects: results.map(\.path))
            lanAddress = scan.lanAddress
            serverError = nil
        } catch {
            guard current == serverGeneration else { return }
            serverError = error.localizedDescription
        }
    }

    /// Projects that need something first, then the most recently worked on.
    static func order(_ lhs: GitProjectResult, _ rhs: GitProjectResult) -> Bool {
        switch (lhs, rhs) {
        case (.read(let left), .read(let right)):
            if left.needsAttention != right.needsAttention { return left.needsAttention }
            let leftDate = left.lastActivity ?? .distantPast, rightDate = right.lastActivity ?? .distantPast
            return leftDate != rightDate ? leftDate > rightDate : left.path < right.path
        case (.read, _): return true
        case (_, .read): return false
        default: return lhs.path < rhs.path
        }
    }

    var visible: [GitProjectResult] {
        results.filter { result in
            let matchesFilter: Bool = switch (filter, result) {
            case (.all, _): true
            case (.attention, .read(let status)): status.needsAttention
            case (.attention, .unreadable), (.attention, .skipped): true
            }
            guard matchesFilter else { return false }
            guard !search.isEmpty else { return true }
            if case .read(let status) = result, let branch = status.branch, Self.matches(branch, query: search) { return true }
            return Self.matches(result.path, query: search)
        }
    }

    /// Case- and accent-blind, and the same in every language. Paths and branch names are not Turkish text: under a
    /// Turkish locale a localized comparison folds “I” to “ı”, so “invoice” would not find “Invoice”.
    static func matches(_ text: String, query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    var summary: (projects: Int, dirty: Int, unpushed: Int, mergedWorktrees: Int) {
        let statuses = results.compactMap { if case .read(let status) = $0 { status } else { nil } }
        return (results.count, statuses.filter { !$0.isClean }.count, statuses.filter { !$0.isPushed }.count,
                statuses.reduce(0) { $0 + $1.mergedWorktrees.count })
    }

    /// Sums the footprints inside each repository (a monorepo has several).
    static func buildBytes(of repositories: [String], footprints: [SystemDataProjectFootprint]) -> [String: Int64] {
        var result: [String: Int64] = [:]
        for footprint in footprints where !footprint.isDeleted {
            // The innermost repository holding the footprint owns it.
            let owner = repositories.filter { footprint.path == $0 || footprint.path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
            if let owner { result[owner, default: 0] += footprint.bytes }
        }
        return result
    }
}

/// Apps a project folder can be opened in, among those installed.
enum ProjectOpener: String, CaseIterable, Identifiable {
    case xcode = "com.apple.dt.Xcode"
    case visualStudioCode = "com.microsoft.VSCode"
    case cursor = "com.todesktop.230313mzl4w4u92"
    case zed = "dev.zed.Zed"
    case sublime = "com.sublimetext.4"
    case nova = "com.panic.Nova"
    case terminal = "com.apple.Terminal"
    case iTerm = "com.googlecode.iterm2"
    case ghostty = "com.mitchellh.ghostty"
    case warp = "dev.warp.Warp-Stable"

    var id: String { rawValue }
    var isTerminal: Bool { [.terminal, .iTerm, .ghostty, .warp].contains(self) }

    /// Product names are not translated.
    var name: String {
        switch self {
        case .xcode: "Xcode"
        case .visualStudioCode: "Visual Studio Code"
        case .cursor: "Cursor"
        case .zed: "Zed"
        case .sublime: "Sublime Text"
        case .nova: "Nova"
        case .terminal: "Terminal"
        case .iTerm: "iTerm2"
        case .ghostty: "Ghostty"
        case .warp: "Warp"
        }
    }

    var applicationURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) }

    /// Looked up once per launch: a row's menu is built often, and installing an editor while MacPocket runs is rare.
    static let installedEditors: [ProjectOpener] = allCases.filter { !$0.isTerminal && $0.applicationURL != nil }
    static let installedTerminals: [ProjectOpener] = allCases.filter { $0.isTerminal && $0.applicationURL != nil }

    /// Opens the folder; `failed` gets a sentence to show when the app is gone or refuses it.
    @MainActor func open(_ path: String, failed: @escaping @MainActor (String) -> Void) {
        let name = name
        guard let application = applicationURL else {
            failed(String(localized: "\(name) bulunamadı; kaldırılmış olabilir."))
            return
        }
        NSWorkspace.shared.open([URL(fileURLWithPath: path, isDirectory: true)], withApplicationAt: application,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            let text = String(localized: "\(name) ile açılamadı: \(error.localizedDescription)")
            Task { @MainActor in failed(text) }
        }
    }
}
