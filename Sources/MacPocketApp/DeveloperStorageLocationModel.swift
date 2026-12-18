import AppKit
import Foundation
import MacPocketCore

/// The state of Geliştirici › Depolama Yeri: which drive, which tools, where each one is now and what moving
/// them would take. Every change goes through `DeveloperStorageEngine`; this model only plans and shows.
@MainActor @Observable
final class DeveloperStorageLocationModel {
    struct ToolRow: Identifiable, Equatable {
        let tool: DeveloperStorageTool
        let location: String
        var size: DeveloperStorageSize
        var measuring: Bool
        let isPresent: Bool
        let entry: DeveloperStorageEntry?
        var id: DeveloperStorageTool { tool }
    }

    enum Activity: Equatable {
        case idle
        case loading
        case moving(DeveloperStorageTool?)
        case undoing
        case checkingUndo
        case deleting(DeveloperStorageTool)
    }

    struct Notice: Equatable {
        let text: String
        let tone: Tone
        enum Tone { case success, warning }
    }

    private(set) var volumes: [SystemDataExternalVolumes.Volume] = []
    private(set) var rows: [ToolRow] = []
    private(set) var running: Set<String> = []
    // Loading until the first load ends, so the empty state never flashes before the drives are read.
    private(set) var activity: Activity = .loading
    private(set) var speeds: [String: DeveloperStorageVolumes.Speed] = [:]
    private(set) var speedValues: [String: Double] = [:]
    private(set) var measuringSpeed: String?
    var notice: Notice?
    var chosenVolumeUUID: String? {
        didSet { if chosenVolumeUUID != oldValue { measureSpeedIfNeeded() } }
    }
    /// Another MacPocket build (release or development) has its own record; read once per load, not per redraw.
    private(set) var otherBuildManages = false
    var selection: Set<DeveloperStorageTool> = []

    let service: DeveloperStorageService
    @ObservationIgnored private var context = DeveloperStorageContext(home: NSHomeDirectory())
    @ObservationIgnored private var sizeTask: Task<Void, Never>?
    @ObservationIgnored private var speedTask: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var stopDiskObservation: (@MainActor () -> Void)?

    init(service: DeveloperStorageService = .shared) { self.service = service }

    var record: DeveloperStorageRecord? { service.record }
    var isBusy: Bool { activity != .idle && activity != .loading }

    /// The volume shown on the page: the recorded one while tools live there, otherwise the person's choice.
    var volume: SystemDataExternalVolumes.Volume? {
        let uuid = record.flatMap { $0.isEmpty ? nil : $0.volumeUUID } ?? chosenVolumeUUID
        return volumes.first { $0.uuid == uuid }
    }

    var hasRecord: Bool { !(record?.isEmpty ?? true) }

    func speed(of volume: SystemDataExternalVolumes.Volume) -> DeveloperStorageVolumes.Speed {
        volume.uuid.flatMap { speeds[$0] } ?? .unmeasured
    }

    // MARK: Loading

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        if activity == .idle { activity = .loading }
        // Only the newest load may finish: the page reloads on appear, on record changes and after every operation.
        func isCurrent() -> Bool { generation == loadGeneration && !Task.isCancelled }
        let otherBuildManages = await Task.detached(priority: .userInitiated) {
            // A record that cannot be read may still hold entries: the safe answer is that the other build manages.
            do { return try DeveloperStorageRecordStore(url: DeveloperStorageRecordStore.otherBuildURL).load().map { !$0.isEmpty } ?? false } catch {
                return true
            }
        }.value
        let mounted = await Task.detached(priority: .userInitiated) { SystemDataExternalVolumes.mounted(detailed: true) }.value
        guard isCurrent() else { return }
        self.otherBuildManages = otherBuildManages
        volumes = DeveloperStorageVolumes.candidates(mounted)
        if chosenVolumeUUID == nil || !volumes.contains(where: { $0.uuid == chosenVolumeUUID }) {
            chosenVolumeUUID = volumes.first { DeveloperStorageVolumes.problem(with: $0) == nil }?.uuid
        }
        let tools = DeveloperStorageTool.allCases.filter { $0.setting != .guided }
        let values = await service.engine.currentValues(tools)
        let running = await service.engine.running()
        let home = NSHomeDirectory()
        let shell = await Task.detached(priority: .userInitiated) { DeveloperShellFiles.scan(home: home) }.value
        let context = DeveloperStorageContext(home: home, environment: ProcessInfo.processInfo.environment, currentValues: values,
                                              shellVariables: shell.files, shellValues: shell.values, unreadableShellFiles: shell.unreadable)
        let record = record
        let candidates = DeveloperStorageTool.allCases.map { tool in
            // The location itself counts too: a shell file may point the tool away from where detection looks.
            (tool: tool, location: context.currentLocation(of: tool), paths: [context.currentLocation(of: tool)] + tool.detectionPaths(context),
             entry: record?.entry(for: tool))
        }
        // File checks stay off the main thread: a detection path can sit on a slow or sleeping drive.
        let existing = await Task.detached(priority: .userInitiated) {
            Set(candidates.filter { $0.paths.contains { FileManager.default.fileExists(atPath: $0) } }.map(\.tool))
        }.value
        guard isCurrent() else { return }
        self.running = running
        self.context = context
        let previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.tool, $0.size) })
        rows = candidates.compactMap { candidate in
            let present = candidate.entry != nil || existing.contains(candidate.tool)
            guard present else { return nil }
            return ToolRow(tool: candidate.tool, location: candidate.location, size: previous[candidate.tool] ?? .unknown, measuring: true,
                           isPresent: present, entry: candidate.entry)
        }
        selection = selection.filter { tool in rows.contains { $0.tool == tool && isSelectable($0) } }
        if activity == .loading { activity = .idle }
        measureSpeedIfNeeded()
        measureSizes()
    }

    /// Stops the measurements the page started; called when the page goes away.
    func stop() {
        loadGeneration += 1
        sizeTask?.cancel()
        sizeTask = nil
        speedTask?.cancel()
        speedTask = nil
        measuringSpeed = nil
        stopObservingDisks()
    }

    private func measureSizes() {
        sizeTask?.cancel()
        let targets = rows.map { ($0.tool, $0.location) }
        let oldCopies = rows.compactMap { row -> (DeveloperStorageTool, String)? in
            guard let entry = row.entry, !entry.oldCopyRemoved, entry.phase == .active, entry.lastFallbackAt == nil else { return nil }
            return (row.tool, entry.originalLocation)
        }
        sizeTask = Task { [weak self] in
            for (tool, location) in targets {
                let size = await Self.measure(location)
                // A cancelled walk is not a measurement: nil would remove the row, a partial size would understate it.
                guard !Task.isCancelled, let self else { return }
                self.rows = Self.applying(measured: size, to: tool, in: self.rows)
                self.selection = self.selection.filter { selected in self.rows.contains { $0.tool == selected } }
            }
            var sizes: [DeveloperStorageTool: DeveloperStorageSize] = [:]
            for (tool, location) in oldCopies {
                let size = await Self.measure(location)
                guard !Task.isCancelled else { return }
                if let size, size != .unknown { sizes[tool] = size }
            }
            self?.oldCopySizes = sizes
        }
    }

    /// One folder's size off the main thread; cancelling the waiting task stops the walk.
    private nonisolated static func measure(_ path: String) async -> DeveloperStorageSize? {
        let control = StorageScanControl(maximumDuration: DeveloperStorageMeasurements.sizeTimeLimit)
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { DeveloperStorageMeasurements.size(of: path, control: control) }.value
        } onCancel: {
            control.cancel()
        }
    }

    /// A tool that is installed but whose folder is not there has nothing to move: its row (and so the move
    /// confirmation) leaves out instead of showing "0 bytes". A moved tool keeps its row to be undone.
    static func applying(measured size: DeveloperStorageSize?, to tool: DeveloperStorageTool, in rows: [ToolRow]) -> [ToolRow] {
        guard let index = rows.firstIndex(where: { $0.tool == tool }) else { return rows }
        var rows = rows
        if size == nil, rows[index].entry == nil {
            rows.remove(at: index)
        } else {
            // A moved tool's folder may be missing only because its drive is away: that is not a measured zero.
            rows[index].size = size ?? .unknown
            rows[index].measuring = false
        }
        return rows
    }

    /// The drive the page shows, recorded or chosen, is measured once per drive while MacPocket runs; the service
    /// keeps the result, so opening the page again does not write another 256 MB.
    private func measureSpeedIfNeeded() {
        guard let volume, let uuid = volume.uuid,
              speeds[uuid] == nil, DeveloperStorageVolumes.problem(with: volume) == nil else { return }
        speedTask?.cancel()
        measuringSpeed = uuid
        let path = volume.url.path
        speedTask = Task { [weak self, service] in
            let value = await service.writeSpeed(ofVolume: uuid, mountPath: path)
            guard let self, !Task.isCancelled else { return }
            self.speeds[uuid] = DeveloperStorageVolumes.speed(bytesPerSecond: value)
            if let value { self.speedValues[uuid] = value }
            self.measuringSpeed = nil
        }
    }

    // MARK: Drives

    /// Reloads when a drive is plugged in or removed while the page is open, so the empty state's promise holds.
    func startObservingDisks() {
        guard stopDiskObservation == nil else { return }
        stopDiskObservation = DiskChangeObservation.observe { [weak self] in
            guard let self else { return }
            Task { await self.reloadIfDrivesChanged() }
        }
    }

    func stopObservingDisks() {
        stopDiskObservation?()
        stopDiskObservation = nil
    }

    /// A disk event can be a partition or name change; only a different set of candidate drives reloads the page,
    /// so the tool sizes are not measured again for nothing.
    private func reloadIfDrivesChanged() async {
        guard !isBusy else { return }
        let mounted = await Task.detached(priority: .utility) { SystemDataExternalVolumes.mounted(detailed: true) }.value
        let candidates = DeveloperStorageVolumes.candidates(mounted)
        guard Self.driveIdentities(candidates) != Self.driveIdentities(volumes) else { return }
        await load()
    }

    static func driveIdentities(_ volumes: [SystemDataExternalVolumes.Volume]) -> Set<String> {
        Set(volumes.map { $0.uuid ?? $0.url.path })
    }

    // MARK: Selection and plan

    func isSelectable(_ row: ToolRow) -> Bool {
        // Without a readable record a move could not be recorded, and so could not be followed or undone.
        service.recordError == nil && volume != nil && row.tool.setting != .guided && row.entry == nil && skipReason(for: row.tool) == nil
    }

    /// Why a tool cannot be selected now, as the planner would say for this tool with the current selection.
    func skipReason(for tool: DeveloperStorageTool) -> DeveloperStorageSkipReason? {
        guard let volume else { return nil }
        var selected = Dictionary(uniqueKeysWithValues: selection.map { ($0, DeveloperStorageMoveItem.Mode?.none) })
        selected[tool] = .some(nil)
        return DeveloperStoragePlanner.skipReason(for: tool, in: moveInput(selected, volume: volume))
    }

    func toggle(_ tool: DeveloperStorageTool) {
        if selection.contains(tool) { selection.remove(tool) } else { selection.insert(tool) }
        // The compilation cache travels inside DerivedData; picking both moves DerivedData only.
        if selection.contains(.xcodeDerivedData) { selection.remove(.xcodeCompilationCache) }
    }

    /// Some of `tools` are still being measured, so their size is not known yet.
    func isMeasuring(any tools: [DeveloperStorageTool]) -> Bool {
        rows.contains { $0.measuring && tools.contains($0.tool) }
    }

    var plan: Result<DeveloperStorageMovePlan, DeveloperStorageMoveProblem>? {
        guard let volume, !selection.isEmpty else { return nil }
        let input = moveInput(Dictionary(uniqueKeysWithValues: selection.map { ($0, nil) }), volume: volume)
        do { return .success(try DeveloperStoragePlanner.planMove(input)) } catch { return .failure(error) }
    }

    private func moveInput(_ selection: [DeveloperStorageTool: DeveloperStorageMoveItem.Mode?],
                           volume: SystemDataExternalVolumes.Volume) -> DeveloperStoragePlanner.MoveInput {
        return .init(selection: selection, sizes: Self.plannedSizes(rows), context: context, volume: volume, speed: speed(of: volume),
                     runningProcesses: running, record: record, otherBuildManages: otherBuildManages)
    }

    /// The sizes a plan may use. A size from before the last reload is not current: while a row is measured
    /// again it counts as unknown.
    static func plannedSizes(_ rows: [ToolRow]) -> [DeveloperStorageTool: DeveloperStorageSize] {
        Dictionary(uniqueKeysWithValues: rows.map { ($0.tool, $0.measuring ? DeveloperStorageSize.unknown : $0.size) })
    }

    // MARK: Actions

    func moveSelected() async {
        guard !isBusy, let volume, case .success(let plan)? = plan else { return }
        activity = .moving(nil)
        PocketOperationState.shared.begin(.developerStorageMove)
        defer { PocketOperationState.shared.end(.developerStorageMove) }
        let events = await service.engine.move(plan, to: volume) { tool in
            // Progress may arrive after the move ended; it must not bring the busy state back.
            Task { @MainActor [weak self] in
                guard let self, case .moving = self.activity else { return }
                self.activity = .moving(tool)
            }
        }
        selection.subtract(events.filter { $0.outcome == .done }.map(\.tool))
        await finish(events, success: String(localized: "Seçili araçlar taşındı. Eski kopyalar sen silene kadar yerinde duruyor."))
    }

    func undo(_ tools: [DeveloperStorageTool]) async {
        guard !isBusy else { return }
        activity = .undoing
        PocketOperationState.shared.begin(.developerStorageMove)
        defer { PocketOperationState.shared.end(.developerStorageMove) }
        // Data whose old copy is gone and that the tool cannot rebuild is copied back before switching.
        let events = await service.engine.undo(tools, copyBack: true, mounted: volumes)
        await finish(events, success: String(localized: "Eski konumlar geri yüklendi. Harici diskteki veriler silinmedi."))
    }

    /// What undoing each tool would leave only on the drive, read before the undo confirmation opens.
    private(set) var driveOnly: [DeveloperStorageTool: DeveloperStorageDriveOnlyData] = [:]

    /// Compares the drive copy with the kept old copy for every tool undo would point back at it. Tools the
    /// undo copies back whole, and caches the tool rebuilds, need no comparison.
    func checkDriveOnlyData(_ tools: [DeveloperStorageTool]) async {
        // A result from an earlier check must never stand in for this one; a missing result reads as unknown.
        driveOnly = [:]
        guard activity == .idle, let record else { return }
        activity = .checkingUndo
        defer { activity = .idle }
        let entries = record.entries.filter { tools.contains($0.tool) && Self.leavesDataOnDrive($0) }
        let engine = service.engine
        let volumes = volumes
        driveOnly = await withTaskGroup(of: (DeveloperStorageTool, DeveloperStorageDriveOnlyData).self) { group in
            for entry in entries {
                group.addTask(priority: .userInitiated) { (entry.tool, engine.driveOnlyData(of: entry, in: record, mounted: volumes)) }
            }
            var results: [DeveloperStorageTool: DeveloperStorageDriveOnlyData] = [:]
            for await (tool, data) in group { results[tool] = data }
            return results
        }
    }

    /// Undo copies back only what was deleted, and nothing for data the tool cannot rebuild whose old copy was kept.
    static func leavesDataOnDrive(_ entry: DeveloperStorageEntry) -> Bool {
        !entry.tool.isRebuildable && (!entry.oldCopyRemoved || entry.tool.oldCopyRemovableSubpaths != nil)
    }

    func deleteOldCopy(_ tool: DeveloperStorageTool) async {
        guard !isBusy else { return }
        activity = .deleting(tool)
        PocketOperationState.shared.begin(.developerStorageMove)
        defer { PocketOperationState.shared.end(.developerStorageMove) }
        let outcome: DeveloperStorageEvent.Outcome
        do {
            try await service.engine.deleteOldCopy(of: tool, mounted: volumes)
            outcome = .done
        } catch { outcome = .failed(error.localizedDescription) }
        await finish([DeveloperStorageEvent(date: Date(), tool: tool, action: .removeOldCopy, outcome: outcome)],
                     success: String(localized: "Eski kopya silindi."))
    }

    /// Shows each tool's result, then reloads; the page stays busy until the reload shows the new state.
    private func finish(_ events: [DeveloperStorageEvent], success: String) async {
        let allDone = events.allSatisfy { $0.outcome == .done }
        if allDone {
            notice = Notice(text: success, tone: .success)
        } else {
            notice = Notice(text: events.map(Self.line).joined(separator: "\n"),
                            tone: events.contains { if case .failed = $0.outcome { true } else { false } } ? .warning : .success)
        }
        if let problem = await service.engine.historyError {
            notice = Notice(text: (notice?.text ?? "") + "\n" + String(localized: "Sonuçlar geçmiş dosyasına yazılamadı: \(problem)"),
                            tone: .warning)
        }
        service.refresh()
        await service.waitForRefresh()
        await load()
        activity = .idle
    }

    private static func line(_ event: DeveloperStorageEvent) -> String {
        switch event.outcome {
        case .done: String(localized: "\(event.tool.title): tamam")
        case .skipped(let reason): String(localized: "\(event.tool.title): atlandı. \(reason)")
        case .failed(let reason): String(localized: "\(event.tool.title): yapılamadı. \(reason)")
        }
    }

    /// Tools may have quit since the page loaded; their rows become selectable without a full reload.
    func refreshRunning() async {
        running = await service.engine.running()
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func openDocker() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Presentation

    /// The old location still holds data the person may delete.
    func oldCopySize(_ row: ToolRow) -> DeveloperStorageSize? {
        // After a fallback the old location may hold the only copy of new data; it is not offered.
        guard let entry = row.entry, !entry.oldCopyRemoved, entry.phase == .active, entry.lastFallbackAt == nil else { return nil }
        return oldCopySizes[row.tool]
    }

    private(set) var oldCopySizes: [DeveloperStorageTool: DeveloperStorageSize] = [:]
}
