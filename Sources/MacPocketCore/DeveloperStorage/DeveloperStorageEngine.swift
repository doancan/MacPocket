import Foundation

public enum DeveloperStorageEngineError: Error, LocalizedError, Equatable {
    case ownerRunning([String])
    case notRecorded
    case volumeAway
    case oldCopyMissing
    case removalFailed(String)
    case removalStopped
    case unreadable
    case settingChanged
    case oldCopyMayHaveNewData
    case newCopyMissing
    case oldCopyUnverified
    case rollbackFailed(String, rollback: String)
    case recordNotSaved(String)
    case notEnoughSpace(needed: Int64, available: Int64)
    case freeSpaceUnreadable(String)
    case driveCopyMissing(String)
    case stopped
    case stoppedCopyLeft(path: String, reason: String)
    case driveFolderInUse

    public var errorDescription: String? {
        switch self {
        case .ownerRunning(let names): String(localized: "Önce şunları kapat: \(names.joined(separator: ", "))")
        case .notRecorded: String(localized: "Bu araç MacPocket tarafından taşınmadı.")
        case .volumeAway: String(localized: "Geliştirici diski takılı değil.")
        case .oldCopyMissing: String(localized: "Eski kopya zaten yok.")
        case .removalFailed(let detail): String(localized: "Eski kopya silinemedi: \(detail)")
        case .removalStopped: String(localized: "Eski kopyanın silinmesi yarıda durduruldu; bir kısmı yerinde kalmış olabilir.")
        case .unreadable: String(localized: "Ayar okunamadı; bu araca dokunulmadı.")
        case .settingChanged: String(localized: "Ayar plan yapıldıktan sonra değişti; sayfayı yenileyip yeniden dene.")
        case .oldCopyMayHaveNewData:
            String(localized: "Disk çıkarıldığı sırada araç eski konuma yazdı; oradaki yeni veriler başka yerde yok. Eski kopyayı Finder'da kendin gözden geçir.")
        case .newCopyMissing: String(localized: "Diskteki kopya bulunamadı; eski kopya silinmedi.")
        case .oldCopyUnverified:
            String(localized: "Eski kopya taşımadan sonra değişmiş ya da taşıma doğrulaması kayıtlı değil; başka yerde olmayan veri olabilir, silinmedi.")
        case .rollbackFailed(let reason, let rollback):
            String(localized: "Ayar yeni konuma geçirilemedi (\(reason)) ve eski değeri de geri yazılamadı (\(rollback)). MacPocket kaydı tutuyor; disk takılıyken uygulama yeniden açılınca düzeltilir.")
        case .recordNotSaved(let reason): String(localized: "Ayar eski değerine döndü ama kayıt güncellenemedi: \(reason)")
        case .notEnoughSpace(let needed, let available):
            String(localized: "Diskte yeterli boş alan yok: \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) gerekiyor, \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) boş. Hiçbir şey kopyalanmadı.")
        case .freeSpaceUnreadable(let reason): String(localized: "Diskteki boş alan okunamadı (\(reason)); hiçbir şey kopyalanmadı.")
        case .stopped: String(localized: "Taşıma durduruldu; bu araca dokunulmadı.")
        case .stoppedCopyLeft(let path, let reason):
            String(localized: "Taşıma durduruldu ve ayar değiştirilmedi, ama diskteki kopya silinemedi (\(reason)). Kendin silebilirsin: \(path)")
        case .driveFolderInUse: String(localized: "Bu klasörü bir araç kullanıyor; önce aracı eski konumuna geri al.")
        case .driveCopyMissing(let path):
            String(localized: "Diskteki kopya bulunamadı, geri kopyalanacak veri yok; ayar diskte bırakıldı: \(path)")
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
    /// Free bytes on the volume holding `path`; throws, with the reason, when they cannot be read.
    public typealias FreeSpaceReader = @Sendable (_ path: String) throws -> Int64

    private let store: DeveloperStorageRecordStore
    private let history: DeveloperStorageHistoryStore
    private let settings: DeveloperSettings
    private let mover: DeveloperStorageMover
    private let trash: FileTrashService
    private let volumeUUID: VolumeUUIDReader
    private let runningProcesses: ProcessReader
    private let freeSpace: FreeSpaceReader
    private let makeWritable: DeveloperStorageMover.CommandRunner
    private let removalMode: @Sendable (DeveloperStorageTool) -> RemovalMode
    private let now: @Sendable () -> Date

    public init(store: DeveloperStorageRecordStore = DeveloperStorageRecordStore(),
                history: DeveloperStorageHistoryStore = DeveloperStorageHistoryStore(), settings: DeveloperSettings = .live(),
                mover: DeveloperStorageMover = DeveloperStorageMover(), trash: FileTrashService = FileTrashService(),
                volumeUUID: @escaping VolumeUUIDReader = DeveloperStorageEngine.liveVolumeUUID,
                runningProcesses: @escaping ProcessReader = { BuildActivity.runningProcessNames(among: $0) },
                freeSpace: @escaping FreeSpaceReader = DeveloperStorageEngine.liveFreeSpace,
                makeWritable: @escaping DeveloperStorageMover.CommandRunner = DeveloperStorageMover.liveRunner,
                removalMode: @escaping @Sendable (DeveloperStorageTool) -> RemovalMode = DeveloperStorageEngine.oldCopyRemovalMode,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.history = history
        self.settings = settings
        self.mover = mover
        self.trash = trash
        self.volumeUUID = volumeUUID
        self.runningProcesses = runningProcesses
        self.freeSpace = freeSpace
        self.makeWritable = makeWritable
        self.removalMode = removalMode
        self.now = now
    }

    public static let liveVolumeUUID: VolumeUUIDReader = { path in
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
    }

    /// The same reading as the volume list's free space, so the plan and the copy agree.
    public static let liveFreeSpace: FreeSpaceReader = { path in
        let values = try URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values.volumeAvailableCapacityForImportantUsage else {
            throw DeveloperStorageEngineError.freeSpaceUnreadable(String(localized: "disk boş alanını bildirmedi"))
        }
        return available
    }

    static var allOwnerNames: Set<String> { DeveloperStorageTool.allCases.reduce(into: Set()) { $0.formUnion($1.ownerProcessNames) } }

    // MARK: One operation at a time

    /// The actor gives up isolation at every `await`; a reconcile started by a disk event in the middle of a
    /// move would read the setting before it changed and forget the entry. Operations therefore queue.
    private var isOperating = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private func beginOperation() async {
        guard isOperating else {
            isOperating = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func endOperation() {
        if waiting.isEmpty { isOperating = false } else { waiting.removeFirst().resume() }
    }

    public func record() throws -> DeveloperStorageRecord? { try store.load() }

    public func currentValues(_ tools: [DeveloperStorageTool] = DeveloperStorageTool.allCases) async -> [DeveloperStorageTool: String] {
        await settings.readAll(tools)
    }

    /// The GOPATH saved in Go's own environment file (`go env -w GOPATH=...`), which decides where the module
    /// cache lives while GOMODCACHE is not set. Nil when it is not set or Go cannot say.
    public func goEnvironmentPath() async -> String? {
        try? await settings.goEnvironment.read("GOPATH")
    }

    public func running() -> Set<String> { runningProcesses(Self.allOwnerNames) }

    // MARK: Moving

    /// Moves each planned tool in turn and reports every tool of the plan: moved, skipped or failed. A tool that
    /// fails keeps its old setting; the others go on. Cancelling the task stops the move: the copy under way is
    /// discarded, its setting stays, and the tools not reached yet are skipped. A switch that has begun is finished.
    public func move(_ plan: DeveloperStorageMovePlan, to volume: SystemDataExternalVolumes.Volume,
                     progress: @Sendable (DeveloperStorageTool) -> Void = { _ in }) async -> [DeveloperStorageEvent] {
        await beginOperation()
        defer { endOperation() }
        var events = DeveloperStorageTool.allCases.compactMap { tool in
            plan.skipped[tool].map { event(tool, .move, .skipped($0.explanation)) }
        }
        let stopped = DeveloperStorageEngineError.stopped.localizedDescription
        for item in plan.items {
            guard !Task.isCancelled else {
                events.append(event(item.tool, .move, .skipped(stopped)))
                continue
            }
            progress(item.tool)
            do {
                try await move(item, to: volume)
                events.append(event(item.tool, .move, .done))
            } catch DeveloperStorageEngineError.stopped {
                events.append(event(item.tool, .move, .skipped(stopped)))
            } catch { events.append(event(item.tool, .move, .failed(error.localizedDescription))) }
        }
        return log(events)
    }

    private func move(_ item: DeveloperStorageMoveItem, to volume: SystemDataExternalVolumes.Volume) async throws {
        guard let uuid = volume.uuid, volumeUUID(volume.url.path) == uuid else { throw DeveloperStorageCopyError.notOnVolume(item.destination) }
        let owners = runningProcesses(item.tool.ownerProcessNames)
        guard owners.isEmpty else { throw DeveloperStorageEngineError.ownerRunning(owners.sorted()) }
        // The recorded old value must be what the setting holds now, read without error.
        let current = try await settings.read(item.tool)
        guard DeveloperStoragePlanner.samePath(current, item.originalValue) else { throw DeveloperStorageEngineError.settingChanged }
        // The switch writes the shell file's block; a damaged one would refuse only after a copy that may take hours.
        if case .environment(let name) = item.tool.setting { _ = try settings.environment.readPersisted(name) }
        var fingerprint: DeveloperStorageFingerprint?
        // A folder that held data is never removed when the move is stopped; an empty one found in place is put back empty.
        let destinationState = Self.destinationState(item.destination)
        switch item.mode {
        case .copy:
            // The plan's size was measured earlier and other copies may have filled the drive since: the source's
            // exact fingerprint is checked against the free space right before ditto writes anything.
            let volumePath = volume.url.path
            do {
                fingerprint = try await mover.copy(from: item.source, to: item.destination, within: volumePath) { [freeSpace] source in
                    try Self.ensureRoom(toCopy: source, available: Self.readFreeSpace(freeSpace, at: volumePath))
                }
            } catch DeveloperStorageCopyError.copyFailed where Task.isCancelled {
                // A stopped ditto reports a failed copy, and the partial copy is already gone. A partial copy that
                // could not be removed keeps its own message, which says where it is.
                throw DeveloperStorageEngineError.stopped
            }
        // Cache the tool rebuilds: a folder kept by an earlier undo is its own and is used as it is.
        case .switchOnly: try mover.createFolder(item.destination, within: volume.url.path, keepingContents: true)
        }
        if Task.isCancelled {
            try Self.discardStoppedCopy(at: item.destination, was: destinationState)
            throw DeveloperStorageEngineError.stopped
        }
        // From here the move finishes even when stopped: a switch cut short between the record and the setting, or
        // between a failed write and its rollback, would leave the two disagreeing. A task of its own does not
        // inherit the cancellation.
        let switching = Task { try await self.switchSetting(item, to: volume, uuid: uuid, fingerprint: fingerprint) }
        try await switching.value
    }

    private enum DestinationState { case missing, empty, hasContents }

    private static func destinationState(_ path: String) -> DestinationState {
        guard FileManager.default.fileExists(atPath: path) else { return .missing }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [""]
        return names.isEmpty ? .empty : .hasContents
    }

    /// Removes the copy a stopped move left at `path`. A folder that held data before the move keeps what is there and
    /// the error names it; an empty one found in place is recreated empty.
    private static func discardStoppedCopy(at path: String, was state: DestinationState) throws {
        guard state != .hasContents else {
            throw DeveloperStorageEngineError.stoppedCopyLeft(path: path, reason: String(localized: "klasörde önceden veri vardı"))
        }
        do {
            try FileManager.default.removeItem(atPath: path)
            if state == .empty { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false) }
        } catch {
            throw DeveloperStorageEngineError.stoppedCopyLeft(path: path, reason: error.localizedDescription)
        }
    }

    private func switchSetting(_ item: DeveloperStorageMoveItem, to volume: SystemDataExternalVolumes.Volume, uuid: String,
                               fingerprint: DeveloperStorageFingerprint?) async throws {
        // A copy can take hours: the volume, the tools and the setting are checked again right before the switch.
        guard volumeUUID(item.destination) == uuid else { throw DeveloperStorageCopyError.notOnVolume(item.destination) }
        let ownersNow = runningProcesses(item.tool.ownerProcessNames)
        guard ownersNow.isEmpty else { throw DeveloperStorageEngineError.ownerRunning(ownersNow.sorted()) }
        guard try await DeveloperStoragePlanner.samePath(settings.read(item.tool), item.originalValue) else {
            throw DeveloperStorageEngineError.settingChanged
        }

        var record = try store.load() ?? DeveloperStorageRecord(volumeUUID: uuid, volumeName: volume.name)
        let entry = DeveloperStorageEntry(tool: item.tool, originalValue: item.originalValue, originalLocation: item.source,
                                          relativePath: DeveloperStorageVolumes.relativePath(for: item.tool), appliedValue: item.destination,
                                          phase: .switching, dataCopied: item.mode == .copy, copiedFingerprint: fingerprint, movedAt: now())
        record.upsert(entry)
        try store.save(record)
        do {
            try await settings.write(item.tool, value: item.destination, scope: .persistent)
        } catch {
            try await rollBack(item, after: error, record: record)
            throw error
        }
        try update(item.tool) { $0.phase = .active }
    }

    /// Any failure to read becomes `freeSpaceUnreadable` with its reason, so the copy stops and says why.
    static func readFreeSpace(_ reader: FreeSpaceReader, at path: String) throws -> Int64 {
        do { return try reader(path) } catch let error as DeveloperStorageEngineError {
            throw error
        } catch { throw DeveloperStorageEngineError.freeSpaceUnreadable(error.localizedDescription) }
    }

    /// `path` or its closest parent that exists: the folder a copy back recreates may be gone with its parents.
    static func nearestExistingFolder(of path: String) -> String {
        var current = path
        while !FileManager.default.fileExists(atPath: current), current != "/", !current.isEmpty {
            current = (current as NSString).deletingLastPathComponent
        }
        return current.isEmpty ? "/" : current
    }

    static func ensureRoom(toCopy source: DeveloperStorageFingerprint, available: Int64) throws {
        let needed = DeveloperStorageVolumes.requiredFreeBytes(toCopy: source)
        guard available >= needed else { throw DeveloperStorageEngineError.notEnoughSpace(needed: needed, available: available) }
    }

    /// Puts the old value back after a failed switch. If that fails too, the `switching` entry stays, so the next
    /// reconcile reads the setting and settles it.
    private func rollBack(_ item: DeveloperStorageMoveItem, after error: Error, record: DeveloperStorageRecord) async throws {
        do {
            try await settings.write(item.tool, value: item.originalValue, scope: .persistent)
        } catch let rollback {
            throw DeveloperStorageEngineError.rollbackFailed(error.localizedDescription, rollback: rollback.localizedDescription)
        }
        var record = record
        record.remove(item.tool)
        do { try store.save(record) } catch { throw DeveloperStorageEngineError.recordNotSaved(error.localizedDescription) }
    }

    // MARK: Following the volume

    /// Points every recorded tool at the volume while it is mounted and back at its old value while it is
    /// away. Without a record this reads nothing and changes nothing. A tool whose setting cannot be read is
    /// left as it is.
    public func reconcile(mounted volumes: [SystemDataExternalVolumes.Volume]) async -> DeveloperStorageReconcileOutcome {
        await beginOperation()
        defer { endOperation() }
        var outcome = DeveloperStorageReconcileOutcome()
        guard var record = try? store.load(), !record.isEmpty else { return outcome }
        let mountPath = mountPath(of: record, in: volumes)
        let read = await settings.readChecked(record.entries.map(\.tool))
        for tool in read.unreadable { outcome.failed[tool] = DeveloperStorageEngineError.unreadable.localizedDescription }
        record.entries.removeAll { read.unreadable.contains($0.tool) }
        let steps = DeveloperStoragePlanner.reconcile(record, mountPath: mountPath, currentValues: read.values,
                                                      runningProcesses: runningProcesses(Self.allOwnerNames))
        for step in steps {
            switch step {
            case .write(let tool, let value, let phase):
                guard let entry = record.entry(for: tool) else { continue }
                // A remount at another path changes the stored value too, so new shells and the next login follow.
                let moved = phase == .active && !DeveloperStoragePlanner.samePath(value, entry.appliedValue)
                do {
                    try await settings.write(tool, value: value, scope: moved ? .persistent : .session)
                    try update(tool) { entry in
                        entry.phase = phase
                        if phase == .active, let value { entry.appliedValue = value }
                        if phase == .fallback { entry.lastFallbackAt = now() }
                    }
                    if phase == .fallback { outcome.fellBack.append(tool) } else { outcome.reapplied.append(tool) }
                } catch { outcome.failed[tool] = error.localizedDescription }
            case .mark(let tool, let phase):
                do {
                    try update(tool) { entry in
                        entry.phase = phase
                        if phase == .fallback { entry.lastFallbackAt = now() }
                    }
                } catch { outcome.failed[tool] = error.localizedDescription }
            case .forget(let tool):
                do { try forget(tool) } catch { outcome.failed[tool] = error.localizedDescription }
            case .wait(let tool, let owners):
                outcome.waiting[tool] = owners
            case .restore:
                break
            }
        }
        _ = log(outcome.fellBack.map { event($0, .fallback, .done) } + outcome.reapplied.map { event($0, .reapply, .done) }
            + outcome.failed.sorted { $0.key.rawValue < $1.key.rawValue }.map { event($0.key, .reapply, .failed($0.value)) })
        return outcome
    }

    /// The mount path of the recorded volume, confirmed by asking the path itself for its UUID.
    private nonisolated func mountPath(of record: DeveloperStorageRecord, in volumes: [SystemDataExternalVolumes.Volume]) -> String? {
        DeveloperStorageVolumes.mountPath(ofUUID: record.volumeUUID, in: volumes).flatMap { volumeUUID($0) == record.volumeUUID ? $0 : nil }
    }

    // MARK: Undo

    /// Restores the old value of each tool exactly and forgets it. Data on the volume is never deleted. With
    /// `copyBack`, data whose old copy was deleted and that the tool cannot rebuild is copied back first; that
    /// needs the volume, so such a tool is refused while it is away.
    public func undo(_ tools: [DeveloperStorageTool], copyBack: Bool,
                     mounted volumes: [SystemDataExternalVolumes.Volume]) async -> [DeveloperStorageEvent] {
        await beginOperation()
        defer { endOperation() }
        var failures: [DeveloperStorageTool: String] = [:]
        var skipped: [DeveloperStorageTool: String] = [:]
        var done: [DeveloperStorageTool] = []
        func events() -> [DeveloperStorageEvent] {
            log(tools.compactMap { tool in
                if let reason = failures[tool] { return event(tool, .undo, .failed(reason)) }
                if let reason = skipped[tool] { return event(tool, .undo, .skipped(reason)) }
                return done.contains(tool) ? event(tool, .undo, .done) : nil
            })
        }
        let record: DeveloperStorageRecord
        do {
            guard let loaded = try store.load() else { return events() }
            record = loaded
        } catch {
            for tool in tools { failures[tool] = error.localizedDescription }
            return events()
        }
        let mountPath = mountPath(of: record, in: volumes)
        var entries = record.entries.filter { tools.contains($0.tool) }
        for entry in entries where copyBack && needsCopyBack(entry) && mountPath == nil {
            failures[entry.tool] = DeveloperStorageEngineError.volumeAway.localizedDescription
        }
        entries.removeAll { failures[$0.tool] != nil }
        let read = await settings.readChecked(entries.map(\.tool))
        for tool in read.unreadable { failures[tool] = DeveloperStorageEngineError.unreadable.localizedDescription }
        entries.removeAll { read.unreadable.contains($0.tool) }
        let steps = DeveloperStoragePlanner.undo(entries, currentValues: read.values, runningProcesses: runningProcesses(Self.allOwnerNames))
        for step in steps {
            do {
                switch step {
                case .restore(let tool, let value):
                    guard let entry = record.entry(for: tool) else { continue }
                    if copyBack, needsCopyBack(entry), let mountPath { try await copyBackData(entry, from: mountPath) }
                    try await settings.write(tool, value: value, scope: .persistent)
                    try forget(tool)
                    done.append(tool)
                case .forget(let tool):
                    guard let entry = record.entry(for: tool) else { continue }
                    if copyBack, needsCopyBack(entry), let mountPath { try await copyBackData(entry, from: mountPath) }
                    // The session already has the old value; the stored block may still name the volume.
                    if case .environment(let name) = tool.setting { try settings.environment.removePersisted(name) }
                    try forget(tool)
                    done.append(tool)
                case .wait(let tool, let owners):
                    skipped[tool] = DeveloperStorageEngineError.ownerRunning(owners).localizedDescription
                case .write, .mark:
                    break
                }
            } catch {
                if case .restore(let tool, _) = step { failures[tool] = error.localizedDescription }
                if case .forget(let tool) = step { failures[tool] = error.localizedDescription }
            }
        }
        return events()
    }

    /// What undoing `entry` leaves only on the drive, for the confirmation. Read-only and bounded by `timeout`;
    /// runs outside the actor so a slow drive does not hold up other work. Unknown while the recorded drive is
    /// not mounted at a path that confirms its UUID.
    public nonisolated func driveOnlyData(of entry: DeveloperStorageEntry, in record: DeveloperStorageRecord,
                                          mounted volumes: [SystemDataExternalVolumes.Volume],
                                          timeout: TimeInterval = DeveloperStorageDriveOnlyData.defaultTimeout) -> DeveloperStorageDriveOnlyData {
        guard let mountPath = mountPath(of: record, in: volumes) else { return .unknown(.driveAway) }
        let started = now()
        // What the copy-back brings home (Gradle's caches after its old copy was deleted) is not left behind.
        let copiedBack = entry.oldCopyRemoved ? Set(entry.tool.oldCopyRemovableSubpaths ?? []) : []
        return DeveloperStorageDriveOnlyData.find(driveFolder: mountPath + "/" + entry.relativePath, keptFolder: entry.originalLocation,
                                                  movedAt: entry.movedAt, deadline: started.addingTimeInterval(timeout),
                                                  ignoring: copiedBack, now: now)
    }

    private func needsCopyBack(_ entry: DeveloperStorageEntry) -> Bool {
        entry.oldCopyRemoved && !entry.tool.isRebuildable
    }

    /// Only what was deleted comes back; for Gradle that is its caches, next to the settings that stayed. A part
    /// copied back by an earlier attempt is recognised and skipped. Without the drive's folder there is nothing to
    /// bring back, and switching anyway would leave the tool without its data.
    private func copyBackData(_ entry: DeveloperStorageEntry, from mountPath: String) async throws {
        let copied = mountPath + "/" + entry.relativePath
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: copied, isDirectory: &isFolder), isFolder.boolValue else {
            throw DeveloperStorageEngineError.driveCopyMissing(copied)
        }
        for part in entry.tool.oldCopyRemovableSubpaths ?? [""] {
            let suffix = part.isEmpty ? "" : "/" + part
            guard part.isEmpty || FileManager.default.fileExists(atPath: copied + suffix) else { continue }
            let destination = entry.originalLocation + suffix
            // The copy fills the startup disk: its free space is checked against the drive copy before ditto writes.
            try await mover.copy(from: copied + suffix, to: destination) { [freeSpace] source in
                try Self.ensureRoom(toCopy: source, available: Self.readFreeSpace(freeSpace, at: Self.nearestExistingFolder(of: destination)))
            }
        }
        try update(entry.tool) { $0.oldCopyRemoved = false }
    }

    // MARK: Old copies

    /// Removes the data left at the old location after a move, once the person confirmed. Only while the tool
    /// uses the volume and never fell back since the move: during a fallback the tool wrote to the old location,
    /// and that data exists nowhere else. Data the tool cannot rebuild goes to the Trash; Gradle keeps its
    /// configuration files.
    public func deleteOldCopy(of tool: DeveloperStorageTool, mounted volumes: [SystemDataExternalVolumes.Volume]) async throws {
        await beginOperation()
        defer { endOperation() }
        do {
            try await removeOldCopy(of: tool, mounted: volumes)
            _ = log([event(tool, .removeOldCopy, .done)])
        } catch {
            _ = log([event(tool, .removeOldCopy, .failed(error.localizedDescription))])
            throw error
        }
    }

    /// Deletes only when the tool demonstrably uses the volume's copy: the setting reads back the volume path, the
    /// copy is there, and a copied old location still matches the fingerprint verified at the move.
    private func removeOldCopy(of tool: DeveloperStorageTool, mounted volumes: [SystemDataExternalVolumes.Volume]) async throws {
        guard let record = try store.load(), let entry = record.entry(for: tool) else { throw DeveloperStorageEngineError.notRecorded }
        guard !entry.oldCopyRemoved else { throw DeveloperStorageEngineError.oldCopyMissing }
        guard entry.phase == .active, mountPath(of: record, in: volumes) != nil else { throw DeveloperStorageEngineError.volumeAway }
        guard entry.lastFallbackAt == nil else { throw DeveloperStorageEngineError.oldCopyMayHaveNewData }
        guard try await DeveloperStoragePlanner.samePath(settings.read(tool), entry.appliedValue) else {
            throw DeveloperStorageEngineError.settingChanged
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: entry.appliedValue, isDirectory: &isFolder), isFolder.boolValue,
              volumeUUID(entry.appliedValue) == record.volumeUUID else { throw DeveloperStorageEngineError.newCopyMissing }
        let root = entry.originalLocation
        // Never the volume's own copy: the old location must be on another volume than the record's.
        guard volumeUUID(root) != record.volumeUUID, !DeveloperStoragePlanner.samePath(root, entry.appliedValue) else {
            throw DeveloperStorageEngineError.oldCopyMissing
        }
        if entry.dataCopied, FileManager.default.fileExists(atPath: root) {
            guard let verified = entry.copiedFingerprint else { throw DeveloperStorageEngineError.oldCopyUnverified }
            guard try DeveloperStorageMover.readableFingerprint(of: root) == verified else { throw DeveloperStorageEngineError.oldCopyUnverified }
        }
        let targets = (tool.oldCopyRemovableSubpaths?.map { root + "/" + $0 } ?? [root]).filter { FileManager.default.fileExists(atPath: $0) }
        if !targets.isEmpty {
            if tool == .goModuleCache {
                // Go writes its module cache read-only; deletion needs write permission on the folders.
                let writable = await makeWritable("/bin/chmod", ["-R", "u+w", root])
                guard writable.status == 0 else { throw DeveloperStorageEngineError.removalFailed(writable.message) }
            }
            // Measuring may take a while; the tool must still be closed at the moment of deletion.
            let owners = runningProcesses(tool.ownerProcessNames)
            guard owners.isEmpty else { throw DeveloperStorageEngineError.ownerRunning(owners.sorted()) }
            let requests = try targets.map { path -> FileTrashRequest in
                let url = URL(fileURLWithPath: path)
                return FileTrashRequest(url: url, identity: try FileIdentity.read(url), root: url.deletingLastPathComponent())
            }
            let results = await trash.remove(requests, mode: removalMode(tool))
            if let failure = results.compactMap(\.error).first { throw DeveloperStorageEngineError.removalFailed(failure) }
            // A cancelled removal stops early and returns no result for what it did not reach.
            guard results.count == requests.count else { throw DeveloperStorageEngineError.removalStopped }
        }
        try update(tool) { $0.oldCopyRemoved = true }
    }

    /// Moves the tool's folder on the drive to the Trash: what an undo or a move that stopped before switching left
    /// there, which blocks the next move. Refused while the record says a tool uses it; the folder must be a real
    /// folder on that volume, never a link.
    public func trashDriveFolder(of tool: DeveloperStorageTool, on volume: SystemDataExternalVolumes.Volume) async throws {
        await beginOperation()
        defer { endOperation() }
        if let record = try store.load(), record.entry(for: tool) != nil { throw DeveloperStorageEngineError.driveFolderInUse }
        let path = DeveloperStorageVolumes.destination(for: tool, mountPath: volume.url.path)
        guard let uuid = volume.uuid, volumeUUID(path) == uuid else { throw DeveloperStorageCopyError.notOnVolume(path) }
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw DeveloperStorageCopyError.unsafeDestination(path) }
        let url = URL(fileURLWithPath: path)
        let request = FileTrashRequest(url: url, identity: try FileIdentity.read(url), root: url.deletingLastPathComponent())
        let results = await trash.remove([request], mode: .moveToTrash)
        if let failure = results.compactMap(\.error).first { throw DeveloperStorageEngineError.removalFailed(failure) }
        guard results.count == 1 else { throw DeveloperStorageEngineError.removalStopped }
    }

    /// Rebuildable caches are deleted; anything else goes to the Trash, from where it can still be put back.
    public static let oldCopyRemovalMode: @Sendable (DeveloperStorageTool) -> RemovalMode = { tool in
        tool.isRebuildable ? .deletePermanently : .moveToTrash
    }

    // MARK: Record

    private func event(_ tool: DeveloperStorageTool, _ action: DeveloperStorageEvent.Action,
                       _ outcome: DeveloperStorageEvent.Outcome) -> DeveloperStorageEvent {
        DeveloperStorageEvent(date: now(), tool: tool, action: action, outcome: outcome)
    }

    /// The history file that could not be written, if the last attempt failed; the results themselves are still
    /// returned to the caller.
    public private(set) var historyError: String?

    private func log(_ events: [DeveloperStorageEvent]) -> [DeveloperStorageEvent] {
        do {
            try history.append(events)
            historyError = nil
        } catch { historyError = error.localizedDescription }
        return events
    }

    public func recentEvents() throws -> [DeveloperStorageEvent] { try history.load() }

    private func update(_ tool: DeveloperStorageTool, _ change: (inout DeveloperStorageEntry) -> Void) throws {
        guard var record = try store.load(), var entry = record.entry(for: tool) else { throw DeveloperStorageEngineError.notRecorded }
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
