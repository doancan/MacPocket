import Foundation

public enum DeveloperStorageEngineError: Error, LocalizedError, Equatable {
    case ownerRunning([String])
    case notRecorded
    case volumeAway
    case oldCopyMissing
    case removalFailed(String)

    public var errorDescription: String? {
        switch self {
        case .ownerRunning(let names): String(localized: "Önce şunları kapat: \(names.joined(separator: ", "))")
        case .notRecorded: String(localized: "Bu araç MacPocket tarafından taşınmadı.")
        case .volumeAway: String(localized: "Geliştirici diski takılı değil.")
        case .oldCopyMissing: String(localized: "Eski kopya zaten yok.")
        case .removalFailed(let detail): String(localized: "Eski kopya silinemedi: \(detail)")
        }
    }
}

/// What following the volume changed, for the notification and the status line.
public struct DeveloperStorageReconcileOutcome: Equatable, Sendable {
    public var fellBack: [DeveloperStorageTool] = []
    public var reapplied: [DeveloperStorageTool] = []
    public var waiting: [DeveloperStorageTool: [String]] = [:]
    public var failed: [DeveloperStorageTool: String] = [:]

    public init() {}
}

/// Carries out the developer storage location's plans: moves, follows the volume, undoes and deletes old
/// copies. Every setting change is recorded before it happens and confirmed by reading it back (ADR 0014).
public actor DeveloperStorageEngine {
    public typealias VolumeUUIDReader = @Sendable (_ path: String) -> String?
    public typealias ProcessReader = @Sendable (_ names: Set<String>) -> Set<String>

    private let store: DeveloperStorageRecordStore
    private let settings: DeveloperSettings
    private let mover: DeveloperStorageMover
    private let trash: FileTrashService
    private let volumeUUID: VolumeUUIDReader
    private let runningProcesses: ProcessReader
    private let makeWritable: DeveloperStorageMover.CommandRunner
    private let now: @Sendable () -> Date

    public init(store: DeveloperStorageRecordStore = DeveloperStorageRecordStore(), settings: DeveloperSettings = .live(),
                mover: DeveloperStorageMover = DeveloperStorageMover(), trash: FileTrashService = FileTrashService(),
                volumeUUID: @escaping VolumeUUIDReader = DeveloperStorageEngine.liveVolumeUUID,
                runningProcesses: @escaping ProcessReader = { BuildActivity.runningProcessNames(among: $0) },
                makeWritable: @escaping DeveloperStorageMover.CommandRunner = DeveloperStorageMover.liveRunner,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.settings = settings
        self.mover = mover
        self.trash = trash
        self.volumeUUID = volumeUUID
        self.runningProcesses = runningProcesses
        self.makeWritable = makeWritable
        self.now = now
    }

    public static let liveVolumeUUID: VolumeUUIDReader = { path in
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
    }

    static var allOwnerNames: Set<String> { DeveloperStorageTool.allCases.reduce(into: Set()) { $0.formUnion($1.ownerProcessNames) } }

    public func record() throws -> DeveloperStorageRecord? { try store.load() }

    public func currentValues(_ tools: [DeveloperStorageTool] = DeveloperStorageTool.allCases) async -> [DeveloperStorageTool: String] {
        await settings.readAll(tools)
    }

    public func running() -> Set<String> { runningProcesses(Self.allOwnerNames) }

    // MARK: Moving

    /// Moves each planned tool in turn. A tool that fails keeps its old setting; the others go on.
    public func move(_ plan: DeveloperStorageMovePlan, to volume: SystemDataExternalVolumes.Volume,
                     progress: @Sendable (DeveloperStorageTool) -> Void = { _ in }) async -> [DeveloperStorageTool: String] {
        var failures: [DeveloperStorageTool: String] = [:]
        for item in plan.items {
            progress(item.tool)
            do { try await move(item, to: volume) } catch { failures[item.tool] = error.localizedDescription }
        }
        return failures
    }

    private func move(_ item: DeveloperStorageMoveItem, to volume: SystemDataExternalVolumes.Volume) async throws {
        guard let uuid = volume.uuid, volumeUUID(volume.url.path) == uuid else { throw DeveloperStorageCopyError.notOnVolume(item.destination) }
        let owners = runningProcesses(item.tool.ownerProcessNames)
        guard owners.isEmpty else { throw DeveloperStorageEngineError.ownerRunning(owners.sorted()) }
        switch item.mode {
        case .copy: try await mover.copy(from: item.source, to: item.destination)
        case .switchOnly: try mover.createFolder(item.destination)
        }
        guard volumeUUID(item.destination) == uuid else { throw DeveloperStorageCopyError.notOnVolume(item.destination) }

        var record = try store.load() ?? DeveloperStorageRecord(volumeUUID: uuid, volumeName: volume.name)
        let entry = DeveloperStorageEntry(tool: item.tool, originalValue: item.originalValue, originalLocation: item.source,
                                          relativePath: DeveloperStorageVolumes.relativePath(for: item.tool), appliedValue: item.destination,
                                          phase: .switching, dataCopied: item.mode == .copy, movedAt: now())
        record.upsert(entry)
        try store.save(record)
        do {
            try await settings.write(item.tool, value: item.destination, scope: .persistent)
        } catch {
            try? await settings.write(item.tool, value: item.originalValue, scope: .persistent)
            record.remove(item.tool)
            try? store.save(record)
            throw error
        }
        try update(item.tool) { $0.phase = .active }
    }

    // MARK: Following the volume

    /// Points every recorded tool at the volume while it is mounted and back at its old value while it is
    /// away. Without a record this reads nothing and changes nothing.
    public func reconcile(mounted volumes: [SystemDataExternalVolumes.Volume]) async -> DeveloperStorageReconcileOutcome {
        var outcome = DeveloperStorageReconcileOutcome()
        guard let record = try? store.load(), !record.isEmpty else { return outcome }
        let mountPath = DeveloperStorageVolumes.mountPath(ofUUID: record.volumeUUID, in: volumes)
            .flatMap { volumeUUID($0) == record.volumeUUID ? $0 : nil }
        let tools = record.entries.map(\.tool)
        let steps = DeveloperStoragePlanner.reconcile(record, mountPath: mountPath, currentValues: await settings.readAll(tools),
                                                      runningProcesses: runningProcesses(Self.allOwnerNames))
        for step in steps {
            switch step {
            case .write(let tool, let value, let phase):
                do {
                    try await settings.write(tool, value: value, scope: .session)
                    try update(tool) { entry in
                        entry.phase = phase
                        if phase == .active, let value { entry.appliedValue = value }
                    }
                    if phase == .fallback { outcome.fellBack.append(tool) } else { outcome.reapplied.append(tool) }
                } catch { outcome.failed[tool] = error.localizedDescription }
            case .mark(let tool, let phase):
                try? update(tool) { $0.phase = phase }
            case .forget(let tool):
                try? forget(tool)
            case .wait(let tool, let owners):
                outcome.waiting[tool] = owners
            case .restore:
                break
            }
        }
        return outcome
    }

    // MARK: Undo

    /// Restores the old value of each tool exactly and forgets it. Data on the volume is never deleted. With
    /// `copyBack`, data whose old copy was deleted and that the tool cannot rebuild is copied back first.
    public func undo(_ tools: [DeveloperStorageTool], copyBack: Bool,
                     mounted volumes: [SystemDataExternalVolumes.Volume]) async -> [DeveloperStorageTool: String] {
        var failures: [DeveloperStorageTool: String] = [:]
        guard let record = try? store.load() else { return failures }
        let entries = record.entries.filter { tools.contains($0.tool) }
        let steps = DeveloperStoragePlanner.undo(entries, currentValues: await settings.readAll(entries.map(\.tool)),
                                                 runningProcesses: runningProcesses(Self.allOwnerNames))
        for step in steps {
            do {
                switch step {
                case .restore(let tool, let value):
                    guard let entry = record.entry(for: tool) else { continue }
                    if copyBack, entry.oldCopyRemoved, !tool.isRebuildable {
                        guard let mountPath = DeveloperStorageVolumes.mountPath(ofUUID: record.volumeUUID, in: volumes)
                        else { throw DeveloperStorageEngineError.volumeAway }
                        // Only what was deleted comes back; for Gradle that is its caches, next to the kept settings.
                        let copied = mountPath + "/" + entry.relativePath
                        for part in tool.oldCopyRemovableSubpaths ?? [""] {
                            let suffix = part.isEmpty ? "" : "/" + part
                            guard part.isEmpty || FileManager.default.fileExists(atPath: copied + suffix) else { continue }
                            try await mover.copy(from: copied + suffix, to: entry.originalLocation + suffix)
                        }
                    }
                    try await settings.write(tool, value: value, scope: .persistent)
                    try forget(tool)
                case .forget(let tool):
                    // The session already has the old value; the stored block may still name the volume.
                    if case .environment(let name) = tool.setting { try settings.environment.removePersisted(name) }
                    try forget(tool)
                case .wait(let tool, let owners):
                    failures[tool] = DeveloperStorageEngineError.ownerRunning(owners).localizedDescription
                case .write, .mark:
                    break
                }
            } catch {
                if case .restore(let tool, _) = step { failures[tool] = error.localizedDescription }
                if case .forget(let tool) = step { failures[tool] = error.localizedDescription }
            }
        }
        return failures
    }

    // MARK: Old copies

    /// Deletes the data left at the old location after a move, once the person confirmed. Gradle keeps its
    /// configuration files.
    public func deleteOldCopy(of tool: DeveloperStorageTool) async throws {
        guard let record = try store.load(), let entry = record.entry(for: tool), entry.phase == .active || entry.phase == .fallback
        else { throw DeveloperStorageEngineError.notRecorded }
        guard !entry.oldCopyRemoved else { throw DeveloperStorageEngineError.oldCopyMissing }
        let owners = runningProcesses(tool.ownerProcessNames)
        guard owners.isEmpty else { throw DeveloperStorageEngineError.ownerRunning(owners.sorted()) }
        let root = entry.originalLocation
        // Never the volume's own copy: the old location must be on another volume than the record's.
        guard volumeUUID(root) != record.volumeUUID, !DeveloperStoragePlanner.samePath(root, entry.appliedValue) else {
            throw DeveloperStorageEngineError.oldCopyMissing
        }
        let targets = (tool.oldCopyRemovableSubpaths?.map { root + "/" + $0 } ?? [root]).filter { FileManager.default.fileExists(atPath: $0) }
        if !targets.isEmpty {
            if tool == .goModuleCache {
                // Go writes its module cache read-only; deletion needs write permission on the folders.
                _ = await makeWritable("/bin/chmod", ["-R", "u+w", root])
            }
            let requests = try targets.map { path -> FileTrashRequest in
                let url = URL(fileURLWithPath: path)
                return FileTrashRequest(url: url, identity: try FileIdentity.read(url), root: url.deletingLastPathComponent())
            }
            let results = await trash.remove(requests, mode: .deletePermanently)
            if let failure = results.compactMap(\.error).first { throw DeveloperStorageEngineError.removalFailed(failure) }
        }
        try update(tool) { $0.oldCopyRemoved = true }
    }

    // MARK: Record

    private func update(_ tool: DeveloperStorageTool, _ change: (inout DeveloperStorageEntry) -> Void) throws {
        guard var record = try store.load(), var entry = record.entry(for: tool) else { return }
        change(&entry)
        entry.updatedAt = now()
        record.upsert(entry)
        try store.save(record)
    }

    private func forget(_ tool: DeveloperStorageTool) throws {
        guard var record = try store.load() else { return }
        record.remove(tool)
        try store.save(record)
    }
}
