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
        var bytes: Int64?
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
    private(set) var activity: Activity = .idle
    private(set) var speeds: [String: DeveloperStorageVolumes.Speed] = [:]
    private(set) var speedValues: [String: Double] = [:]
    private(set) var measuringSpeed: String?
    var notice: Notice?
    var chosenVolumeUUID: String? {
        didSet { if chosenVolumeUUID != oldValue { measureSpeedIfNeeded() } }
    }
    var selection: Set<DeveloperStorageTool> = []

    let service: DeveloperStorageService
    @ObservationIgnored private var context = DeveloperStorageContext(home: NSHomeDirectory())
    @ObservationIgnored private var sizeTask: Task<Void, Never>?
    @ObservationIgnored private var speedTask: Task<Void, Never>?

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
        if activity == .idle { activity = .loading }
        let mounted = await Task.detached(priority: .userInitiated) { SystemDataExternalVolumes.mounted(detailed: true) }.value
        volumes = DeveloperStorageVolumes.candidates(mounted)
        if chosenVolumeUUID == nil || !volumes.contains(where: { $0.uuid == chosenVolumeUUID }) {
            chosenVolumeUUID = volumes.first { DeveloperStorageVolumes.problem(with: $0) == nil }?.uuid
        }
        let tools = DeveloperStorageTool.allCases.filter { $0.setting != .guided }
        let values = await service.engine.currentValues(tools)
        running = await service.engine.running()
        let home = NSHomeDirectory()
        let shellVariables = await Task.detached(priority: .userInitiated) { DeveloperShellFiles.scan(home: home) }.value
        context = DeveloperStorageContext(home: home, environment: ProcessInfo.processInfo.environment, currentValues: values,
                                          shellVariables: shellVariables)
        let previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.tool, $0.bytes) })
        rows = DeveloperStorageTool.allCases.compactMap { tool in
            let entry = record?.entry(for: tool)
            let location = context.currentLocation(of: tool)
            let present = entry != nil || tool.detectionPaths(context).contains { FileManager.default.fileExists(atPath: $0) }
            guard present else { return nil }
            return ToolRow(tool: tool, location: location, bytes: previous[tool] ?? nil, measuring: true, isPresent: present, entry: entry)
        }
        selection = selection.filter { tool in rows.contains { $0.tool == tool && isSelectable($0) } }
        if activity == .loading { activity = .idle }
        measureSizes()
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
                let bytes = await Task.detached(priority: .utility) { DeveloperStorageMeasurements.size(of: location) }.value
                guard !Task.isCancelled, let self else { return }
                if let index = self.rows.firstIndex(where: { $0.tool == tool }) {
                    self.rows[index].bytes = bytes ?? 0
                    self.rows[index].measuring = false
                }
            }
            var sizes: [DeveloperStorageTool: Int64] = [:]
            for (tool, location) in oldCopies {
                let bytes = await Task.detached(priority: .utility) { DeveloperStorageMeasurements.size(of: location) }.value
                guard !Task.isCancelled else { return }
                if let bytes { sizes[tool] = bytes }
            }
            self?.oldCopySizes = sizes
        }
    }

    private func measureSpeedIfNeeded() {
        guard let volume = volumes.first(where: { $0.uuid == chosenVolumeUUID }), let uuid = volume.uuid,
              speeds[uuid] == nil, DeveloperStorageVolumes.problem(with: volume) == nil else { return }
        speedTask?.cancel()
        measuringSpeed = uuid
        let path = volume.url.path
        speedTask = Task { [weak self] in
            let value = await Task.detached(priority: .utility) { DeveloperStorageMeasurements.writeSpeed(of: path) }.value
            guard let self, !Task.isCancelled else { return }
            self.speeds[uuid] = DeveloperStorageVolumes.speed(bytesPerSecond: value)
            if let value { self.speedValues[uuid] = value }
            self.measuringSpeed = nil
        }
    }

    // MARK: Selection and plan

    func isSelectable(_ row: ToolRow) -> Bool {
        row.tool.setting != .guided && row.entry == nil && skipReason(for: row.tool) == nil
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

    var plan: Result<DeveloperStorageMovePlan, DeveloperStorageMoveProblem>? {
        guard let volume, !selection.isEmpty else { return nil }
        let input = moveInput(Dictionary(uniqueKeysWithValues: selection.map { ($0, nil) }), volume: volume)
        do { return .success(try DeveloperStoragePlanner.planMove(input)) } catch { return .failure(error) }
    }

    private func moveInput(_ selection: [DeveloperStorageTool: DeveloperStorageMoveItem.Mode?],
                           volume: SystemDataExternalVolumes.Volume) -> DeveloperStoragePlanner.MoveInput {
        let sizes = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.bytes.map { (row.tool, $0) } })
        let otherBuild = (try? DeveloperStorageRecordStore(url: DeveloperStorageRecordStore.otherBuildURL).load())?.map { !$0.isEmpty } ?? false
        return .init(selection: selection, sizes: sizes, context: context, volume: volume, speed: speed(of: volume),
                     runningProcesses: running, record: record, otherBuildManages: otherBuild)
    }

    // MARK: Actions

    func moveSelected() async {
        guard !isBusy, let volume, case .success(let plan)? = plan else { return }
        activity = .moving(nil)
        PocketOperationState.shared.begin(.developerStorageMove)
        defer { PocketOperationState.shared.end(.developerStorageMove) }
        let failures = await service.engine.move(plan, to: volume) { tool in
            Task { @MainActor [weak self] in self?.activity = .moving(tool) }
        }
        selection.subtract(plan.items.map(\.tool).filter { failures[$0] == nil })
        await finish(failures: failures, success: String(localized: "Seçili araçlar taşındı. Eski kopyalar sen silene kadar yerinde duruyor."))
    }

    func undo(_ tools: [DeveloperStorageTool]) async {
        guard !isBusy else { return }
        activity = .undoing
        PocketOperationState.shared.begin(.developerStorageMove)
        defer { PocketOperationState.shared.end(.developerStorageMove) }
        // Data whose old copy is gone and that the tool cannot rebuild is copied back before switching.
        let failures = await service.engine.undo(tools, copyBack: true, mounted: volumes)
        await finish(failures: failures, success: String(localized: "Eski konumlar geri yüklendi. Harici diskteki veriler silinmedi."))
    }

    func deleteOldCopy(_ tool: DeveloperStorageTool) async {
        guard !isBusy else { return }
        activity = .deleting(tool)
        PocketOperationState.shared.begin(.developerStorageMove)
        defer { PocketOperationState.shared.end(.developerStorageMove) }
        var failures: [DeveloperStorageTool: String] = [:]
        do { try await service.engine.deleteOldCopy(of: tool, mounted: volumes) } catch { failures[tool] = error.localizedDescription }
        await finish(failures: failures, success: String(localized: "Eski kopya silindi."))
    }

    private func finish(failures: [DeveloperStorageTool: String], success: String) async {
        activity = .idle
        if failures.isEmpty {
            notice = Notice(text: success, tone: .success)
        } else {
            let lines = failures.sorted { $0.key.title < $1.key.title }.map { "\($0.key.title): \($0.value)" }
            notice = Notice(text: lines.joined(separator: "\n"), tone: .warning)
        }
        service.refresh()
        await service.waitForRefresh()
        await load()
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
    func oldCopyBytes(_ row: ToolRow) -> Int64? {
        // After a fallback the old location may hold the only copy of new data; it is not offered.
        guard let entry = row.entry, !entry.oldCopyRemoved, entry.phase == .active, entry.lastFallbackAt == nil else { return nil }
        return oldCopySizes[row.tool]
    }

    private(set) var oldCopySizes: [DeveloperStorageTool: Int64] = [:]
}
