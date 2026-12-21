import AppKit
import MacPocketCore
import MacPocketUI
import Observation

/// State of Geliştirici › Homebrew. It lives as long as the app, not the tab: an upgrade can run for half an hour,
/// and leaving the page must neither orphan brew nor lose its output. What was read is kept for the session and
/// read again only on Refresh or after a change.
@MainActor
@Observable
package final class HomebrewModel {
    package enum Phase: Equatable {
        case idle, loading, loaded, notInstalled
        case failed(String)
    }

    package enum Section: String, CaseIterable, Identifiable {
        case overview, discover, updates, installed, services, configuration
        package var id: String { rawValue }
    }

    package enum RequestFilter: String, CaseIterable, Identifiable {
        case all, requested, dependencies
        /// Formulae nothing installed needs (`brew leaves`).
        case leaves
        package var id: String { rawValue }
    }

    /// Discover's search.
    package enum SearchState: Equatable {
        case idle
        case searching(String)
        case results(HomebrewSearchResults)
        /// What was typed cannot be a package name.
        case invalid
        case failed(String)
    }

    /// Discover's popular list, from Homebrew's public analytics.
    package enum PopularState: Equatable {
        case idle, loading
        /// `stale`: the download failed and the list is the one saved before, from `fetchedAt`.
        case loaded(fetchedAt: Date, stale: Bool)
        case failed(String)
    }

    /// The package whose details Discover shows, read with `brew info`.
    package enum Lookup: Equatable {
        case loading(HomebrewPackageID)
        case loaded(HomebrewPackage)
        case failed(HomebrewPackageID, String)

        package var id: HomebrewPackageID {
            switch self {
            case .loading(let id), .failed(let id, _): id
            case .loaded(let package): package.id
            }
        }
    }

    package struct Notice: Equatable {
        package let text: String
        package let tone: PocketTone
        let id = UUID()
    }

    /// The change running now, or the last one, with how it ended.
    package struct Run: Equatable, Identifiable {
        package enum State: Equatable {
            case running
            case succeeded
            case cancelled
            case failed(String)
            /// Needs sudo and no password could be asked for (a system service); `command` is what to run instead.
            case needsPassword(command: String)
            /// Another brew holds Homebrew's lock.
            case locked
        }

        package let id = UUID()
        package let operation: HomebrewOperation
        package let title: String
        package let command: String
        package var state: State

        var isRunning: Bool { state == .running }
    }

    /// The removal being decided: dependents are asked from brew first.
    package enum Removal: Equatable {
        case checking(HomebrewPackage)
        case confirm(HomebrewPackage)
        case blocked(HomebrewPackage, dependents: [String])

        package var package: HomebrewPackage {
            switch self {
            case .checking(let package), .confirm(let package), .blocked(let package, _): package
            }
        }
    }

    /// The last `brew doctor`, kept across launches for the summary.
    package struct DoctorRecord: Codable, Equatable {
        package let date: Date
        package let warningCount: Int
    }

    /// The 1.5.0 "include apps that update themselves" switch; such casks are always listed now, the value is removed.
    static let retiredGreedyKey = "MacPocket.developer.homebrew.greedy"
    nonisolated static let doctorKey = "MacPocket.developer.homebrew.lastDoctor"
    /// The section shown last, opened again on the next visit and launch.
    static let sectionKey = "MacPocket.developer.homebrew.section"
    /// The span Discover's install counts add up (30, 90 or 365 days).
    static let discoverPeriodKey = "MacPocket.developer.homebrew.discoverPeriod"

    package private(set) var phase = Phase.idle
    package private(set) var refreshing = false
    package private(set) var summary: HomebrewSummary?
    package private(set) var inventory: HomebrewInventory?
    package private(set) var cacheSize: DeveloperStorageSize?
    package private(set) var run: Run?
    /// The output of `run`, kept apart so streaming text redraws only the log.
    package let log = HomebrewLog()
    package private(set) var doctorReport: HomebrewDoctorReport?
    package private(set) var doctorRunning = false
    package private(set) var lastDoctor: DoctorRecord?
    package private(set) var cleanupPreview: HomebrewCleanupPreview?
    package private(set) var autoremovePreview: [String]?
    package private(set) var previewing = false
    /// `brew cleanup -n`'s estimate, read once with the lists for the overview; never confirms a cleanup.
    package private(set) var reclaimable: HomebrewCleanupPreview?
    package var removal: Removal?
    package var discoverQuery = ""
    // Set by the Discover and Configuration code in HomebrewModelFeatures.swift.
    package var searchState = SearchState.idle
    package var lookup: Lookup?
    package var discoverKind = HomebrewKindFilter.all
    package var popularState = PopularState.idle
    package var popularPeriod = HomebrewAnalyticsPeriod.month {
        didSet { if popularPeriod != oldValue { defaults.set(popularPeriod.rawValue, forKey: Self.discoverPeriodKey) } }
    }
    /// The popular packages brew can install here, per kind, most installed first.
    var popular: [HomebrewPackageKind: [HomebrewPopularity]] = [:]
    /// Why a kind's list is missing while the other one loaded (no download and nothing saved before).
    package var popularFailures: [HomebrewPackageKind: String] = [:]
    /// Install counts of every package in the analytics, for the popular list and next to search results.
    var installCounts: [HomebrewPackageID: Int] = [:]
    /// What `brew info` said about packages Discover shows, read in batches; trimmed to the shown packages once it
    /// grows past `discoverDetailsLimit`, so a long run of searches does not keep every answer.
    var discoverDetails: [HomebrewPackageID: HomebrewPackage] = [:]
    package var configuration: HomebrewConfigurationSnapshot?
    var configurationLoading = false
    /// A change asked for the configuration while it was being read: it is read once more when that read ends.
    @ObservationIgnored var configurationReloadRequested = false
    /// A `brew.env` change waiting for the person to confirm the exact line.
    package var environmentEdit: HomebrewEnvironmentEdit?
    /// A tap to remove, waiting for confirmation.
    package var untapCandidate: String?
    package var exportingBrewfile = false
    package let autoUpdater: HomebrewAutoUpdater
    package var notice: Notice?
    package var section: Section {
        didSet { if section != oldValue { defaults.set(section.rawValue, forKey: Self.sectionKey) } }
    }
    package var installedSearch = ""
    package var kind = HomebrewPackageKind.formula
    package var requestFilter = RequestFilter.all

    @ObservationIgnored private var client: HomebrewClient?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var cacheTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// Bumped by every read of the lists; a read finishing under an older number is not shown.
    @ObservationIgnored private var generation = 0
    /// Reads under way; Refresh stays busy until the last one ends.
    @ObservationIgnored private var readsInFlight = 0
    @ObservationIgnored private var loadsInFlight = 0
    /// What the refreshes superseded by a newer one still had to read; the newest reads it too.
    @ObservationIgnored private var pendingParts: Set<HomebrewDataPart> = []
    /// Bumped by every change; a dry run or doctor report started under an older number describes Homebrew as it was.
    @ObservationIgnored private var changeGeneration = 0
    @ObservationIgnored private let makeClient: @Sendable () async -> HomebrewClient?
    @ObservationIgnored private let measure: @Sendable (String) async -> DeveloperStorageSize?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let busy: (Bool) -> Void
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let files: HomebrewLocalFiles
    /// Asks for the administrator password when a change started here runs sudo; nil where there is no helper.
    @ObservationIgnored private let passwords: HomebrewPasswordPrompter?
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var lookupTask: Task<Void, Never>?
    /// Nil where Discover has no popular list (tests that do not ask for one).
    @ObservationIgnored package let popularLoader: HomebrewPopularLoader?

    package init(makeClient: @escaping @Sendable () async -> HomebrewClient? = HomebrewModel.systemClient,
         measure: @escaping @Sendable (String) async -> DeveloperStorageSize?,
         defaults: UserDefaults = .standard,
         busy: @escaping (Bool) -> Void,
         now: @escaping () -> Date = Date.init,
         files: HomebrewLocalFiles = .live,
         autoUpdater: HomebrewAutoUpdater? = nil,
         passwords: HomebrewPasswordPrompter? = nil,
         popularLoader: HomebrewPopularLoader? = nil) {
        self.makeClient = makeClient
        self.measure = measure
        self.defaults = defaults
        self.busy = busy
        self.now = now
        self.files = files
        self.passwords = passwords
        self.popularLoader = popularLoader
        self.autoUpdater = autoUpdater ?? HomebrewAutoUpdater(defaults: defaults, makeClient: makeClient, permitted: { false }, notify: { _ in },
                                                              busy: { _ in })
        defaults.removeObject(forKey: Self.retiredGreedyKey)
        section = defaults.string(forKey: Self.sectionKey).flatMap(Section.init(rawValue:)) ?? .overview
        popularPeriod = HomebrewAnalyticsPeriod(rawValue: defaults.integer(forKey: Self.discoverPeriodKey)) ?? .month
        lastDoctor = defaults.data(forKey: Self.doctorKey).flatMap { try? JSONDecoder().decode(DoctorRecord.self, from: $0) }
        self.autoUpdater.onFinish = { [weak self] in self?.refreshAfterAutomaticUpdate() }
    }

    /// brew found where Homebrew installs it, with the cache folder Storage Location may have moved.
    nonisolated static let systemClient: @Sendable () async -> HomebrewClient? = {
        guard let executable = HomebrewLocator.locate() else { return nil }
        let session = try? await BoundedProcess.run("/bin/launchctl", ["getenv", "HOMEBREW_CACHE"], timeout: 5)
        let cache = session.flatMap { $0.status == 0 ? $0.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
        let environment = BrewProcessRunner.environment(executable: executable, read: true, cache: cache)
        return HomebrewClient(executable: executable, runner: BrewProcessRunner(executable: executable, environment: environment))
    }

    package var isRunning: Bool { run?.isRunning == true }

    /// Whether the package behind an Updates row is chosen for automatic updates: `brew outdated` names a cask from
    /// another tap by its short token, the choice by its full one.
    package func isChosenForAutoUpdate(_ item: HomebrewOutdatedItem) -> Bool {
        autoUpdater.settings.chosen.contains { id in
            id.kind == item.kind && (id.name == item.name || id.name.split(separator: "/").last.map(String.init) == item.name)
        }
    }
    /// A change from this tab or an unattended run holds Homebrew: buttons that change something wait.
    package var changesBlocked: Bool { isRunning || autoUpdater.running }
    package var brewPath: String? { client?.executable }
    /// The client for the feature files; nil before the first load or without Homebrew.
    var currentClient: HomebrewClient? { client }

    // MARK: Reading

    /// Reads once per session; the tab calls it each time it appears.
    package func loadIfNeeded() async {
        guard phase == .idle else { return }
        await load()
    }

    /// Reads everything again: the summary, the lists and the cache size.
    package func load() async {
        generation += 1
        let current = generation
        pendingParts.subtract([.packages, .services, .summary, .configuration])
        if phase != .loaded { phase = .loading }
        beginReading()
        loadsInFlight += 1
        defer {
            loadsInFlight -= 1
            endReading()
        }
        clearPreviews()
        reclaimable = nil
        if client == nil { client = await makeClient() }
        guard let client else {
            phase = .notInstalled
            return
        }
        async let summary = client.summary()
        let inventory: Result<HomebrewInventory, HomebrewCommandError>
        do { inventory = .success(try await client.inventory()) } catch { inventory = .failure(error) }
        let read = Self.merged(await summary, keeping: self.summary)
        guard current == generation else { return }
        self.summary = read
        switch inventory {
        case .success(let value):
            self.inventory = value
            phase = .loaded
        case .failure(.cancelled):
            if phase == .loading { phase = .idle }
        case .failure(let error):
            if phase == .loaded {
                notice = Notice(text: error.localizedDescription, tone: .warning)
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
        // A cleanup or a setting changed in Terminal shows here only when read again.
        measureCache(read.cachePath)
        if configuration != nil { await loadConfiguration() }
        guard current == generation else { return }
        // Refresh reads Discover's popular list again too once it has been shown.
        if popularState != .idle { await loadPopular(force: true) }
        await estimateCleanup()
    }

    /// `brew cleanup -n` for the overview's "space to free"; a failure leaves the tile saying it is unknown.
    private func estimateCleanup() async {
        guard let client, reclaimable == nil else { return }
        reclaimable = try? await client.cleanupPreview()
    }

    /// Reads again only what a change can have changed. Only the newest read is shown: a refresh that a newer one
    /// or ⌘R overtook leaves its parts to that one.
    private func refresh(_ requested: Set<HomebrewDataPart>) async {
        // ⌘R is reading everything already; this change's parts are read again after it.
        guard let client, let inventory, loadsInFlight == 0 else { return await load() }
        generation += 1
        let current = generation
        pendingParts.formUnion(requested)
        let parts = pendingParts
        beginReading()
        defer { endReading() }
        do {
            var packages = inventory.packages, outdated = inventory.outdated, services = inventory.services
            if parts.contains(.packages) {
                async let readPackages = client.packages()
                async let readOutdated = client.outdated()
                (packages, outdated) = try await (readPackages, readOutdated)
            }
            if parts.contains(.services) { services = try await client.services() }
            guard current == generation else { return }
            self.inventory = HomebrewInventory(packages: packages, outdated: outdated, services: services)
        } catch {
            guard current == generation else { return }
            notice = Notice(text: String(localized: "Liste yenilenemedi: \(error.localizedDescription)"), tone: .warning)
        }
        if parts.contains(.summary) {
            let read = Self.merged(await client.summary(), keeping: summary)
            guard current == generation else { return }
            summary = read
            cacheSize = nil
            measureCache(read.cachePath)
            reclaimable = nil
            await estimateCleanup()
        }
        if parts.contains(.configuration), configuration != nil { await loadConfiguration() }
        guard current == generation else { return }
        if parts.contains(.catalog) { await refreshDiscover() }
        guard current == generation else { return }
        pendingParts = []
    }

    private func beginReading() {
        readsInFlight += 1
        refreshing = true
    }

    private func endReading() {
        readsInFlight -= 1
        if readsInFlight == 0 { refreshing = false }
    }

    /// A new catalog or tap can add packages: what Discover remembered (the answers, the descriptions, the popular
    /// list) is dropped, and what it shows is read again.
    private func refreshDiscover() async {
        discoverDetails = [:]
        switch searchState {
        case .results, .failed:
            searchState = .idle
            await search(discoverQuery)
        case .idle, .searching, .invalid: break
        }
        if popularState != .idle { await loadPopular(force: true) }
    }

    /// After an unattended run, which always starts with `brew update`: the lists, the summary and what Discover
    /// shows are read again.
    func refreshAfterAutomaticUpdate() {
        guard phase == .loaded, !isRunning else { return }
        refreshTask = Task { [weak self] in await self?.refresh([.packages, .services, .summary, .catalog]) }
    }

    /// A value brew did not answer this time keeps the one read before, so a failed read never blanks the summary.
    static func merged(_ read: HomebrewSummary, keeping old: HomebrewSummary?) -> HomebrewSummary {
        HomebrewSummary(executable: read.executable, version: read.version ?? old?.version, prefix: read.prefix ?? old?.prefix,
                        cachePath: read.cachePath ?? old?.cachePath, lastUpdate: read.lastUpdate ?? old?.lastUpdate)
    }

    /// Measures the download cache; the size shown stays until the new one is known.
    private func measureCache(_ path: String?) {
        cacheTask?.cancel()
        guard let path else { return }
        let measure = measure
        cacheTask = Task { [weak self] in
            let size = await measure(path)
            guard !Task.isCancelled, let self else { return }
            self.cacheSize = size ?? .unknown
        }
    }

    // MARK: Lists

    /// Installed packages of the chosen kind that match the search and filter, for the Installed section.
    package var visiblePackages: [HomebrewPackage] {
        let query = installedSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        // The request filter is offered for formulae only; casks are always installed by name.
        let kind = kind, filter = kind == .formula ? requestFilter : .all
        let leafNames = filter == .leaves ? Set(inventory?.leaves.map(\.name) ?? []) : []
        return (inventory?.packages ?? []).filter { package in
            guard package.kind == kind else { return false }
            switch filter {
            case .all: break
            case .requested: guard package.installedOnRequest else { return false }
            case .dependencies: guard package.isDependency else { return false }
            case .leaves: guard leafNames.contains(package.name) else { return false }
            }
            guard !query.isEmpty else { return true }
            return package.name.localizedStandardContains(query) || package.title.localizedStandardContains(query)
                || (package.summary?.localizedStandardContains(query) ?? false)
        }
    }

    // MARK: Changes

    /// Starts a change; refused with a message while another runs.
    package func perform(_ operation: HomebrewOperation) {
        guard let client else { return }
        guard !isRunning else {
            notice = Notice(text: String(localized: "Önce süren işlem bitmeli: \(run?.title ?? "")"), tone: .warning)
            return
        }
        guard !autoUpdater.running else {
            notice = Notice(text: String(localized: "Otomatik güncelleme sürüyor; bitince yeniden dene."), tone: .warning)
            return
        }
        let command = operation.commandLine(brew: client.executable)
        run = Run(operation: operation, title: title(of: operation), command: command, state: .running)
        log.reset()
        changeGeneration += 1
        // A dry run shown before this change may no longer be what a cleanup or autoremove would do.
        clearPreviews()
        // The doctor's warnings and the repairs it offers describe the install as it was before this change.
        doctorReport = nil
        busy(true)
        let sink = log.sink
        let log = log
        let prompt = passwords?.begin(title: run?.title ?? command) { log.text }
        runTask = Task { [weak self] in
            var state: Run.State
            do {
                try await client.perform(operation, label: command, environment: prompt?.environment ?? [:], onOutput: sink)
                state = .succeeded
            } catch let error as HomebrewCommandError {
                state = Self.state(for: error)
            } catch {
                state = .failed(error.localizedDescription)
            }
            guard let self else { return }
            // A Cancel in the password prompt ends the step as the person asked, whatever sudo printed after it.
            if let prompt, self.passwords?.end(prompt.run) == true, state != .succeeded { state = .cancelled }
            self.finish(state, operation: operation)
            // A stopped change may have done part of its work. The reads run in a task of their own: this one is
            // cancelled, and brew started from it would be stopped at once.
            self.refreshing = true
            self.refreshTask = Task { [weak self] in await self?.refresh(operation.changes) }
        }
    }

    private func finish(_ state: Run.State, operation: HomebrewOperation) {
        busy(false)
        runTask = nil
        run?.state = state
        if case .uninstall = operation { removal = nil }
    }

    static func state(for error: HomebrewCommandError) -> Run.State {
        switch error {
        case .cancelled: .cancelled
        case .locked: .locked
        case .needsPassword(let command): .needsPassword(command: command)
        default: .failed(error.localizedDescription)
        }
    }

    #if DEBUG
    /// The helper request a test's scripted sudo makes, answered as the app's port would.
    func answerForTests(_ request: HomebrewAskpass.Request) async -> String? { await passwords?.answer(request) }
    #endif

    /// Asks brew to stop: SIGINT, then SIGTERM if it does not.
    package func cancelRun() { runTask?.cancel() }

    /// Tries the last change again, after another brew let go of the lock.
    package func retry() {
        guard let run, !run.isRunning else { return }
        perform(run.operation)
    }

    package func dismissRun() {
        guard run?.isRunning == false else { return }
        run = nil
        log.reset()
    }

    /// At quit: brew gets SIGINT now, not after MacPocket is gone.
    package func stopForQuit() { runTask?.cancel() }

    /// Upgrades what the Updates list shows, pinned packages left out.
    package func upgradeAll() {
        let ids = inventory?.upgradable.map(\.id) ?? []
        guard !ids.isEmpty else { return }
        perform(.upgradeAll(ids))
    }

    // MARK: Removal

    /// Asks brew which installed packages need it, then asks the person; a needed package is not offered for removal.
    package func requestUninstall(_ package: HomebrewPackage) async {
        guard let client, !isRunning else { return }
        removal = .checking(package)
        do {
            let dependents = try await client.dependents(of: package.id)
            guard removal == .checking(package) else { return }
            removal = dependents.isEmpty ? .confirm(package) : .blocked(package, dependents: dependents)
        } catch {
            removal = nil
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
    }

    /// Removes the package the confirmation named; the alert passes it, so the order in which SwiftUI closes the
    /// alert and runs the button does not matter.
    package func confirmUninstall(_ package: HomebrewPackage) {
        removal = nil
        perform(.uninstall(package.id))
    }

    // MARK: Maintenance

    package func runDoctor() async {
        guard let client, !doctorRunning else { return }
        doctorRunning = true
        defer { doctorRunning = false }
        let generation = changeGeneration
        do {
            let report = try await client.doctor()
            guard generation == changeGeneration else { return }
            doctorReport = report
            let record = DoctorRecord(date: now(), warningCount: report.warnings.count)
            lastDoctor = record
            if let data = try? JSONEncoder().encode(record) { defaults.set(data, forKey: Self.doctorKey) }
        } catch .cancelled {
            return
        } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
    }

    /// `brew cleanup -n`: what a cleanup would remove, before anything is removed.
    package func previewCleanup() async {
        guard let client, !previewing else { return }
        previewing = true
        defer { previewing = false }
        let generation = changeGeneration
        do {
            let preview = try await client.cleanupPreview()
            if generation == changeGeneration { cleanupPreview = preview }
        } catch .cancelled { return } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
    }

    /// `brew autoremove -n`: the dependencies nothing needs any more, before anything is removed.
    package func previewAutoremove() async {
        guard let client, !previewing else { return }
        previewing = true
        defer { previewing = false }
        let generation = changeGeneration
        do {
            let preview = try await client.autoremovePreview()
            if generation == changeGeneration { autoremovePreview = preview }
        } catch .cancelled { return } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
    }

    private func clearPreviews() {
        cleanupPreview = nil
        autoremovePreview = nil
    }

    package func dismissCleanupPreview() { cleanupPreview = nil }
    package func dismissAutoremovePreview() { autoremovePreview = nil }

    // MARK: Hand-off

    package func copy(_ text: String, confirmation: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        notice = Notice(text: confirmation, tone: .success)
    }

    /// `xcode-select --install`: macOS shows its own installer for the command line tools and asks there.
    package func installCommandLineTools() async {
        let result = try? await BoundedProcess.run("/usr/bin/xcode-select", ["--install"], timeout: 30)
        let said = ((result?.output ?? "") + (result?.errorOutput ?? "")).lowercased()
        notice = if result?.status == 0 {
            Notice(text: String(localized: "macOS’un kurulum penceresi açıldı; komut satırı araçlarını oradan kur."), tone: .success)
        } else if said.contains("already installed") {
            Notice(text: String(localized: "Komut satırı araçları zaten kurulu."), tone: .neutral)
        } else {
            Notice(text: String(localized: "Komut satırı araçlarının kurulumu açılamadı."), tone: .warning)
        }
    }

    package func openHomepage(_ package: HomebrewPackage) {
        guard let url = package.homepage else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Text

    /// A doctor repair in words, before it runs.
    package func repairText(_ operation: HomebrewOperation) -> String {
        switch operation {
        case .reinstall(let id): String(localized: "\(id.name) yeniden kurularak onarılabilir.")
        case .install(let id): String(localized: "Eksik olan \(id.name) kurulabilir.")
        default: title(of: operation)
        }
    }

    func title(of operation: HomebrewOperation) -> String {
        switch operation {
        case .upgrade(let id): String(localized: "\(id.name) güncelleniyor")
        case .upgradeAll: String(localized: "Tüm paketler güncelleniyor")
        case .install(let id): String(localized: "\(id.name) kuruluyor")
        case .reinstall(let id): String(localized: "\(id.name) yeniden kuruluyor")
        case .tap(let name): String(localized: "\(name) deposu ekleniyor")
        case .untap(let name): String(localized: "\(name) deposu kaldırılıyor")
        case .analytics(true): String(localized: "Homebrew analizleri açılıyor")
        case .analytics(false): String(localized: "Homebrew analizleri kapatılıyor")
        case .link(let names): String(localized: "\(names.formatted(.list(type: .and))) bağlanıyor")
        case .uninstall(let id): String(localized: "\(id.name) kaldırılıyor")
        case .pin(let id): String(localized: "\(id.name) sabitleniyor")
        case .unpin(let id): String(localized: "\(id.name) sabitlemesi kaldırılıyor")
        case .service(.start, let service): String(localized: "\(service.name) servisi başlatılıyor")
        case .service(.stop, let service): String(localized: "\(service.name) servisi durduruluyor")
        case .service(.restart, let service): String(localized: "\(service.name) servisi yeniden başlatılıyor")
        case .update: String(localized: "Homebrew güncelleniyor")
        case .cleanup: String(localized: "Homebrew temizleniyor")
        case .autoremove: String(localized: "Gereksiz bağımlılıklar kaldırılıyor")
        }
    }
}

/// The automatic update's schedule state and the last `brew doctor` describe this Mac's Homebrew, so settings export
/// leaves them out and Reset keeps them.
package enum HomebrewSettingsTransfer {
    package static let localStateKeys: Set<String> = [HomebrewAutoUpdateState.key, HomebrewModel.doctorKey]
}

/// The streamed output of the current change. Text arrives on a reader thread; it is gathered and handed to the
/// main thread in order, a batch at a time, so a chatty brew does not redraw the page per line.
@MainActor
@Observable
package final class HomebrewLog {
    /// Enough for any upgrade's log, in bytes; older lines are dropped first.
    static let characterLimit = 200_000

    package private(set) var text = ""
    /// Counts appends, so the view scrolls on a number instead of comparing the whole text.
    private(set) var revision = 0
    @ObservationIgnored private let pending = PendingText()

    /// Called from any thread with brew's output.
    nonisolated var sink: @Sendable (String) -> Void {
        let pending = pending
        return { [weak self] chunk in
            guard pending.append(chunk) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.drain() }
            }
        }
    }

    func reset() {
        _ = pending.take()
        text = ""
    }

    func append(_ chunk: String) {
        text += chunk
        // `utf8.count` is constant time for a native string, `count` would walk every character.
        if text.utf8.count > Self.characterLimit { text = String(decoding: text.utf8.suffix(Self.characterLimit), as: UTF8.self) }
        revision += 1
    }

    private func drain() {
        let chunk = pending.take()
        if !chunk.isEmpty { append(chunk) }
    }
}

/// Text waiting for the main thread. `append` says whether a drain must be scheduled (none is queued yet).
private final class PendingText: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var buffer = ""
    private var scheduled = false

    func append(_ chunk: String) -> Bool {
        lock.withLock {
            buffer += chunk
            defer { scheduled = true }
            return !scheduled
        }
    }

    func take() -> String {
        lock.withLock {
            defer {
                buffer = ""
                scheduled = false
            }
            return buffer
        }
    }
}
