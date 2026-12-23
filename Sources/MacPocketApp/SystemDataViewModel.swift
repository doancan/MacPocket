import AppKit
import Combine
import MacPocketCore
import Observation
import os
import SwiftUI
import MacPocketUI

/// Opens Sistem Verisi from a notification, remembering which tab it should show.
@MainActor
enum SystemDataRouting {
    nonisolated static let notificationPrefix = "MacPocket.systemData."
    private(set) static var requestedTab: SystemDataViewModel.Tab?

    static func open(tab rawValue: String?, in model: PocketModel) {
        requestedTab = rawValue.flatMap(SystemDataViewModel.Tab.init(rawValue:))
        model.openMainWindow?()
        model.navigation.open(DiskManagerTab.systemData)
    }

    /// Opens Disk Temizleyici on the rows a search finds: how another page links to data it does not remove
    /// itself (ADR 0016). The search is left in the field, so the person sees why the list is short.
    static func show(search: String, tab: SystemDataViewModel.Tab = .items, expanding group: SystemDataGroup? = nil,
                     on page: SystemDataViewModel = .shared, opening open: OpenCatalogTargetAction) {
        page.filter = search
        page.tab = tab
        if let group { page.expandedGroups.insert(group) }
        open(.disk(.systemData))
    }

    /// The tab a notification asked for, once; nil when the page was opened normally.
    static func consumeRequestedTab() -> SystemDataViewModel.Tab? {
        defer { requestedTab = nil }
        return requestedTab
    }
}

/// State and actions of the Sistem Verisi page. Measuring and removing happen in the Core actors; this class
/// only holds what the page shows and turns clicks into those calls.
@MainActor
@Observable
final class SystemDataViewModel {
    enum Phase: Equatable { case idle, scanning(String), ready }
    enum Tab: String, CaseIterable, Identifiable {
        case items, projects, history, automation
        var id: String { rawValue }
    }
    enum Sort: String, CaseIterable, Identifiable {
        case size, idle, name
        var id: String { rawValue }
    }

    /// The page's one model. Pages are rebuilt on every visit; a model per view started a fresh full-disk
    /// scan each time and left the previous one running, so a few visits stacked several scans and froze the
    /// app.
    static let shared = SystemDataViewModel()

    static let rememberChangesKey = "MacPocket.systemData.rememberChanges"
    static let confirmDeleteWithAuthenticationKey = RemovalAuthentication.requiredKey
    static let uiStateKey = "MacPocket.systemData.uiState"
    static let hiddenKey = "MacPocket.systemData.hidden"
    /// Paths the person marked "keep" in the quick cleaner before it became a view of this page. They are
    /// honoured as hidden rows, so nothing that holds one is ever offered again.
    static let keptPathsKey = "MacPocket.cleanup.protected"
    static let freeUpSizes = [5, 10, 20, 50, 100]

    private(set) var phase = Phase.idle
    private(set) var items: [SystemDataItem] = []
    private(set) var report: SystemDataReport?
    private(set) var history = SystemDataHistory()
    private(set) var hiddenIDs: Set<String> {
        didSet {
            // Rows a settings import hid leave the list at once: what stays can be picked and cleaned.
            guard hiddenIDs != oldValue, !hiddenIDs.isEmpty else { return }
            items = shown(items)
            selection.formIntersection(Set(items.map(\.id)))
        }
    }
    private(set) var breakdowns: [String: [SystemDataBreakdownEntry]] = [:]
    private(set) var removing = false
    private(set) var authenticating = false
    private(set) var statusMessage: String?
    private(set) var errorMessage: String?
    private(set) var freeUpNote: String?
    private(set) var archives: [SystemDataArchiveRecord] = []
    /// The archive the person asked to delete, until they confirm or cancel.
    var archiveAwaitingDeletion: SystemDataArchiveRecord?
    private(set) var archivingID: String?
    private(set) var shrinkingID: String?
    @ObservationIgnored private var shrinkTask: Task<Void, Never>?
    /// Shrink or Archive is running, from the tap on: `shrinkingID` and `archivingID` follow only once the first
    /// folder's turn comes.
    private(set) var packing = false
    /// A scan empties the list and fills it again, so nothing in it may be changed meanwhile and none starts while a
    /// folder is being changed.
    var canChangeList: Bool { !isScanning && !removing && !packing }
    private(set) var scanProgress: SystemDataScanProgress?
    /// True after a permanent removal whose space did not come back: local snapshots probably still hold it.
    private(set) var snapshotsMayHoldSpace = false

    /// Changing the selection while a confirmation is open withdraws it: what was reviewed is no longer what
    /// is selected.
    var selection: Set<String> = [] { didSet { if selection != oldValue, pendingPreview != nil { pendingPreview = nil } } }
    /// The page remembers how it was left: which groups were open, how the list is sorted, which tab was
    /// showing.
    var expandedGroups: Set<SystemDataGroup> = [] { didSet { if expandedGroups != oldValue { saveUIState() } } }
    var expandedItems: Set<String> = []
    var filter = ""
    var sort = Sort.size { didSet { if sort != oldValue { saveUIState() } } }
    var tab = Tab.items { didSet { if tab != oldValue { saveUIState() } } }
    var pendingPreview: SystemDataRemovalPreview?

    @ObservationIgnored private let scanner: SystemDataScanner
    @ObservationIgnored private let remover: SystemDataRemover
    @ObservationIgnored private let archiver: SystemDataArchiver
    @ObservationIgnored private let shrinker: SystemDataShrinker
    @ObservationIgnored private let store: SystemDataHistoryStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let environment: SystemDataEnvironment
    @ObservationIgnored private let removalMode: () -> RemovalMode
    @ObservationIgnored private let summaryFile: URL?
    @ObservationIgnored private let authenticate: (String) async -> RemovalAuthentication
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var uiStateObserver: AnyCancellable?
    @ObservationIgnored private var hiddenObserver: AnyCancellable?
    /// Set while the stored page state is applied, so assigning its three parts does not save half of it back.
    @ObservationIgnored private var applyingStoredUIState = false

    /// Tests and the runtime audit pass a fixture environment and remover; the app uses the live ones.
    init(defaults: UserDefaults = .standard, store: SystemDataHistoryStore = SystemDataHistoryStore(),
         environment: SystemDataEnvironment = SystemDataViewModel.liveEnvironment, remover: SystemDataRemover = SystemDataViewModel.liveRemover,
         archiver: SystemDataArchiver = SystemDataArchiver(), shrinker: SystemDataShrinker = SystemDataShrinker(),
         removalMode: @escaping () -> RemovalMode = { RemovalModePreference.load() },
         summaryFile: URL? = SystemDataSummary.fileURL,
         authenticate: @escaping (String) async -> RemovalAuthentication = { await RemovalAuthentication.ask(reason: $0) }) {
        self.defaults = defaults
        self.environment = environment
        self.removalMode = removalMode
        self.summaryFile = summaryFile
        self.authenticate = authenticate
        self.store = store
        hiddenIDs = Self.storedHiddenIDs(in: defaults)
        scanner = SystemDataScanner(environment: environment)
        self.remover = remover
        self.archiver = archiver
        self.shrinker = shrinker
        uiState = Self.storedUIState(in: defaults)
        // Follows Settings › Import and Reset, so the next change on the page does not save the older state over them.
        uiStateObserver = DefaultsKeyObserver.shared.follow([Self.uiStateKey], in: defaults, into: self, \.uiState,
                                                            load: Self.storedUIState(in:))
        hiddenObserver = DefaultsKeyObserver.shared.follow([Self.hiddenKey], in: defaults, into: self, \.hiddenIDs,
                                                           load: Self.storedHiddenIDs(in:))
    }

    static func storedHiddenIDs(in defaults: UserDefaults) -> Set<String> { Set(defaults.stringArray(forKey: hiddenKey) ?? []) }

    /// The rows the person did not hide or keep, also while a scan was running.
    private func shown(_ rows: [SystemDataItem]) -> [SystemDataItem] {
        SystemDataReport(scannedAt: .now, items: rows, totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: true)
            .leavingOut(hidden: hiddenIDs, keptPaths: Self.keptPaths(in: defaults)).items
    }

    static func keptPaths(in defaults: UserDefaults) -> Set<String> { Set(defaults.stringArray(forKey: keptPathsKey) ?? []) }

    /// Hidden rows, counting each kept path as one.
    var hiddenCount: Int { hiddenIDs.count + Self.keptPaths(in: defaults).count }

    static var liveEnvironment: SystemDataEnvironment {
        var environment = SystemDataEnvironment(includeExternalProjects: SystemDataExternalVolumes.isEnabled(), installedAppName: { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path) }
        }, runningApplications: {
            NSWorkspace.shared.runningApplications.map { RunningApplicationInfo(bundleID: $0.bundleIdentifier, name: $0.localizedName) }
        })
        environment.includeExternalCleanup = SystemDataExternalVolumes.isCleanupEnabled()
        environment.keptOldCopies = DeveloperStorageRecordStore.liveKeptOldCopies
        return environment
    }

    static var liveRemover: SystemDataRemover {
        SystemDataRemover(runningAppName: { id in
            NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }?.localizedName
        }, gate: .shared)
    }

    private struct UIState: Codable, Equatable {
        var tab: String
        var sort: String
        var expandedGroups: [String]
        static let initial = UIState(tab: Tab.items.rawValue, sort: Sort.size.rawValue, expandedGroups: [])
    }

    /// The three remembered parts of the page as one value, so they can be read and followed together.
    private var uiState: UIState {
        get { UIState(tab: tab.rawValue, sort: sort.rawValue, expandedGroups: expandedGroups.map(\.rawValue).sorted()) }
        set {
            applyingStoredUIState = true
            defer { applyingStoredUIState = false }
            tab = Tab(rawValue: newValue.tab) ?? .items
            sort = Sort(rawValue: newValue.sort) ?? .size
            expandedGroups = Set(newValue.expandedGroups.compactMap(SystemDataGroup.init(rawValue:)))
        }
    }

    /// The saved page state with names it no longer knows dropped; the initial state when none is saved or it is unreadable.
    private static func storedUIState(in defaults: UserDefaults) -> UIState {
        guard let data = defaults.data(forKey: uiStateKey), let state = try? JSONDecoder().decode(UIState.self, from: data) else { return .initial }
        return UIState(tab: (Tab(rawValue: state.tab) ?? .items).rawValue, sort: (Sort(rawValue: state.sort) ?? .size).rawValue,
                       expandedGroups: state.expandedGroups.compactMap(SystemDataGroup.init(rawValue:)).map(\.rawValue).sorted())
    }

    private func saveUIState() {
        guard !applyingStoredUIState else { return }
        if let data = try? JSONEncoder().encode(uiState) { defaults.set(data, forKey: Self.uiStateKey) }
    }

    var rememberChanges: Bool {
        defaults.object(forKey: Self.rememberChangesKey) as? Bool ?? true
    }

    var isScanning: Bool { if case .scanning = phase { true } else { false } }

    // MARK: Scanning

    func startScan() {
        guard canChangeList else { return }
        // The list is emptied and refilled: an open confirmation would act on whatever is found so far.
        cancelRemoval()
        errorMessage = nil
        statusMessage = nil
        freeUpNote = nil
        phase = .scanning(String(localized: "Taramaya hazırlanıyor…"))
        scanProgress = nil
        projectFolderExists = [:]
        breakdowns = [:]
        beforeScan = (report, items)
        items = []
        let id = UUID()
        scanID = id
        scanTask = Task { [weak self] in
            guard let self else { return }
            let hidden = hiddenIDs
            let kept = Self.keptPaths(in: defaults)
            if rememberChanges { history = await store.load() }
            for await event in scanner.scan(hidden: hidden, keptPaths: kept) {
                // A stopped scan's events are dropped: its rows are incomplete.
                guard scanID == id else { break }
                switch event {
                case .phase(let text): phase = .scanning(text)
                case .progress(let reading): scanProgress = reading
                case .item(let item): items.append(item)
                case .finished(let finished): await finish(finished)
                }
            }
            if scanID == id, isScanning { phase = .ready }
        }
    }

    /// Shows the last finished scan on the first visit after launch, without scanning. Rows whose folders
    /// are gone are left out; removal checks every path again anyway.
    func restoreLastReport() async {
        guard !restoreAttempted else { return }
        restoreAttempted = true
        guard report == nil, !isScanning, items.isEmpty, rememberChanges else { return }
        history = await store.load()
        guard let saved = await store.loadLastReport(), report == nil, !isScanning else { return }
        let (oldCopies, explained) = await Task.detached(priority: .userInitiated) { [environment] in
            (environment.keptOldCopies(), SystemDataScanner.explainedLocations(home: environment.home, systemRoot: environment.systemRoot))
        }.value
        let restored = saved.restored(hidden: hiddenIDs, keptPaths: Self.keptPaths(in: defaults), keptOldCopies: oldCopies,
                                      explainedLocations: { explained })
        report = restored
        items = restored.items
        phase = .ready
        // Free space is read now; only the rows are from the saved scan. Nothing is written: the menu bar
        // summary may be newer (the daily scan) and must not shrink to what survived on disk.
        if let capacity = environment.capacity() {
            report = SystemDataReport(scannedAt: restored.scannedAt, items: items, totalBytes: capacity.totalBytes, freeBytes: capacity.availableBytes,
                                      purgeableBytes: capacity.purgeableBytes, complete: restored.complete,
                                      unreadablePlaces: restored.unreadablePlaces)
        }
    }
    @ObservationIgnored private var restoreAttempted = false

    /// "Durdur": the rows found so far are an incomplete list, and nothing may be cleaned from one. What was
    /// shown before the scan comes back (or nothing, after a first scan).
    func cancelScan() {
        guard isScanning else { return }
        scanID = UUID()
        scanTask?.cancel()
        Task { await scanner.cancel() }
        report = beforeScan?.report
        items = shown(beforeScan?.items ?? [])
        beforeScan = nil
        selection.formIntersection(Set(items.map(\.id)))
        scanProgress = nil
        phase = report == nil ? .idle : .ready
    }
    @ObservationIgnored private var scanID = UUID()
    @ObservationIgnored private var beforeScan: (report: SystemDataReport?, items: [SystemDataItem])?

    private func finish(_ scanned: SystemDataReport) async {
        let finished = scanned.leavingOut(hidden: hiddenIDs, keptPaths: Self.keptPaths(in: defaults))
        scanProgress = nil
        report = finished
        items = finished.items
        SystemDataSummary(report: finished).publish(to: defaults, file: summaryFile)
        selection.formIntersection(Set(items.map(\.id)))
        if rememberChanges, !Task.isCancelled {
            do {
                history = try await store.update { $0.record(finished) }
                try await store.saveLastReport(finished)
            } catch { errorMessage = error.localizedDescription }
        }
        phase = .ready
    }

    // MARK: Derived lists

    /// Items matching the search field. Selection survives the filter; `selectedOffScreenCount` says how many
    /// it hides.
    var visibleItems: [SystemDataItem] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        return items.filter { SystemDataSearch.matches(query, item: $0) }
    }

    var groups: [(group: SystemDataGroup, items: [SystemDataItem], bytes: Int64)] {
        let byGroup = Dictionary(grouping: visibleItems.filter { $0.group != .projects }, by: \.group)
        return byGroup.map { group, members in
            (group, sorted(members), members.reduce(0) { $0 + $1.sizeBytes })
        }.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.group.rawValue < $1.group.rawValue }
    }

    var projects: [SystemDataProjectFootprint] {
        SystemDataProjectGrouping.footprints(items: visibleItems) { [self] path in
            // The tab redraws on every checkbox; each project folder is looked up once per scan.
            if let known = projectFolderExists[path] { return known }
            let exists = !SystemDataDerivedData.projectIsGone(path)
            projectFolderExists[path] = exists
            return exists
        }
    }
    @ObservationIgnored private var projectFolderExists: [String: Bool] = [:]

    private func sorted(_ members: [SystemDataItem]) -> [SystemDataItem] {
        switch sort {
        case .size: members.sorted { $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.id < $1.id }
        case .idle: members.sorted { ($0.idleDays() ?? -1) != ($1.idleDays() ?? -1) ? ($0.idleDays() ?? -1) > ($1.idleDays() ?? -1) : $0.id < $1.id }
        case .name: members.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    var selectedItems: [SystemDataItem] { items.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.sizeBytes } }
    var selectedOffScreenCount: Int {
        let visible = Set(visibleItems.map(\.id))
        return selection.subtracting(visible).count
    }
    var growthAlerts: [SystemDataGrowthAlert] { history.growthAlerts() }
    var returnedItems: [SystemDataReturnedItem] { history.returnedItems(current: items) }

    func change(of item: SystemDataItem) -> Int64? {
        history.change(forItem: item.id, currentBytes: item.sizeBytes, overDays: 7)
    }

    func trend(of item: SystemDataItem) -> [Double] {
        history.trend(forItem: item.id).map(Double.init)
    }

    var weeklyChange: Int64? {
        guard let report else { return nil }
        return history.totalChange(currentBytes: report.systemDataBytes, overDays: 7)
    }

    // MARK: Selection

    func toggle(_ item: SystemDataItem) {
        guard item.isRemovable else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func toggleProject(_ members: [SystemDataItem]) {
        let ids = Set(members.map(\.id))
        if ids.isSubset(of: selection) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    /// Ticks every Safe item on screen, or unticks them when they already are. The Trash is never among them.
    func toggleSafe() {
        let safe = Set(visibleItems.filter(SystemDataAutoClean.isSafeCandidate).map(\.id))
        guard !safe.isEmpty else { return }
        if safe.isSubset(of: selection) { selection.subtract(safe) } else { selection.formUnion(safe) }
        freeUpNote = nil
    }

    /// Projects whose folder is gone (their build output is the safest thing to free) and parts untouched for
    /// `days`.
    func selectIdleProjects(days: Int = 60) {
        let deleted = projects.filter(\.isDeleted).flatMap(\.items)
        let idle = items.filter { $0.projectPath != nil && ($0.idleDays() ?? 0) >= days }
        selection.formUnion((deleted + idle).filter(\.isRemovable).map(\.id))
    }

    func clearSelection() { selection = []; freeUpNote = nil }

    /// What the one-tap button removes: Safe items that need no password, with their apps closed, and no app's
    /// own cache folder.
    var cleanableNow: [SystemDataItem] { classifySafeItems().cleanable }

    /// Safe rows the one-tap button leaves out, with why; the page names them next to the button so the number
    /// it shows is never mistaken for everything Safe.
    var skippedSafeItems: [(item: SystemDataItem, block: SystemDataCleanBlock)] { classifySafeItems().skipped }

    /// One pass over the Safe rows with one snapshot of the running apps, so the two lists always agree.
    private func classifySafeItems() -> (cleanable: [SystemDataItem], skipped: [(item: SystemDataItem, block: SystemDataCleanBlock)]) {
        let running = Set(environment.runningApplications().compactMap(\.bundleID))
        var cleanable: [SystemDataItem] = []
        var skipped: [(item: SystemDataItem, block: SystemDataCleanBlock)] = []
        for item in items where SystemDataAutoClean.isSafeCandidate(item) {
            if let block = SystemDataAutoClean.block(for: item, runningBundleIDs: running, home: environment.home,
                                                     temporaryDirectory: environment.temporaryDirectory) {
                skipped.append((item, block))
            } else {
                cleanable.append(item)
            }
        }
        return (cleanable, skipped)
    }

    func skipReason(_ block: SystemDataCleanBlock) -> String {
        switch block {
        case .appOpen(let bundleID): String(localized: "\(appName(bundleID)) açık. Kapatınca temizlenir.")
        case .needsPassword: String(localized: "Parola istiyor.")
        case .pickByHand: String(localized: "Uygulama önbellekleri elle seçilir.")
        }
    }

    /// "3 GB atlandı: Xcode açık. Kapatınca temizlenir." Nil when one tap leaves nothing Safe out.
    var skippedSummary: String? {
        let skipped = skippedSafeItems
        guard !skipped.isEmpty else { return nil }
        let bytes = skipped.reduce(Int64(0)) { $0 + $1.item.sizeBytes }
        let running = environment.runningApplications()
        var seen = Set<String>()
        let openApps = skipped.compactMap { entry -> String? in
            guard case .appOpen(let bundleID) = entry.block else { return nil }
            return appName(bundleID, among: running)
        }.filter { seen.insert($0).inserted }
        var reasons: [String] = []
        if !openApps.isEmpty { reasons.append(String(localized: "\(openApps.joined(separator: ", ")) açık. Kapatınca temizlenir.")) }
        if skipped.contains(where: { $0.block == .needsPassword }) { reasons.append(skipReason(.needsPassword)) }
        if skipped.contains(where: { $0.block == .pickByHand }) { reasons.append(skipReason(.pickByHand)) }
        return String(localized: "\(pocketDiskBytes(bytes)) atlandı: \(reasons.joined(separator: " "))")
    }

    /// The name people know an app by: the running app's, else the installed one's, else its identifier.
    private func appName(_ bundleID: String, among running: [RunningApplicationInfo]? = nil) -> String {
        (running ?? environment.runningApplications()).first { $0.bundleID == bundleID }?.name
            ?? environment.installedAppName(bundleID) ?? bundleID
    }

    /// How old a saved scan may be before one tap cleans from it: rows change (apps open, caches move), so after
    /// a day the page asks for a rescan first.
    static let oneTapReportLifetime: TimeInterval = 86_400

    var needsRescanBeforeCleaning: Bool {
        guard let report else { return false }
        return environment.now().timeIntervalSince(report.scannedAt) > Self.oneTapReportLifetime
    }

    /// One tap from the overview: select exactly the cleanable Safe items and show the confirmation with
    /// every command.
    func cleanSafeNow() {
        let ids = Set(cleanableNow.map(\.id))
        guard !ids.isEmpty, !needsRescanBeforeCleaning, canChangeList else { return }
        selection = ids
        freeUpNote = nil
        requestRemoval()
    }

    /// Reads the disk again so "free space" moves as soon as something was removed, without a new scan.
    private func refreshCapacity() async {
        guard let current = report else { return }
        let capacity = environment.capacity()
        report = SystemDataReport(scannedAt: current.scannedAt, items: items, totalBytes: capacity?.totalBytes ?? current.totalBytes,
                                  freeBytes: capacity?.availableBytes ?? current.freeBytes,
                                  purgeableBytes: capacity?.purgeableBytes ?? current.purgeableBytes,
                                  complete: current.complete, unreadablePlaces: current.unreadablePlaces)
        guard let report else { return }
        SystemDataSummary(report: report).publish(to: defaults, file: summaryFile)
        // What was removed stays gone on the next launch, too. A failed save would bring removed rows back
        // then, so it is logged and shown; a problem of the operation itself takes precedence on screen.
        guard rememberChanges else { return }
        do {
            try await store.saveLastReport(report)
        } catch {
            Self.logger.error("Saving the last report failed: \(error.localizedDescription)")
            if errorMessage == nil { errorMessage = error.localizedDescription }
        }
    }
    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "SystemData")

    var unreadablePlaces: Int { report?.unreadablePlaces ?? 0 }

    /// A permanent removal of at least 100 MB that returned under half of it: something else is still holding
    /// the blocks (APFS local snapshots keep deleted files until they expire). Moving to the Trash frees
    /// nothing by design, so it never counts.
    static func spaceDidNotComeBack(mode: RemovalMode, freedBytes: Int64, freeBefore: Int64?, freeAfter: Int64?) -> Bool {
        guard mode == .deletePermanently, freedBytes >= 100_000_000, let freeBefore, let freeAfter, freeBefore > 0, freeAfter > 0 else { return false }
        return freeAfter - freeBefore < freedBytes / 2
    }

    func dismissSnapshotNotice() { snapshotsMayHoldSpace = false }

    /// Opens the confirmation for the local snapshots, with the same commands and the same choice as any
    /// other removal.
    func removeSnapshots() {
        let snapshots = items.filter { $0.group == .snapshots }
        guard !snapshots.isEmpty, canChangeList else { return }
        snapshotsMayHoldSpace = false
        selection = Set(snapshots.map(\.id))
        requestRemoval()
    }

    func freeUp(gigabytes: Int) {
        let plan = FreeUpPlanner.plan(items: items, targetBytes: Int64(gigabytes) * 1_000_000_000)
        selection = Set(plan.selectedIDs)
        let size = ByteCountFormatter.string(fromByteCount: plan.selectedBytes, countStyle: .file)
        if plan.reachesTarget {
            freeUpNote = plan.includesReview
                ? String(localized: "\(gigabytes) GB için \(plan.selectedIDs.count) öğe seçildi (\(size)); Güvenli olanlar yetmediği için bazı “İncele” öğeleri de dahil.")
                : String(localized: "\(gigabytes) GB için yalnızca Güvenli \(plan.selectedIDs.count) öğe seçildi (\(size)).")
        } else {
            let short = ByteCountFormatter.string(fromByteCount: plan.shortfallBytes, countStyle: .file)
            freeUpNote = String(localized: "Her şeyi silsen bile \(gigabytes) GB’a \(short) yetmiyor; yalnızca Güvenli öğeler seçildi (\(size)).")
        }
    }

    // MARK: Hiding and breakdown

    func hide(_ item: SystemDataItem) {
        hiddenIDs.insert(item.id)
        defaults.set(hiddenIDs.sorted(), forKey: Self.hiddenKey)
        items.removeAll { $0.id == item.id }
        selection.remove(item.id)
        if !removing, pendingPreview?.lines.contains(where: { $0.id == item.id }) == true { cancelRemoval() }
    }

    func unhideAll() {
        hiddenIDs = []
        defaults.removeObject(forKey: Self.hiddenKey)
        defaults.removeObject(forKey: Self.keptPathsKey)
        startScan()
    }

    func loadBreakdown(for item: SystemDataItem) async {
        guard breakdowns[item.id] == nil, !item.paths.isEmpty else { return }
        let scan = scanID
        let entries = await SystemDataBreakdown.topEntries(of: item.paths)
        // Read before the scan that started meanwhile: the row shows what the scan found.
        guard scan == scanID else { return }
        breakdowns[item.id] = entries
    }

    func reveal(_ item: SystemDataItem) {
        let urls = item.paths.map { URL(fileURLWithPath: $0) }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    // MARK: Removal

    func requestRemoval(of subset: [SystemDataItem]? = nil) {
        let chosen = (subset ?? selectedItems).filter(\.isRemovable)
        guard !chosen.isEmpty, canChangeList else { return }
        confirmationProblem = nil
        pendingPreview = SystemDataRemovalPlanner.preview(items: chosen, mode: removalMode(), home: environment.home,
                                                          temporaryDirectory: environment.temporaryDirectory)
    }

    /// Why the open confirmation didn't go through (the identity check failed); belongs to that confirmation
    /// alone, so no other operation's error shows in it.
    private(set) var confirmationProblem: String?

    func cancelRemoval() { pendingPreview = nil; confirmationProblem = nil }

    /// The mode was changed in the open confirmation: the plan is rebuilt so what it shows is what runs. While
    /// the identity prompt is up, the changed plan withdraws that confirmation.
    func removalModeChanged() {
        guard let preview = pendingPreview, !removing, preview.mode != removalMode() else { return }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let chosen = preview.lines.compactMap { byID[$0.id] }
        pendingPreview = chosen.isEmpty ? nil : SystemDataRemovalPlanner.preview(items: chosen, mode: removalMode(), home: environment.home,
                                                                                 temporaryDirectory: environment.temporaryDirectory)
    }

    /// With the identity check on, a failed or dismissed prompt leaves the confirmation open to retry or cancel.
    /// Only this button is gated: automatic cleanup and Shortcuts are unattended or already explicit.
    func confirmRemoval() async {
        guard let preview = pendingPreview, !removing, !authenticating else { return }
        if RemovalAuthentication.isRequired(defaults: defaults) {
            authenticating = true
            let gate = await RemovalAuthentication.gate(defaults: defaults, reason: String(localized: "seçilen öğeleri silmek için"),
                                                        ask: authenticate)
            authenticating = false
            switch gate {
            case .proceed: break
            case .cancelled:
                confirmationProblem = nil
                return
            case .denied(let message):
                confirmationProblem = message
                return
            }
            // Changing the selection while the prompt is up withdraws the confirmation.
            guard pendingPreview == preview else { return }
        }
        let ids = Set(preview.lines.map(\.id))
        let chosen = items.filter { ids.contains($0.id) }
        // Every row the person confirmed, or none: a row that left the list since is never dropped quietly.
        guard chosen.count == ids.count else {
            cancelRemoval()
            errorMessage = String(localized: "Liste onaydan sonra değişti; hiçbir şey silinmedi. Yeniden seçip onayla.")
            return
        }
        pendingPreview = nil
        removing = true
        errorMessage = nil
        statusMessage = nil
        defer { removing = false }
        let prompt = String(localized: "MacPocket seçtiğin sistem verisini kaldırmak için yönetici izni istiyor.")
        let outcomes = await remover.remove(chosen, mode: preview.mode, administratorPrompt: prompt)
        let succeeded = outcomes.filter(\.succeeded)
        let notRemoved = outcomes.filter { !$0.succeeded }

        let now = Date()
        let byID = Dictionary(chosen.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if rememberChanges, !outcomes.isEmpty {
            let records = outcomes.compactMap { outcome in
                byID[outcome.itemID].map { SystemDataDeletionRecord(outcome: outcome, item: $0, date: now, mode: preview.mode) }
            }
            do {
                history = try await store.update { history in records.forEach { history.recordDeletion($0) } }
            } catch {
                errorMessage = String(localized: "Silme geçmişi kaydedilemedi: \(error.localizedDescription)")
            }
        }
        let gone = Set(succeeded.map(\.itemID))
        items.removeAll { gone.contains($0.id) }
        selection.subtract(gone)
        // The Trash row and commands delete for good in either mode; only the other rows can have gone to the Trash.
        let permanent = Set(preview.lines.filter(\.alwaysPermanent).map(\.id))
        let emptiedTrash = Set(preview.lines.filter(\.emptiesTrash).map(\.id))
        let deleted = preview.mode == .deletePermanently ? succeeded : succeeded.filter { permanent.contains($0.itemID) }
        let movedToTrash = preview.mode == .deletePermanently ? [] : succeeded.filter { !permanent.contains($0.itemID) }
        func bytes(_ outcomes: [SystemDataRemovalOutcome]) -> Int64 { outcomes.reduce(0) { $0 + $1.sizeBytes } }
        func text(_ outcomes: [SystemDataRemovalOutcome]) -> String { pocketDiskBytes(bytes(outcomes)) }
        let freeBefore = report?.freeBytes
        await refreshCapacity()
        snapshotsMayHoldSpace = Self.spaceDidNotComeBack(mode: .deletePermanently, freedBytes: bytes(deleted), freeBefore: freeBefore, freeAfter: report?.freeBytes)
            && items.contains { $0.group == .snapshots }
        var summary: [String] = []
        if !movedToTrash.isEmpty {
            summary.append(String(localized: "\(movedToTrash.count) öğe Çöp Sepeti’ne taşındı (\(text(movedToTrash))); alan Çöp Sepeti boşaltılınca geri gelir."))
        }
        if !deleted.isEmpty {
            if movedToTrash.isEmpty {
                summary.append(String(localized: "\(deleted.count) öğe kaldırıldı; \(text(deleted)) boşaldı."))
            } else if deleted.allSatisfy({ emptiedTrash.contains($0.itemID) }) {
                summary.append(String(localized: "Çöp Sepeti boşaltıldı; \(text(deleted)) boşaldı."))
            } else {
                summary.append(String(localized: "\(deleted.count) öğe kalıcı olarak silindi; \(text(deleted)) boşaldı."))
            }
        }
        let freedNothing = succeeded.filter(\.freedNothing)
        if let first = freedNothing.first {
            summary.append(freedNothing.count == 1
                ? String(localized: "\(first.title): komut başarılı oldu ama diskte yer açılmadı.")
                : String(localized: "\(freedNothing.count) komut başarılı oldu ama diskte yer açmadı."))
        }
        if let hint = SystemDataDockerRestartHint.suggestion(removed: succeeded.compactMap { byID[$0.itemID] }, available: items) { summary.append(hint) }
        statusMessage = summary.isEmpty ? nil : summary.joined(separator: " ")
        if let problems = Self.problemSummary(notRemoved) { errorMessage = problems }
    }

    /// One line for the items that were skipped or failed, naming the first of each with its reason.
    static func problemSummary(_ outcomes: [SystemDataRemovalOutcome]) -> String? {
        var parts: [String] = []
        let failed = outcomes.filter { $0.status == .failed }
        let skipped = outcomes.filter { $0.status == .skipped }
        if let first = failed.first {
            parts.append(failed.count == 1
                ? "\(first.title): \(first.error ?? "")"
                : String(localized: "\(failed.count) öğe kaldırılamadı. İlki: \(first.title): \(first.error ?? "")"))
        }
        if let first = skipped.first {
            parts.append(skipped.count == 1
                ? String(localized: "Atlandı: \(first.title): \(first.error ?? "")")
                : String(localized: "\(skipped.count) öğe atlandı. İlki: \(first.title): \(first.error ?? "")"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Shrink

    func startShrinking(_ subset: [SystemDataItem]) {
        // A second click before the first one's task runs would take its place, and Stop would miss the running one.
        guard canChangeList, shrinkTask == nil else { return }
        shrinkTask = Task {
            await shrink(subset)
            shrinkTask = nil
        }
    }

    /// Files already done stay compressed; the one being worked on keeps its original.
    func stopShrinking() { shrinkTask?.cancel() }

    /// Stores the item's folders compressed in place. Nothing is deleted and every path keeps working.
    func shrink(_ subset: [SystemDataItem]) async {
        guard canChangeList else { return }
        packing = true
        defer { packing = false }
        let chosen = await offeredNow(subset.filter(\.isShrinkable))
        guard !chosen.isEmpty else { return }
        statusMessage = nil
        var saved: Int64 = 0, done = 0
        var firstProblem: String?
        for item in chosen {
            guard !Task.isCancelled else { break }
            shrinkingID = item.id
            var itemSaved: Int64 = 0
            for path in item.paths where !Task.isCancelled {
                do {
                    let result = try await shrinker.shrink(folder: path, guardRoot: item.projectPath)
                    itemSaved += result.savedBytes
                    if let stoppedBy = result.stoppedBy {
                        firstProblem = firstProblem ?? String(localized: "\(item.title): bir kısmı sıkıştırıldı, sonra işlem durdu. \(stoppedBy.localizedDescription)")
                    }
                } catch { firstProblem = firstProblem ?? "\(item.title): \(error.localizedDescription)" }
            }
            if itemSaved > 0, let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index] = items[index].resized(to: max(0, items[index].sizeBytes - itemSaved))
                breakdowns[item.id] = nil
                saved += itemSaved
                done += 1
            }
        }
        shrinkingID = nil
        await refreshCapacity()
        if done > 0 {
            statusMessage = String(localized: "\(done) öğe sıkıştırıldı; \(ByteCountFormatter.string(fromByteCount: saved, countStyle: .file)) kazanıldı. Hiçbir şey silinmedi, tüm yollar çalışmaya devam ediyor.")
        }
        if let firstProblem { errorMessage = firstProblem }
    }

    // MARK: Archives

    func loadArchives() async { await reloadArchives(keepingActionError: false) }

    /// An unreadable list keeps the rows already shown and says why. After an action, that action's own error is
    /// the one shown.
    private func reloadArchives(keepingActionError: Bool = true) async {
        do { archives = try await archiver.records() } catch {
            if !keepingActionError || errorMessage == nil { errorMessage = error.localizedDescription }
        }
    }

    /// Packs the given folders into verified archives, one after another, and drops them from the list once
    /// safe.
    /// The rows still Disk Temizleyici's to act on. A tool moved since the scan makes its old folder the Storage
    /// Location's (ADR 0016), so the kept old copies are read again now; a row reaching one is named, not touched.
    private func offeredNow(_ rows: [SystemDataItem]) async -> [SystemDataItem] {
        errorMessage = nil
        guard !rows.isEmpty else { return [] }
        let oldCopies = await Task.detached(priority: .userInitiated) { [environment] in environment.keptOldCopies() }.value
        let refused = rows.filter { !SystemDataDeveloperManaged.shownOnly($0, keptOldCopies: oldCopies).isRemovable }
        if let first = refused.first {
            errorMessage = "\(first.title): \(SystemDataRemovalError.managedByDeveloper.localizedDescription)"
        }
        return rows.filter { row in !refused.contains { $0.id == row.id } }
    }

    func archive(_ subset: [SystemDataItem]) async {
        guard canChangeList else { return }
        packing = true
        defer { packing = false }
        let chosen = await offeredNow(subset.filter(\.isArchivable))
        guard !chosen.isEmpty else { return }
        statusMessage = nil
        var saved: Int64 = 0, done = 0
        for item in chosen {
            archivingID = item.id
            do {
                let record = try await archiver.archive(folder: item.paths[0], title: item.title)
                saved += record.savedBytes
                done += 1
                items.removeAll { $0.id == item.id }
                selection.remove(item.id)
            } catch {
                errorMessage = "\(item.title): \(error.localizedDescription)"
                break
            }
        }
        archivingID = nil
        await refreshCapacity()
        await reloadArchives()
        if done > 0 {
            statusMessage = String(localized: "\(done) klasör arşivlendi; \(ByteCountFormatter.string(fromByteCount: saved, countStyle: .file)) kazanıldı. Gerektiğinde “Arşivler”den geri yükleyebilirsin.")
        }
    }

    func restore(_ record: SystemDataArchiveRecord) async {
        errorMessage = nil
        do { try await archiver.restore(record); statusMessage = String(localized: "“\(record.title)” geri yüklendi.") }
        catch { errorMessage = "\(record.title): \(error.localizedDescription)" }
        await reloadArchives()
    }

    func requestArchiveDeletion(_ record: SystemDataArchiveRecord) {
        guard !authenticating else { return }
        archiveAwaitingDeletion = record
    }

    /// The confirmed deletion: the folder cannot come back, so it passes the same identity check as other removals.
    func deleteArchive(_ record: SystemDataArchiveRecord) async {
        guard !authenticating else { return }
        errorMessage = nil
        statusMessage = nil
        authenticating = true
        let gate = await RemovalAuthentication.gate(defaults: defaults, reason: String(localized: "seçilen öğeleri silmek için"),
                                                    ask: authenticate)
        authenticating = false
        switch gate {
        case .proceed: break
        case .cancelled: return
        case .denied(let message):
            errorMessage = message
            return
        }
        do {
            try await archiver.deleteArchive(record)
            statusMessage = String(localized: "“\(record.title)” arşivi silindi.")
        } catch {
            errorMessage = "\(record.title): \(error.localizedDescription)"
        }
        await refreshCapacity()
        await reloadArchives()
    }

    /// Takes a record whose archive is missing off the list; an archive that exists is never deleted here.
    func removeArchiveRecord(_ record: SystemDataArchiveRecord) async {
        errorMessage = nil
        statusMessage = nil
        do { try await archiver.removeRecord(record) } catch { errorMessage = "\(record.title): \(error.localizedDescription)" }
        await reloadArchives()
    }

    // MARK: History

    func eraseHistory() async {
        do {
            try await store.erase()
            history = SystemDataHistory()
        } catch {
            errorMessage = String(localized: "Geçmiş silinemedi: \(error.localizedDescription)")
        }
    }

    func setRememberChanges(_ remember: Bool) async {
        defaults.set(remember, forKey: Self.rememberChangesKey)
        if remember { history = await store.load() } else { await eraseHistory() }
    }
}
