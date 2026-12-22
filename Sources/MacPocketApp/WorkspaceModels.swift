import AppKit
import Combine
import MacPocketCore
import MacPocketHomebrew
import SwiftUI
import Synchronization

/// Removes validated requests: mode, administrator prompt text (nil = never elevate), launchd daemons to stop
/// first.
typealias UninstallRemoval = @Sendable ([FileTrashRequest], RemovalMode, String?, [String]) async -> [FileTrashResult]

/// The tabs of the Applications page. Raw values are the catalog and search IDs that open each tab.
enum ApplicationsSection: String, CaseIterable, Identifiable {
    case installed = "uninstaller", updates = "app-updater", leftovers = "app-leftovers"
    var id: String { rawValue }
    private var titleResource: LocalizedStringResource {
        switch self {
        case .installed: "Kaldırıcı"
        case .updates: "Güncelleyici"
        case .leftovers: "Artıklar"
        }
    }
    var title: String { String(localized: titleResource) }
    /// The leftovers section was called "Uygulama Kalıntıları"; the old name keeps finding it in search.
    var searchKeywords: String {
        self == .leftovers ? titleResource.bilingualSearchText + " Uygulama Kalıntıları App leftovers" : titleResource.bilingualSearchText
    }
    var symbol: String {
        switch self {
        case .installed: "trash"
        case .updates: "arrow.down.circle"
        case .leftovers: "square.dashed"
        }
    }
    /// Tabs that used to be standalone tools stay reachable from search; the rest open from the page itself.
    static let searchable: [ApplicationsSection] = [.leftovers]
    var detail: String {
        switch self {
        case .installed: String(localized: "Kurulu uygulamaları incele ve kaldır.")
        case .updates: String(localized: "Uygulamaların yeni sürümlerini kontrol et.")
        case .leftovers: String(localized: "Kaldırılan uygulamaların geride bıraktığı öğeleri bul.")
        }
    }
}

@MainActor
@Observable
final class ApplicationWorkspaceModel {
    var applications: [InstalledApplication] = []
    var casks: [HomebrewCask] = []
    var updates: [HomebrewCask] = []
    var updateSettings: ApplicationUpdateSettings {
        didSet {
            guard updateSettings != oldValue else { return }
            updateSettings.save(to: defaults)
            updatesCheckedAt = nil
            updateSourceResults = [:]
            remoteUpdates = []
            updates = []
            updateCheckCancelled = false
        }
    }
    private(set) var remoteUpdates: [ApplicationUpdateFinding] = []
    private(set) var updateSourceResults: [ApplicationUpdateSource: ApplicationUpdateSourceResult] = [:]
    private(set) var currentUpdateSource: ApplicationUpdateSource?
    private(set) var updateProgress: String?
    private(set) var updateCheckCancelled = false
    var loaded = false
    var busy = false
    var checkingUpdates = false
    var updatingToken: String?
    var packageAction = String(localized: "güncelleniyor")
    var updatesCheckedAt: Date?
    var failure: String?
    var resultMessage: String?
    /// Choosing a section (from the page, search or another page) opens the manager on it.
    var section: ApplicationsSection = .installed { didSet { showsManager = true } }
    /// False: the summary cards; true: the manager with sections, filters and the checklist.
    var showsManager = false
    var selection: String?
    var search = ""
    // Manager state.
    var checked = Set<String>()
    var filter: ApplicationFilter = .all
    var sort: ApplicationSort = .name
    var footprints: [String: ApplicationFootprint] = [:]
    var measuring = false
    var measureFailure: String?
    var installerFiles: [InstallerFile] = []
    var installerState: InstallerScanState = .idle
    /// What the last installer scan could not look at; nil when it saw everything.
    var installerNotice: String?
    /// Read again right before installer files are deleted; tests replace both.
    @ObservationIgnored var mountedDiskImages: @Sendable () async -> Set<String>? = { await InstallerFileScanner.mountedDiskImages() }
    @ObservationIgnored var removeInstallers: @Sendable ([FileTrashRequest]) async -> [FileTrashResult] = {
        await FileTrashService().remove($0, mode: .deletePermanently)
    }
    var batchProgress: String?
    @ObservationIgnored let footprintCache = ApplicationFootprintCache()
    @ObservationIgnored var measureTask: Task<Void, Never>?
    @ObservationIgnored var installerTask: Task<Void, Never>?
    @ObservationIgnored var batchTask: Task<Bool, Never>?
    /// Set by Stop; the checked-apps removal looks at it only before it starts the next app.
    @ObservationIgnored var batchStopRequested = false
    @ObservationIgnored private var additionalRoots: [URL] = []
    /// Application folders outside the standard ones that the inventory was pointed at (tests, `scan(roots:)`).
    @ObservationIgnored var extraUninstallRoots: [URL] = []
    /// Whether the person owns an app bundle; a root-owned one is removed in the administrator step.
    @ObservationIgnored var ownsBundle: @MainActor (URL) -> Bool = ApplicationWorkspaceModel.isOwnedByCurrentUser
    private let inventory = ApplicationInventory()
    private let homebrew = HomebrewApplications()
    /// Answers sudo when a cask's uninstall needs the administrator password; nil outside the app bundle.
    @ObservationIgnored var passwords: HomebrewPasswordPrompter? = HomebrewPasswordPrompter.shared
    private let updateScanner: ApplicationUpdateScanner
    private let uninstallProcesses: any UninstallProcessManaging
    private let uninstallRemoval: UninstallRemoval
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var settingsObserver: AnyCancellable?

    init(defaults: UserDefaults = .standard, updateScanner: ApplicationUpdateScanner = ApplicationUpdateScanner(),
         uninstallProcesses: any UninstallProcessManaging = ApplicationUninstallProcesses(),
         uninstallRemoval: @escaping UninstallRemoval = { requests, mode, prompt, labels in
             await FileTrashService().remove(requests, mode: mode, administratorPrompt: prompt, launchdLabels: labels)
         }) {
        self.updateScanner = updateScanner
        self.uninstallProcesses = uninstallProcesses
        self.uninstallRemoval = uninstallRemoval
        self.defaults = defaults
        updateSettings = ApplicationUpdateSettings.load(from: defaults)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([ApplicationUpdateSettings.storageKey], in: defaults, into: self, \.updateSettings,
                                                             load: ApplicationUpdateSettings.load(from:))
    }
    func uninstallPreparation(for application: InstalledApplication) -> UninstallPreparationModel {
        .init(application: application, service: uninstallProcesses)
    }

    var visibleRemoteUpdates: [ApplicationUpdateFinding] { remoteUpdates.filter { updateSettings.sources.contains($0.source) } }
    var visibleHomebrewUpdates: [HomebrewCask] { updateSettings.sources.contains(.homebrew) ? updates : [] }
    var availableUpdateCount: Int { visibleHomebrewUpdates.count + visibleRemoteUpdates.count }

    /// What the Applications page lists: built-in macOS apps can't be removed, so only App Store and other
    /// installs show. `applications` keeps the full inventory, which leftover detection and update matching
    /// rely on.
    var listedApplications: [InstalledApplication] { applications.filter { !$0.builtIn } }
    var selectedApplication: InstalledApplication? { listedApplications.first { $0.id == selection } }
    var filtered: [InstalledApplication] {
        listedApplications.filter { search.isEmpty || "\($0.name) \($0.bundleID)".localizedCaseInsensitiveContains(search) }
    }
    func load() async {
        guard !busy, !checkingUpdates else { return }
        busy = true
        defer { busy = false }
        do {
            applications = try await inventory.scan(roots: ApplicationInventory.defaultRoots + additionalRoots)
            loaded = true
            failure = nil
            checked.formIntersection(Set(listedApplications.map(\.id)))
            measureFootprints()
        }
        catch { failure = error.localizedDescription }
        // Read again on every load: a list that failed once (brew busy at login) must not stay empty all session.
        if let installed = try? await homebrew.installed() { casks = installed }
    }
    func chooseApplicationFolder() {
        guard !busy, !checkingUpdates, updatingToken == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = String(localized: "Envantere Ekle")
        panel.message = String(localized: "Standart Applications konumlarına ek olarak bu klasördeki uygulamalar incelenir.")
        if panel.runModal() == .OK, let root = panel.url {
            if !additionalRoots.contains(root) { additionalRoots.append(root) }
            Task { await load() }
        }
    }
    func checkUpdates() async {
        guard !busy, !checkingUpdates, updatingToken == nil, !updateSettings.sources.isEmpty else { return }
        checkingUpdates = true
        failure = nil
        updateCheckCancelled = false
        updateSourceResults = [:]
        remoteUpdates = []
        updates = []
        let settings = updateSettings
        let task = Task { [weak self] in
            guard let self else { return }
            defer { self.checkingUpdates = false; self.currentUpdateSource = nil; self.updateProgress = nil; self.updateTask = nil }
            if !self.loaded {
                do {
                    self.applications = try await self.inventory.scan(roots: ApplicationInventory.defaultRoots + self.additionalRoots)
                    self.loaded = true
                    self.casks = (try? await self.homebrew.installed()) ?? []
                } catch {
                    if Task.isCancelled { self.updateCheckCancelled = true } else { self.failure = error.localizedDescription }
                    return
                }
            }
            let candidates = self.applications.filter { self.cask(for: $0) == nil }
            for source in ApplicationUpdateSource.allCases where settings.sources.contains(source) {
                if Task.isCancelled { self.updateCheckCancelled = true; break }
                self.currentUpdateSource = source
                self.updateProgress = source.localizedTitle
                do {
                    let result: ApplicationUpdateSourceResult
                    if source == .homebrew {
                        let updates = try await self.homebrew.updates()
                        try Task.checkCancellation()
                        self.updates = updates
                        result = .init(checked: self.casks.count)
                    } else {
                        result = try await self.updateScanner.check(source, applications: candidates, settings: settings) { [weak self] done, total in
                            await MainActor.run { self?.updateProgress = String(localized: "\(source.localizedTitle) · \(done)/\(total) uygulama") }
                        }
                    }
                    try Task.checkCancellation()
                    self.updateSourceResults[source] = result
                    self.remoteUpdates += result.findings
                } catch {
                    if Task.isCancelled { self.updateCheckCancelled = true; break }
                    self.updateSourceResults[source] = .init(failures: [error.localizedDescription])
                }
            }
            self.updatesCheckedAt = Date()
        }
        updateTask = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
    func cancelUpdateCheck() { updateTask?.cancel() }
    func cask(for app: InstalledApplication) -> HomebrewCask? {
        HomebrewApplications.cask(managing: app.url.path, in: casks)
    }
    /// Installed application bundle that a Homebrew cask manages, used for icons in the updates list.
    func application(for cask: HomebrewCask) -> InstalledApplication? {
        let installed = casks.first { $0.token == cask.token }
        let names = Set((cask.applicationNames + (installed?.applicationNames ?? [])).map { URL(fileURLWithPath: $0).lastPathComponent })
        guard !names.isEmpty else { return nil }
        return applications.first { names.contains($0.url.lastPathComponent) && self.cask(for: $0)?.token == cask.token }
            ?? applications.first { names.contains($0.url.lastPathComponent) }
    }
    /// - Parameters:
    ///   - selected: the plan items the user ticked; ignored when `everything` is set.
    ///   - everything: "remove completely": the plan is rebuilt after the app quits and every item it proves is the
    ///     app's own, user data included, is removed, so files the app wrote while quitting do not survive. Name
    ///     matches and data another copy uses stay.
    /// Removal is permanent, so the space comes back at once. Items that need an administrator (/Library,
    /// root-owned bundles) are deleted together after one password prompt.
    @discardableResult
    func uninstall(_ plan: UninstallPlan, selected: Set<String>, everything: Bool = false) async -> Bool {
        let mode = RemovalMode.deletePermanently
        // A second click (or a second sheet) while one removal runs is refused, not queued.
        guard !busy, !checkingUpdates, updatingToken == nil else {
            failure = UninstallError.alreadyInProgress.localizedDescription
            return false
        }
        guard everything || (!selected.isEmpty && selected.isSubset(of: Set(plan.candidates.map(\.id)))) else {
            failure = String(localized: "Kaldırılacak öğeleri geçerli plandan seç.")
            return false
        }
        busy = true
        failure = nil
        resultMessage = nil
        var guarded: [BusyActivity] = []
        func guardTermination(_ activity: BusyActivity) {
            PocketOperationState.shared.begin(activity)
            guarded.append(activity)
        }
        defer {
            busy = false
            updatingToken = nil
            guarded.forEach(PocketOperationState.shared.end)
        }
        var results: [FileTrashResult] = [], packageResult = "", operationFailure: String?
        var failures: [String] = []
        let prompt = String(localized: "\(plan.application.name) ile ilişkili sistem dosyalarını silmek için yönetici izni gerekiyor.")
        func removal(_ candidates: [UninstallCandidate], mode: RemovalMode, prompt: String? = nil, labels: [String] = []) async -> [FileTrashResult] {
            await uninstallRemoval(candidates.map(\.request), mode, prompt, labels)
        }
        func stopAgents(_ candidates: [UninstallCandidate]) async {
            for candidate in candidates where candidate.request.url.deletingLastPathComponent().lastPathComponent == "LaunchAgents" {
                if let label = candidate.launchdLabel { await LaunchdJobs.stopUserAgent(label: label) }
            }
        }
        do {
            try await requireStopped(plan.application, validateBundle: true)
            // Graceful quit can save preferences. Refresh identities and keep only what was selected
            // (or, for a complete removal, everything the fresh scan finds).
            let fresh = try UninstallPlanner.plan(plan.application, home: plan.home, systemLibrary: plan.systemLibrary,
                                                  siblingIDs: plan.siblingIDs, others: plan.others)
            let chosen = everything ? fresh.completeCandidates : fresh.candidates.filter { selected.contains($0.id) }
            // realpath containment: nothing outside the application folders and the two Libraries is touched,
            // whatever the plan says. One bad item stops the whole removal before anything moves.
            let scope = uninstallScope(home: plan.home, systemLibrary: plan.systemLibrary)
            for candidate in chosen { try scope.validate(candidate) }
            var removedByHomebrew = false
            if chosen.contains(where: \.request.applicationBundle) {
                // Decided from Homebrew's list as it is now: removing a cask's app by hand leaves its record, and
                // brew later installs it again.
                do { casks = try await homebrew.installed() }
                catch HomebrewError.unavailable { casks = [] }
                catch { throw UninstallError.homebrewUnreadable(error.localizedDescription) }
            }
            if let cask = cask(for: plan.application), chosen.contains(where: \.request.applicationBundle) {
                try await requireStopped(plan.application, validateBundle: true)
                updatingToken = cask.token
                packageAction = String(localized: "kaldırılıyor")
                guardTermination(.homebrew)
                // Some casks remove a package receipt or a launch daemon with sudo, which needs the password.
                // brew's output tells the prompt a rejected password ("Sorry, try again") from a second step.
                let log = HomebrewUninstallLog()
                let passwordRun = passwords?.begin(title: "brew uninstall --cask \(cask.token)") { log.text }
                do {
                    packageResult = try await homebrew.uninstall(cask.token, environment: passwordRun?.environment ?? [:], onOutput: log.append)
                    if let passwordRun { passwords?.end(passwordRun.run) }
                } catch {
                    if let passwordRun, passwords?.end(passwordRun.run) == true { throw UninstallError.administratorPasswordDeclined }
                    throw error
                }
                removedByHomebrew = true
                casks = (try? await homebrew.installed()) ?? []
            }
            guardTermination(.uninstall)
            let userLevel = chosen.filter { !$0.isSystemLevel && !$0.request.applicationBundle }
            let systemLevel = chosen.filter(\.isSystemLevel)
            let bundle = removedByHomebrew ? [] : chosen.filter(\.request.applicationBundle)
            // A complete removal keeps going past a stubborn item and reports it at the end; a hand-picked
            // removal stops at the first failure and leaves the rest untouched.
            var halted = false
            func record(_ removed: [FileTrashResult]) {
                results += removed
                // Named, so the message says which file stayed, not only why.
                let failed = FileTrashResult.failures(in: removed).map { "\($0.name): \($0.reason)" }
                failures += failed
                if !failed.isEmpty, !everything { halted = true }
            }

            // 1. The user's own files, one at a time with a process check before each. Permission failures are
            //    set aside so a single password prompt can cover all of them.
            var needsAdministrator: [UninstallCandidate] = []
            for candidate in userLevel where !halted {
                try Task.checkCancellation()
                try await requireStopped(plan.application, validateBundle: !removedByHomebrew)
                await stopAgents([candidate])
                let removed = await removal([candidate], mode: mode)
                // A refused delete may have removed part of a folder; the retry checks against what is left.
                if removed.first?.permissionDenied == true { needsAdministrator.append(candidate.refreshed()) }
                else { record(removed) }
            }
            // 2. Everything that needs root in one go: denied user files and /Library items. A root-owned app joins
            //    them only when nothing in the batch runs its program; otherwise it waits for their results below.
            var elevated = needsAdministrator + systemLevel
            if let app = bundle.first, !ownsBundle(app.request.url), !elevated.contains(where: Self.runsTheApplication) { elevated += bundle }
            if !halted, !elevated.isEmpty {
                try Task.checkCancellation()
                try await requireStopped(plan.application, validateBundle: !removedByHomebrew)
                await stopAgents(elevated)
                let daemons = elevated.filter { $0.request.url.deletingLastPathComponent().lastPathComponent == "LaunchDaemons" }
                record(await removal(elevated, mode: mode, prompt: prompt, labels: daemons.compactMap(\.launchdLabel)))
            } else if halted { failures.append(String(localized: "Kalan öğelere dokunulmadı.")) }
            // 3. The application bundle last, and only once every system item and launchd job is gone: a daemon
            //    whose program was deleted with the app keeps being relaunched and failing.
            let bundleDone = elevated.contains { $0.request.applicationBundle }
            let jobs = Set(chosen.filter(Self.runsTheApplication).map(\.request.url.path))
            let jobSurvived = results.contains { !$0.succeeded && jobs.contains($0.source.path) }
            if !halted, !bundle.isEmpty, !bundleDone, jobSurvived {
                failures.append(String(localized: "Uygulama silinmedi çünkü sistem öğeleri kaldırılamadı."))
            } else if !halted, !bundle.isEmpty, !bundleDone {
                try Task.checkCancellation()
                try await requireStopped(plan.application, validateBundle: !removedByHomebrew)
                // A user-owned bundle can still be refused (App Management, root-owned files inside it): it gets
                // the same single administrator retry as everything else.
                let removed = await removal(bundle, mode: mode, prompt: prompt)
                record(removed)
            }
            if !failures.isEmpty {
                operationFailure = failures.prefix(3).joined(separator: "\n")
                    + (failures.count > 3 ? "\n" + String(localized: "ve \(failures.count - 3) öğe daha.") : "")
            }
        } catch is CancellationError { operationFailure = String(localized: "Kaldırma durduruldu; kalan öğelere dokunulmadı.") }
        catch { operationFailure = error.localizedDescription }
        if !results.isEmpty || !packageResult.isEmpty {
            let deleted = results.filter { $0.succeeded && $0.mode == .deletePermanently }.count
            let trashed = results.filter { $0.succeeded && $0.mode == .moveToTrash }.count
            // Uninstalling deletes for good; the Trash line only appears when something really went there.
            var lines: [String] = []
            if deleted > 0 || trashed == 0 { lines.append(RemovalMode.deletePermanently.completed(deleted)) }
            if trashed > 0 { lines.append(RemovalMode.moveToTrash.completed(trashed)) }
            if !packageResult.isEmpty { lines.append("Homebrew: \(packageResult)") }
            resultMessage = lines.joined(separator: "\n")
        }
        if !FileManager.default.fileExists(atPath: plan.application.url.path) {
            applications.removeAll { $0.id == plan.application.id }
        }
        failure = operationFailure
        if operationFailure == nil, resultMessage == nil { resultMessage = String(localized: "Seçili öğeler artık bu konumda yok.") }
        if operationFailure == nil { selection = nil }
        return operationFailure == nil
    }
    /// /Library items and launchd jobs start the app's program; they must be gone before the app is.
    private static func runsTheApplication(_ candidate: UninstallCandidate) -> Bool {
        candidate.isSystemLevel || ["LaunchAgents", "LaunchDaemons"].contains(candidate.request.url.deletingLastPathComponent().lastPathComponent)
    }
    /// A root-owned bundle (Xcode, some pkg installers) cannot be deleted by the user even inside a writable
    /// folder.
    private static func isOwnedByCurrentUser(_ url: URL) -> Bool {
        guard let owner = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.ownerAccountID] as? NSNumber else { return true }
        return owner.uint32Value == getuid()
    }
    private func requireStopped(_ application: InstalledApplication, validateBundle: Bool) async throws {
        let running = try await uninstallProcesses.inspect(application, validateBundle: validateBundle)
        guard running.isEmpty else { throw UninstallError.applicationRunning(name: application.name) }
        try Task.checkCancellation()
    }
    /// The folders an uninstall may take items from: the standard application folders, those the user added,
    /// and the user's and the machine's Library.
    func uninstallScope(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        systemLibrary: URL? = UninstallPlanner.defaultSystemLibrary) -> UninstallScope {
        .standard(home: home, additionalApplicationRoots: additionalRoots + extraUninstallRoots, systemLibrary: systemLibrary)
    }
    func upgrade(_ cask: HomebrewCask) async {
        guard !busy, !checkingUpdates, updatingToken == nil, !cask.pinned else { return }
        updatingToken = cask.token
        packageAction = String(localized: "güncelleniyor")
        failure = nil
        PocketOperationState.shared.begin(.homebrew)
        defer { updatingToken = nil; PocketOperationState.shared.end(.homebrew) }
        do {
            resultMessage = try await homebrew.upgrade(cask.token)
            updates = try await homebrew.updates()
            updatesCheckedAt = Date()
            await load()
        } catch { failure = error.localizedDescription }
    }
}

/// The output of one `brew uninstall --cask`, written as brew prints it and read by the password prompt.
final class HomebrewUninstallLog: Sendable {
    private let stored = Mutex("")

    var text: String { stored.withLock { $0 } }

    func append(_ chunk: String) { stored.withLock { $0 += chunk } }
}
