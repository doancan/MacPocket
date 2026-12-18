import Foundation

/// One step that brings a tool's setting to where it should be. Steps are decided here and carried out by the
/// engine, which reads the setting back before it marks a phase.
public enum DeveloperStorageStep: Equatable, Sendable {
    /// Write `value` to the tool's setting; nil removes the setting.
    case write(DeveloperStorageTool, value: String?, then: DeveloperStorageEntry.Phase)
    /// Only the record changes; the setting already holds the right value.
    case mark(DeveloperStorageTool, DeveloperStorageEntry.Phase)
    /// Undo: write the old value back (nil removes the setting), then drop the entry.
    case restore(DeveloperStorageTool, value: String?)
    /// The setting never changed (a move that stopped before switching); the entry goes.
    case forget(DeveloperStorageTool)
    /// The setting cannot be written while these processes run; retried when they quit.
    case wait(DeveloperStorageTool, for: [String])
}

/// Why a selected tool is not part of a move.
public enum DeveloperStorageSkipReason: Equatable, Sendable {
    case guided
    case travelsWith(DeveloperStorageTool)
    case alreadyMoved
    case alreadyOnVolume
    case ownerRunning([String])
    /// The person's shell file sets the tool's variable; it would win over the setting in their shells.
    case setInShellFile(String)
    /// A shell file could not be read; it may set the tool's variable.
    case shellFileUnreadable(String)
    /// The drive already holds a folder for this tool (left by an undo or a move that failed before switching);
    /// copied data is never merged into it.
    case driveFolderExists(String)

    public var explanation: String {
        switch self {
        case .guided: String(localized: "Bu araç kendi ayarlarından taşınır.")
        case .travelsWith(let carrier): String(localized: "\(carrier.title) ile birlikte taşınır.")
        case .alreadyMoved: String(localized: "Zaten taşındı.")
        case .alreadyOnVolume: String(localized: "Zaten bu diskte.")
        case .ownerRunning(let owners): String(localized: "Taşımak için önce kapat: \(owners.joined(separator: ", ")).")
        case .setInShellFile(let file):
            String(localized: "Kabuk ayarların yönetiyor: \(file) bu aracın konumunu ayarlıyor; oradaki satırı kaldırırsan taşınabilir.")
        case .shellFileUnreadable(let file):
            String(localized: "\(file) okunamadı; bu aracın konumunu ayarlıyor olabilir. Dosya okunabilir olunca taşınabilir.")
        case .driveFolderExists(let path):
            String(localized: "Diskte bu araç için önceden kalmış bir klasör var: \(path). Taşımak için önce onu Çöp Sepeti’ne taşı.")
        }
    }
}

/// Why the whole move cannot start.
public enum DeveloperStorageMoveProblem: Error, LocalizedError, Equatable, Sendable {
    case volume(DeveloperStorageVolumeProblem)
    case otherVolumeInUse(String)
    case otherBuildManages
    case notEnoughSpace(needed: Int64, available: Int64?)
    /// These tools' folders are still being measured or could not be measured completely.
    case sizeUnknown([DeveloperStorageTool])
    case nothingToMove

    public var errorDescription: String? {
        switch self {
        case .volume(let problem): problem.explanation
        case .otherVolumeInUse(let name):
            String(localized: "Araçlar şu an “\(name)” diskinde. Önce hepsini geri al, sonra başka bir disk seç.")
        case .otherBuildManages:
            String(localized: "Bu konumları MacPocket'in diğer kopyası (geliştirme ya da yayın sürümü) yönetiyor. Önce oradan geri al.")
        case .notEnoughSpace(let needed, _):
            String(localized: "Diskte yeterli boş alan yok: taşınacak verinin iki katı (\(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file))) gerekiyor.")
        case .sizeUnknown(let tools):
            String(localized: "Boyutu tam ölçülemedi (ölçüm süresi doldu ya da bir kısmı okunamadı): \(tools.map(\.title).joined(separator: ", ")). Boyutu bilinmeyen veri taşınmaz.")
        case .nothingToMove: String(localized: "Taşınacak araç seçilmedi.")
        }
    }
}

public struct DeveloperStorageMoveItem: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// Copy, verify, then switch. The old copy stays until the person deletes it.
        case copy
        /// Switch only; the tool rebuilds its data on the volume. The old data stays until deleted.
        case switchOnly
    }

    public let tool: DeveloperStorageTool
    public let mode: Mode
    public let source: String
    public let destination: String
    public let bytes: Int64
    /// The explicit setting before the move, recorded for undo.
    public let originalValue: String?
}

public struct DeveloperStorageMovePlan: Equatable, Sendable {
    public let items: [DeveloperStorageMoveItem]
    public let skipped: [DeveloperStorageTool: DeveloperStorageSkipReason]
    public let bytesToCopy: Int64
    /// Latency-sensitive tools on a drive measured as slow; the page recommends leaving them on the Mac.
    public let slowDriveWarnings: [DeveloperStorageTool]

    /// Size of the Xcode data in the plan, which stays on the Mac until its old copy is deleted; nil without Xcode.
    public var xcodeBytes: Int64? {
        let xcode = items.filter(\.tool.belongsToXcode)
        return xcode.isEmpty ? nil : xcode.reduce(Int64(0)) { $0 + $1.bytes }
    }
}

/// The pure rules of the developer storage location: what to move, how, and how to follow the volume as it
/// comes and goes (ADR 0014).
public enum DeveloperStoragePlanner {
    // MARK: Moving

    public struct MoveInput: Sendable {
        public var selection: [DeveloperStorageTool: DeveloperStorageMoveItem.Mode?]
        /// Each tool's measured size; a missing tool counts as unknown.
        public var sizes: [DeveloperStorageTool: DeveloperStorageSize]
        public var context: DeveloperStorageContext
        public var volume: SystemDataExternalVolumes.Volume
        public var speed: DeveloperStorageVolumes.Speed
        public var runningProcesses: Set<String>
        public var record: DeveloperStorageRecord?
        public var otherBuildManages: Bool
        /// Tools whose folder on the volume already holds something (see `DeveloperStorageVolumes.occupiedDestinations`).
        public var occupiedDestinations: Set<DeveloperStorageTool> = []

        /// - Parameter selection: the tools to move; a nil mode picks the default (switch for rebuildable data).
        public init(selection: [DeveloperStorageTool: DeveloperStorageMoveItem.Mode?], sizes: [DeveloperStorageTool: DeveloperStorageSize],
                    context: DeveloperStorageContext, volume: SystemDataExternalVolumes.Volume, speed: DeveloperStorageVolumes.Speed = .unmeasured,
                    runningProcesses: Set<String> = [], record: DeveloperStorageRecord? = nil, otherBuildManages: Bool = false) {
            self.selection = selection
            self.sizes = sizes
            self.context = context
            self.volume = volume
            self.speed = speed
            self.runningProcesses = runningProcesses
            self.record = record
            self.otherBuildManages = otherBuildManages
        }
    }

    public static func defaultMode(for tool: DeveloperStorageTool) -> DeveloperStorageMoveItem.Mode {
        tool.isRebuildable ? .switchOnly : .copy
    }

    public static func planMove(_ input: MoveInput) throws(DeveloperStorageMoveProblem) -> DeveloperStorageMovePlan {
        if let problem = DeveloperStorageVolumes.problem(with: input.volume) { throw .volume(problem) }
        if input.otherBuildManages { throw .otherBuildManages }
        if let record = input.record, !record.isEmpty, record.volumeUUID != input.volume.uuid {
            throw .otherVolumeInUse(record.volumeName)
        }
        let mountPath = input.volume.url.path
        var items: [DeveloperStorageMoveItem] = []
        var unmeasured: [DeveloperStorageTool] = []
        var skipped: [DeveloperStorageTool: DeveloperStorageSkipReason] = [:]
        for tool in DeveloperStorageTool.allCases {
            guard let requested = input.selection[tool] else { continue }
            if let reason = skipReason(tool, input: input, mountPath: mountPath) {
                skipped[tool] = reason
                continue
            }
            let mode: DeveloperStorageMoveItem.Mode = tool.isRebuildable ? (requested ?? .switchOnly) : .copy
            // The free-space check and the confirmation both need the real size; a lower bound is not enough.
            guard let bytes = input.sizes[tool]?.knownBytes else {
                unmeasured.append(tool)
                continue
            }
            items.append(DeveloperStorageMoveItem(tool: tool, mode: mode, source: input.context.currentLocation(of: tool),
                                                  destination: DeveloperStorageVolumes.destination(for: tool, mountPath: mountPath),
                                                  bytes: max(0, bytes), originalValue: input.context.currentValues[tool]))
        }
        guard !unmeasured.isEmpty || !items.isEmpty else { throw .nothingToMove }
        guard unmeasured.isEmpty else { throw .sizeUnknown(unmeasured) }
        let bytesToCopy = items.filter { $0.mode == .copy }.reduce(Int64(0)) { $0 + $1.bytes }
        guard DeveloperStorageVolumes.hasRoom(availableBytes: input.volume.availableBytes, toCopy: bytesToCopy) else {
            throw .notEnoughSpace(needed: bytesToCopy * DeveloperStorageVolumes.freeSpaceFactor, available: input.volume.availableBytes)
        }
        let warnings = input.speed == .slow ? items.map(\.tool).filter(\.isLatencySensitive) : []
        return DeveloperStorageMovePlan(items: items, skipped: skipped, bytesToCopy: bytesToCopy, slowDriveWarnings: warnings)
    }

    /// Why `tool` would not be part of a move with `input`; nil when it would be.
    public static func skipReason(for tool: DeveloperStorageTool, in input: MoveInput) -> DeveloperStorageSkipReason? {
        skipReason(tool, input: input, mountPath: input.volume.url.path)
    }

    private static func skipReason(_ tool: DeveloperStorageTool, input: MoveInput, mountPath: String) -> DeveloperStorageSkipReason? {
        if tool.setting == .guided { return .guided }
        if let carrier = tool.travelsWith, input.selection[carrier] != nil || input.record?.entry(for: carrier) != nil {
            return .travelsWith(carrier)
        }
        if input.record?.entry(for: tool) != nil { return .alreadyMoved }
        if isInside(input.context.currentLocation(of: tool), mountPath) { return .alreadyOnVolume }
        // A rebuildable cache switches to the folder as it is; copied data would have to replace it.
        if !tool.isRebuildable, input.occupiedDestinations.contains(tool) {
            return .driveFolderExists(DeveloperStorageVolumes.destination(for: tool, mountPath: mountPath))
        }
        if let file = input.context.shellFile(overriding: tool) { return .setInShellFile(file) }
        if let file = input.context.unreadableShellFiles.first, !input.context.shellRelevantVariables(of: tool).isEmpty {
            return .shellFileUnreadable(file)
        }
        let owners = tool.ownerProcessNames.intersection(input.runningProcesses)
        if !owners.isEmpty { return .ownerRunning(owners.sorted()) }
        return nil
    }

    // MARK: Following the volume

    /// The steps that make every recorded tool point where it should: to the volume while it is mounted at
    /// `mountPath`, to its old value while it is away.
    ///
    /// - Parameters:
    ///   - currentValues: each recorded tool's setting as read now; a missing key means the setting is not set.
    ///   - runningProcesses: names of running processes; a preference is not written while its app runs.
    public static func reconcile(_ record: DeveloperStorageRecord, mountPath: String?, currentValues: [DeveloperStorageTool: String],
                                 runningProcesses: Set<String>) -> [DeveloperStorageStep] {
        record.entries.compactMap { entry in
            step(for: entry, mountPath: mountPath, current: currentValues[entry.tool], runningProcesses: runningProcesses)
        }
    }

    static func step(for entry: DeveloperStorageEntry, mountPath: String?, current: String?,
                     runningProcesses: Set<String>) -> DeveloperStorageStep? {
        let tool = entry.tool
        let mounted = mountPath.map { $0 + "/" + entry.relativePath }
        let desired = mounted ?? entry.originalValue
        let desiredPhase: DeveloperStorageEntry.Phase = mounted == nil ? .fallback : .active
        switch entry.phase {
        case .changedElsewhere:
            return nil
        case .switching:
            // The write landed (a crash came before the record said so); the next pass follows the volume.
            if samePath(current, entry.appliedValue) || mounted.map({ samePath(current, $0) }) == true { return .mark(tool, .active) }
            if samePath(current, entry.originalValue) { return .forget(tool) }
            return .mark(tool, .changedElsewhere)
        case .active, .fallback:
            if samePath(current, desired) { return entry.phase == desiredPhase ? nil : .mark(tool, desiredPhase) }
            guard samePath(current, entry.appliedValue) || samePath(current, entry.originalValue) else { return .mark(tool, .changedElsewhere) }
            if case .preference = tool.setting {
                let owners = tool.ownerProcessNames.intersection(runningProcesses)
                if !owners.isEmpty { return .wait(tool, for: owners.sorted()) }
            }
            return .write(tool, value: desired, then: desiredPhase)
        }
    }

    /// Undo: every recorded tool back to its exact old value. Tools changed elsewhere are only forgotten.
    public static func undo(_ entries: [DeveloperStorageEntry], currentValues: [DeveloperStorageTool: String],
                            runningProcesses: Set<String>) -> [DeveloperStorageStep] {
        entries.map { entry in
            let tool = entry.tool
            if entry.phase == .changedElsewhere || samePath(currentValues[tool], entry.originalValue) { return .forget(tool) }
            if case .preference = tool.setting {
                let owners = tool.ownerProcessNames.intersection(runningProcesses)
                if !owners.isEmpty { return .wait(tool, for: owners.sorted()) }
            }
            return .restore(tool, value: entry.originalValue)
        }
    }

    // MARK: Paths

    /// Two setting values point at the same place: both absent, or the same path once `~`, `.`/`..` and a
    /// trailing slash are normalised.
    public static func samePath(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (left?, right?): normalize(left) == normalize(right)
        default: false
        }
    }

    static func normalize(_ path: String) -> String {
        let standardized = (path as NSString).expandingTildeInPath
        let cleaned = (standardized as NSString).standardizingPath
        return cleaned.count > 1 && cleaned.hasSuffix("/") ? String(cleaned.dropLast()) : cleaned
    }

    static func isInside(_ path: String, _ root: String) -> Bool {
        let path = normalize(path), root = normalize(root)
        return path == root || path.hasPrefix(root + "/")
    }
}
