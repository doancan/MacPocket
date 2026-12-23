import AppKit
import MacPocketCore
import SwiftUI
import MacPocketUI

/// The views of the Alan Haritası tab. Raw values are stored, so they stay stable.
enum AreaMapMode: String, CaseIterable, Identifiable {
    case map, large, folders, stale, duplicates
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .map: "Harita"
        case .large: "Büyük Dosyalar"
        case .folders: "Klasörler"
        case .stale: "Eski Dosyalar"
        case .duplicates: "Yinelenen Dosyalar"
        }
    }

    var symbol: String {
        switch self {
        case .map: "square.grid.3x3.square"
        case .large: "doc.richtext"
        case .folders: "folder"
        case .stale: "clock.arrow.circlepath"
        case .duplicates: "doc.on.doc"
        }
    }

    var isList: Bool { self != .map }
}

/// What the list views show: any combination of file type, minimum size and minimum age.
struct AreaMapFilter: Equatable {
    var kinds: Set<SpaceLensKind> = []
    var minimumBytes: Int64 = 0
    var olderThanDays = 0

    var isActive: Bool { !kinds.isEmpty || minimumBytes > 0 || olderThanDays > 0 }

    static let sizeSteps: [Int64] = [10_000_000, 100_000_000, 1_000_000_000]
    /// Types worth offering; "folder" and the synthetic remainder are not file types.
    static let offeredKinds: [SpaceLensKind] = [.image, .video, .audio, .archive, .diskImage, .document, .code, .package, .other]

    func accepts(_ row: AreaMapRow, now: Date) -> Bool {
        if !kinds.isEmpty, !kinds.contains(row.kind) { return false }
        if row.allocatedBytes < minimumBytes { return false }
        if olderThanDays > 0, row.modified > now.addingTimeInterval(-Double(olderThanDays) * 86_400) { return false }
        return true
    }
}

/// One line of a list view.
struct AreaMapRow: Identifiable, Equatable {
    let path: String
    let name: String
    let kind: SpaceLensKind
    /// Stored because the table sorts by it and a computed localized title would be rebuilt per comparison.
    let kindTitle: String
    let allocatedBytes: Int64
    let logicalBytes: Int64
    let modified: Date
    /// Set in the duplicates view: the group's position and whether this copy is the one kept.
    var group: Int?
    var groupSize = 0
    var isKeeper = false

    var id: String { path }
    var parent: String { (path as NSString).deletingLastPathComponent }
    var url: URL { URL(fileURLWithPath: path) }
    var isFolder: Bool { kind == .folder || kind == .package }

    init(path: String, name: String, kind: SpaceLensKind, allocatedBytes: Int64, logicalBytes: Int64, modified: Date) {
        self.path = path
        self.name = name
        self.kind = kind
        kindTitle = kind.title
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.modified = modified
    }
}

/// An item that can be removed: it carries the identity captured at scan time.
struct AreaMapEntry: Equatable {
    let path: String
    let name: String
    let kind: SpaceLensKind
    let allocatedBytes: Int64
    let identity: FileIdentity
}

struct AreaMapLocation: Identifiable, Equatable {
    let url: URL
    let title: String
    let symbol: String
    /// Free bytes of a mounted volume; nil for folders.
    let freeBytes: Int64?
    var id: String { url.path }
}

enum DuplicateStatus: Equatable {
    case idle
    case running(DuplicateProgress)
    case ready
    case failed(String)

    var isRunning: Bool { if case .running = self { true } else { false } }
}

/// Alan Haritası: one scan per folder feeds the treemap, the file lists and the duplicate finder, and one
/// selection and one removal flow serve all of them.
@MainActor
@Observable
final class AreaMapModel {
    static let rootKey = "MacPocket.areaMap.root"
    static let modeKey = "MacPocket.areaMap.mode"
    static let lastSizesKey = "MacPocket.areaMap.lastSizes"
    /// How deep the "Klasörler" list descends below the scanned root.
    static let folderListDepth = 3

    private(set) var rootURL: URL?
    var mode: AreaMapMode { didSet { if mode != oldValue { defaults.set(mode.rawValue, forKey: Self.modeKey); rebuildRows() } } }
    var filter = AreaMapFilter() { didSet { if filter != oldValue { rebuildRows() } } }

    private(set) var tree: SpaceLensNode?
    private(set) var catalog = FileCatalog() { didSet { indexCatalog() } }
    private(set) var scannedAt: Date?
    private(set) var limitReached = false
    private(set) var stoppedEarly = false
    private(set) var unreadablePaths: [String] = []
    private(set) var scanning = false
    private(set) var working = false
    /// The Touch ID or password prompt before a removal is up.
    private(set) var authenticating = false
    /// Folder being expanded (a deeper level loaded on demand); nil during a full scan.
    private(set) var expandingPath: String?
    private(set) var progress: StorageScanControl.Snapshot?
    var currentPath: String?
    var failure: String?
    var resultMessage: String?

    private(set) var selection = Set<String>() { didSet { refreshSelection() } }
    /// What a removal would act on: the selection without items below another selected item.
    private(set) var selectedEntries: [AreaMapEntry] = []
    private(set) var selectedBytes: Int64 = 0

    private(set) var duplicateGroups: [DuplicateGroup] = []
    private(set) var duplicateStatus = DuplicateStatus.idle
    /// The copy kept per group when the person chose another than the default; by group id.
    private(set) var keeperOverrides: [String: String] = [:]
    /// Groups the selection would leave without a copy; kept current by `refreshSelection` and `duplicatesChanged`
    /// because the tray reads it several times per render.
    private(set) var groupsWithoutSurvivor: [DuplicateGroup] = []

    private(set) var rows: [AreaMapRow] = []
    private(set) var locations: [AreaMapLocation] = []

    @ObservationIgnored private var catalogIndex: [String: CatalogFile] = [:]
    @ObservationIgnored private var control: StorageScanControl?
    @ObservationIgnored private(set) var operation: Task<Void, Never>?
    @ObservationIgnored private var duplicateTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let trashService: FileTrashService
    @ObservationIgnored private let quickLook: QuickLookPanel
    @ObservationIgnored private let authenticate: (String) async -> RemovalAuthentication

    init(defaults: UserDefaults = .standard, trashService: FileTrashService = FileTrashService(), quickLook: QuickLookPanel = .shared,
         authenticate: @escaping (String) async -> RemovalAuthentication = { await RemovalAuthentication.ask(reason: $0) }) {
        self.defaults = defaults
        self.trashService = trashService
        self.quickLook = quickLook
        self.authenticate = authenticate
        mode = defaults.string(forKey: Self.modeKey).flatMap(AreaMapMode.init(rawValue:)) ?? .map
        rootURL = defaults.string(forKey: Self.rootKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    var busy: Bool { scanning || working || authenticating }
    var hasScan: Bool { tree != nil }

    /// A scan that ended early (stopped, or out of time or entries), or that could not read everything.
    var isPartial: Bool { tree.map { !$0.complete } ?? false }
    var duplicateCount: Int { duplicateGroups.count }

    // MARK: Navigation

    var current: SpaceLensNode? {
        guard let tree else { return nil }
        return currentPath.flatMap { tree.node(at: $0) } ?? tree
    }

    /// Nodes from the scanned root down to the current folder.
    var breadcrumb: [SpaceLensNode] {
        guard let tree else { return [] }
        var trail = [tree]
        guard let target = currentPath, target != tree.path else { return trail }
        var node = tree
        while node.path != target, let next = node.children?.first(where: {
            $0.kind == .folder && (target == $0.path || target.hasPrefix($0.path + "/"))
        }) {
            trail.append(next)
            node = next
        }
        return trail
    }

    func goTo(_ path: String) {
        guard !busy else { return }
        currentPath = path == tree?.path ? nil : path
    }

    func goUp() {
        let trail = breadcrumb
        guard trail.count > 1 else { return }
        goTo(trail[trail.count - 2].path)
    }

    /// Opens a folder in the map: drills down at once when its children are loaded, otherwise scans it first.
    func enter(_ path: String) {
        guard !busy, let node = tree?.node(at: path), node.kind == .folder else { return }
        mode = .map
        guard node.needsExpansion else { currentPath = path; return }
        expand(node)
    }

    /// Double click: folders open in the map, files open in Quick Look.
    func activate(_ path: String) {
        if tree?.node(at: path)?.kind == .folder { enter(path) } else { quickLook.show([URL(fileURLWithPath: path)]) }
    }

    // MARK: Locations

    /// Folder and volume lookups touch the disk, so they run off the main actor.
    func refreshLocations() {
        Task { [weak self] in
            let list = await Task.detached(priority: .utility) { Self.readLocations() }.value
            self?.locations = list
        }
    }

    private nonisolated static func readLocations() -> [AreaMapLocation] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var list = [AreaMapLocation(url: home, title: String(localized: "Ev"), symbol: "house", freeBytes: nil)]
        for (folder, title, symbol) in [("Downloads", String(localized: "İndirilenler"), "arrow.down.circle"),
                                        ("Documents", String(localized: "Belgeler"), "doc"),
                                        ("Desktop", String(localized: "Masaüstü"), "menubar.dock.rectangle")] {
            let url = home.appendingPathComponent(folder, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) { list.append(AreaMapLocation(url: url, title: title, symbol: symbol, freeBytes: nil)) }
        }
        let keys: [URLResourceKey] = [.volumeIsRootFileSystemKey, .volumeLocalizedNameKey]
        for volume in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
            guard volume.path.hasPrefix("/Volumes/"), (try? volume.resourceValues(forKeys: [.volumeIsRootFileSystemKey]))?.volumeIsRootFileSystem != true,
                  let capacity = try? VolumeCapacity.read(volume) else { continue }
            list.append(AreaMapLocation(url: volume, title: capacity.name, symbol: "externaldrive", freeBytes: capacity.importantAvailableBytes))
        }
        return list
    }

    /// Bytes measured by the last scan of a folder, shown on the location cards.
    func lastScanBytes(for url: URL) -> Int64? {
        (defaults.dictionary(forKey: Self.lastSizesKey)?[url.path] as? NSNumber)?.int64Value
    }

    private func rememberSize(_ bytes: Int64, of url: URL) {
        var sizes = defaults.dictionary(forKey: Self.lastSizesKey) ?? [:]
        sizes[url.path] = NSNumber(value: bytes)
        defaults.set(sizes, forKey: Self.lastSizesKey)
    }

    func chooseFolder() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Haritala")
        panel.message = String(localized: "Seçtiğin klasör haritalanır. Bağlantılar takip edilmez, diğer diskler atlanır.")
        if let rootURL { panel.directoryURL = rootURL }
        if panel.runModal() == .OK, let url = panel.url { scan(url) }
    }

    /// Makes `url` the location without scanning it; the scan starts when the person asks.
    func use(_ url: URL, mode newMode: AreaMapMode? = nil) {
        guard !busy else { return }
        if url != rootURL { discardResults() }
        setRoot(url)
        if let newMode { mode = newMode }
    }

    private func setRoot(_ url: URL) {
        rootURL = url
        defaults.set(url.path, forKey: Self.rootKey)
    }

    // MARK: Scanning

    func scan(_ url: URL? = nil) {
        guard !busy else { return }
        if let url { setRoot(url) }
        guard let root = rootURL else { return }
        cancelDuplicates()
        let control = StorageScanControl(maximumDuration: 90, maximumEntries: 5_000_000)
        self.control = control
        scanning = true
        expandingPath = nil
        failure = nil
        resultMessage = nil
        progress = nil
        operation = Task { [weak self] in
            let poller = pollProgress(control) { self?.progress = $0 }
            defer { poller.cancel() }
            do {
                let report = try await SpaceLensScanner().scan(root, control: control)
                self?.apply(report)
            } catch is CancellationError {
            } catch {
                self?.failure = error.localizedDescription
            }
            self?.scanning = false
            self?.control = nil
        }
    }

    private func apply(_ report: SpaceLensReport) {
        discardResults()
        tree = report.root
        catalog = report.catalog
        scannedAt = report.scannedAt
        limitReached = report.limitReached
        stoppedEarly = report.stopped
        unreadablePaths = report.unreadablePaths
        setRoot(report.root.url)
        // A stopped or cut-off scan measured part of the location; its size would mislead on the location card.
        if !report.stopped, !report.limitReached { rememberSize(report.root.allocatedBytes, of: report.root.url) }
        rebuildRows()
        findDuplicates()
    }

    private func discardResults() {
        cancelDuplicates()
        tree = nil
        catalog = FileCatalog()
        scannedAt = nil
        limitReached = false
        stoppedEarly = false
        unreadablePaths = []
        currentPath = nil
        selection = []
        duplicateGroups = []
        keeperOverrides = [:]
        duplicateStatus = .idle
        resultMessage = nil
        rebuildRows()
    }

    /// "Durdur": ends the walk and keeps what was measured as a partial result. Loading one deeper folder has
    /// no useful partial result (its size would disagree with the folders above), so that is cancelled.
    func stop() {
        if expandingPath != nil { cancel() } else { control?.stop() }
    }

    /// Cancels for real: nothing of the running scan is kept.
    func cancel() {
        control?.cancel()
        operation?.cancel()
    }

    private func expand(_ node: SpaceLensNode) {
        let control = StorageScanControl(maximumDuration: 60, maximumEntries: 3_000_000)
        self.control = control
        scanning = true
        expandingPath = node.path
        failure = nil
        progress = nil
        operation = Task { [weak self] in
            let poller = pollProgress(control) { self?.progress = $0 }
            defer { poller.cancel() }
            do {
                var options = SpaceLensOptions()
                options.collectsCatalog = false  // the full scan already listed everything below this folder
                let report = try await SpaceLensScanner().scan(node.url, options: options, control: control)
                guard let self, let tree else { return }
                // A deeper scan replaces the summary node; sizes above it are unchanged because both measure the
                // same subtree.
                self.tree = tree.replacing(node.path, with: report.root)
                if report.limitReached { limitReached = true }
                currentPath = node.path
                rebuildRows()
            } catch is CancellationError {
            } catch {
                self?.failure = error.localizedDescription
            }
            self?.scanning = false
            self?.expandingPath = nil
            self?.control = nil
        }
    }

    /// Resolves once the running scan or removal has finished.
    func waitUntilIdle() async {
        await operation?.value
        await duplicateTask?.value
    }

    // MARK: Duplicates

    func findDuplicates() {
        cancelDuplicates()
        let files = catalog.large
        guard !files.isEmpty else { duplicateStatus = .ready; return }
        let box = DuplicateProgressBox()
        duplicateStatus = .running(DuplicateProgress(completedBytes: 0, totalBytes: 0))
        duplicateTask = Task { [weak self] in
            let poller = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    if let value = box.value, case .running = self?.duplicateStatus { self?.duplicateStatus = .running(value) }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            defer { poller.cancel() }
            do {
                let groups = try await DuplicateFinder().groups(in: files) { box.value = $0 }
                guard let self, !Task.isCancelled else { return }
                duplicateGroups = groups
                duplicatesChanged()
                duplicateStatus = .ready
            } catch is CancellationError {
                // The cancelling caller sets the next status.
            } catch {
                self?.duplicateStatus = .failed(error.localizedDescription)
            }
        }
    }

    func cancelDuplicates() {
        guard let task = duplicateTask else { return }
        task.cancel()
        duplicateTask = nil
        if case .running = duplicateStatus { duplicateStatus = .idle }
    }

    /// The copy of a group that stays: the person's choice, else the oldest.
    func keeper(of group: DuplicateGroup) -> CatalogFile {
        keeperOverrides[group.id].flatMap { path in group.files.first { $0.path == path } } ?? group.defaultKeeper
    }

    func setKeeper(_ path: String) {
        guard let group = duplicateGroups.first(where: { $0.files.contains { $0.path == path } }) else { return }
        keeperOverrides[group.id] = path
        rebuildRows()
    }

    /// Selects every copy except the one kept in each group.
    func selectExtraCopies() {
        var extra = Set<String>()
        for group in duplicateGroups {
            let kept = keeper(of: group).path
            extra.formUnion(group.files.map(\.path).filter { $0 != kept })
        }
        selection = extra
    }

    /// Groups the selection would leave without a copy: every copy is selected or inside a selected folder,
    /// and at least one copy was picked as a copy. Removing a whole folder alone is its own decision and is not
    /// blocked because duplicates happen to live in it.
    private func refreshGroupsWithoutSurvivor() {
        guard !selection.isEmpty else {
            groupsWithoutSurvivor = []
            return
        }
        groupsWithoutSurvivor = duplicateGroups.filter { group in
            group.files.contains { selection.contains($0.path) } && group.files.allSatisfy { isCovered($0.path, by: selection) }
        }
    }

    private func duplicatesChanged() {
        refreshGroupsWithoutSurvivor()
        rebuildRows()
    }

    /// Why the selection cannot be removed, or nil when it can.
    var removalRefusal: String? {
        groupsWithoutSurvivor.isEmpty ? nil : String(localized: "Her yinelenen grupta en az bir kopya kalmalı.")
    }

    // MARK: Selection

    func isSelected(_ path: String) -> Bool { selection.contains(path) }

    func toggle(_ path: String) {
        guard entry(at: path) != nil else { return }
        if selection.contains(path) { selection.remove(path) } else { selection.insert(path) }
    }

    func select(_ paths: Set<String>) { selection = paths.filter { entry(at: $0) != nil } }

    func add(_ paths: Set<String>) { selection.formUnion(paths.filter { entry(at: $0) != nil }) }

    func clearSelection() { selection = [] }

    /// A table reports its own selection; items selected elsewhere (another view or folder) must survive it.
    func replaceSelection(among visible: Set<String>, with chosen: Set<String>) {
        selection = selection.subtracting(visible).union(chosen.filter { entry(at: $0) != nil })
    }

    /// What can be removed at `path`: a tree node, or a catalog file deeper than the tree reaches.
    func entry(at path: String) -> AreaMapEntry? {
        if let node = tree?.node(at: path), node.kind != .remainder, path != tree?.path, let identity = node.identity {
            return AreaMapEntry(path: path, name: node.name, kind: node.kind, allocatedBytes: node.allocatedBytes, identity: identity)
        }
        if let file = catalogIndex[path] {
            return AreaMapEntry(path: path, name: file.name, kind: file.kind, allocatedBytes: file.allocatedBytes, identity: file.identity)
        }
        return nil
    }

    private func indexCatalog() {
        catalogIndex = Dictionary((catalog.large + catalog.stale).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func refreshSelection() {
        refreshGroupsWithoutSurvivor()
        guard !selection.isEmpty else {
            selectedEntries = []
            selectedBytes = 0
            return
        }
        // A selected folder already covers what is selected inside it; counting both would double the size.
        let top = selection.filter { path in !isAncestorSelected(of: path) }
        selectedEntries = top.compactMap(entry(at:)).sorted { $0.allocatedBytes == $1.allocatedBytes ? $0.path < $1.path : $0.allocatedBytes > $1.allocatedBytes }
        selectedBytes = selectedEntries.reduce(0) { $0 + $1.allocatedBytes }
    }

    private func isAncestorSelected(of path: String) -> Bool {
        var current = path
        while true {
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current || parent.isEmpty { return false }
            if selection.contains(parent) { return true }
            current = parent
        }
    }

    // MARK: Row building

    private func rebuildRows() {
        let now = Date()
        let source: [AreaMapRow]
        switch mode {
        case .map: source = []
        case .large: source = catalog.large.map(Self.row)
        case .stale: source = catalog.stale.map(Self.row)
        case .folders: source = folderRows()
        case .duplicates: source = duplicateRows()
        }
        rows = filter.isActive && mode != .map ? source.filter { filter.accepts($0, now: now) } : source
    }

    private static func row(_ file: CatalogFile) -> AreaMapRow {
        AreaMapRow(path: file.path, name: file.name, kind: file.kind, allocatedBytes: file.allocatedBytes,
                   logicalBytes: file.logicalBytes, modified: file.modifiedAt)
    }

    /// Folders and packages of the tree down to `folderListDepth`, largest first.
    private func folderRows() -> [AreaMapRow] {
        guard let tree else { return [] }
        var result: [AreaMapRow] = []
        func visit(_ node: SpaceLensNode, depth: Int) {
            for child in node.children ?? [] where child.kind == .folder || child.kind == .package {
                result.append(AreaMapRow(path: child.path, name: child.name, kind: child.kind, allocatedBytes: child.allocatedBytes,
                                         logicalBytes: child.logicalBytes, modified: Date(timeIntervalSince1970: Double(child.modifiedSeconds))))
                if depth < Self.folderListDepth { visit(child, depth: depth + 1) }
            }
        }
        visit(tree, depth: 1)
        return result.sorted { $0.allocatedBytes == $1.allocatedBytes ? $0.path < $1.path : $0.allocatedBytes > $1.allocatedBytes }
    }

    /// Copies stay adjacent: groups in their own order (most reclaimable first), the kept copy first.
    private func duplicateRows() -> [AreaMapRow] {
        var result: [AreaMapRow] = []
        for (index, group) in duplicateGroups.enumerated() {
            let kept = keeper(of: group)
            for file in [kept] + group.files.filter({ $0.path != kept.path }) {
                var row = Self.row(file)
                row.group = index + 1
                row.groupSize = group.files.count
                row.isKeeper = file.path == kept.path
                result.append(row)
            }
        }
        return result
    }

    // MARK: Actions

    func quickLook(_ paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        quickLook.show(urls)
    }

    func open(_ paths: [String]) { paths.forEach { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) } }

    func reveal(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }

    func copyPaths(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    // MARK: Removal

    /// Removes the selected items, permanently or through the Trash. Every item is revalidated against the
    /// identity captured at scan time right before it goes; trees, catalog and duplicate groups are updated
    /// together afterwards.
    func removeSelection(mode removalMode: RemovalMode = RemovalModePreference.load()) {
        guard !busy, let root = tree?.url else { return }
        if let refusal = removalRefusal {
            failure = refusal
            return
        }
        let entries = selectedEntries
        // A folder with anything newer inside than the scan's start is refused: the confirmed size never held it.
        let requests = entries.map { FileTrashRequest(url: URL(fileURLWithPath: $0.path), identity: $0.identity, root: root,
                                                      unchangedSince: scannedAt) }
        guard !requests.isEmpty else { return }
        let askFirst = RemovalAuthentication.isRequired(defaults: defaults)
        // Busy while the prompt is up, so a second removal cannot ask again.
        if askFirst { authenticating = true } else { working = true }
        failure = nil
        resultMessage = nil
        operation = Task { [weak self] in
            guard let self else { return }
            // The same setting as Disk Temizleyici's: a failed or dismissed check removes nothing.
            if askFirst {
                let gate = await RemovalAuthentication.gate(defaults: defaults, reason: String(localized: "seçilen öğeleri silmek için"),
                                                            ask: authenticate)
                authenticating = false
                switch gate {
                case .proceed: break
                case .cancelled: return
                case .denied(let message):
                    failure = message
                    return
                }
                // Changing the selection while the prompt was up withdraws the confirmation; duplicate groups
                // may have changed too, so the one-copy rule is checked again.
                guard selectedEntries.map(\.path) == entries.map(\.path) else {
                    failure = String(localized: "Seçim değiştiği için hiçbir şey silinmedi.")
                    return
                }
                if let refusal = removalRefusal {
                    failure = refusal
                    return
                }
                working = true
            }
            var hashing = false
            if case .running = duplicateStatus { hashing = true }
            cancelDuplicates()
            PocketOperationState.shared.begin(.diskCleanup)
            // Checked against the disk right before deleting, after any prompt: a kept copy edited, moved or
            // deleted since the scan no longer holds the content, so its copies stay.
            let unprotected = copiesWithoutIntactKeeper(requests)
            let results = await trashService.remove(requests.filter { !unprotected.paths.contains($0.url.path) }, mode: removalMode)
            let moved = Set(results.filter(\.succeeded).map(\.id))
            let freed = entries.filter { moved.contains($0.path) }.reduce(Int64(0)) { $0 + $1.allocatedBytes }
            applyRemoval(moved)
            resultMessage = moved.isEmpty ? nil : Self.removalSummary(mode: removalMode, count: moved.count, bytes: freed)
            // Kept copies and items that failed stay selected, so the person can see them and try again.
            var problems = unprotected.messages
            if let summary = FileTrashResult.failureSummary(FileTrashResult.failures(in: results)) { problems.append(summary) }
            if !problems.isEmpty, !moved.isEmpty { problems.append(String(localized: "Kaldırılamayanlar seçili kaldı.")) }
            failure = problems.isEmpty ? nil : problems.joined(separator: "\n")
            working = false
            PocketOperationState.shared.end(.diskCleanup)
            if hashing { findDuplicates() }
        }
    }

    /// Copies about to be deleted whose group would keep no copy that still matches the scan, with one message
    /// per such group naming the copy that was meant to stay.
    private func copiesWithoutIntactKeeper(_ requests: [FileTrashRequest]) -> (paths: Set<String>, messages: [String]) {
        let removed = Set(requests.map(\.url.path))
        var paths = Set<String>()
        var messages: [String] = []
        for group in duplicateGroups where group.files.contains(where: { removed.contains($0.path) }) && group.intactCopy(outside: removed) == nil {
            paths.formUnion(group.files.map(\.path).filter(removed.contains))
            // The copy meant to stay: the one outside the removal (the kept copy, unless the person picked it).
            let name = group.files.first { !isCovered($0.path, by: removed) }?.name ?? keeper(of: group).name
            messages.append(String(localized: "“\(name)” taramadan sonra değişti ya da kaldırıldı; içerik kaybolmasın diye kopyaları silinmedi. Yeniden tara."))
        }
        return (paths, messages)
    }

    private func applyRemoval(_ moved: Set<String>) {
        guard !moved.isEmpty, var updated = tree else { return }
        // Files below the retained depth or folded into a remainder have no node to drop; their ancestors shrink.
        let unlisted = moved.filter { updated.node(at: $0) == nil }.compactMap { catalogIndex[$0] }
        updated = updated.removing(moved)
        for file in unlisted {
            updated = updated.removing(unlisted: SpaceLensRemoval(path: file.path, allocatedBytes: file.allocatedBytes,
                                                                  logicalBytes: file.logicalBytes))
        }
        tree = updated
        catalog = catalog.removing(moved)
        duplicateGroups = duplicateGroups.compactMap { $0.removing(moved) }
        let keptOverrides = keeperOverrides.filter { id, path in
            duplicateGroups.first { $0.id == id }?.files.contains { $0.path == path } == true
        }
        if keptOverrides != keeperOverrides { keeperOverrides = keptOverrides }
        // Assigning the selection refreshes `groupsWithoutSurvivor` against the groups updated above.
        selection = selection.filter { !isCovered($0, by: moved) }
        if let path = currentPath, tree?.node(at: path) == nil { currentPath = nil }
        rebuildRows()
    }

    private static func removalSummary(mode: RemovalMode, count: Int, bytes: Int64) -> String {
        mode == .deletePermanently
            ? String(localized: "\(count) öğe kalıcı olarak silindi (\(pocketDiskBytes(bytes))). Alan hemen açıldı; işlem geri alınamaz.")
            : String(localized: "\(count) öğe Çöp Sepeti’ne taşındı (\(pocketDiskBytes(bytes))). Finder’daki Çöp Sepeti’nden geri alabilirsin; alan Çöp Sepeti boşaltılınca açılır.")
    }
}

/// Latest duplicate-finder progress, written by the hashing workers and read by a poller, so the main actor
/// is not woken for every megabyte.
private final class DuplicateProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: DuplicateProgress?
    var value: DuplicateProgress? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
