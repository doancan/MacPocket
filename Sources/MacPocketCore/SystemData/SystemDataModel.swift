import Foundation

/// How careful the user has to be before removing an item.
public enum SystemDataSafety: String, Codable, Sendable, CaseIterable, Comparable {
    /// The owning tool rebuilds it on its own; nothing is lost but time.
    case safe
    /// Costs something to get back (a download, a login, a simulator); never preselected.
    case review
    /// MacPocket does not remove it; the item explains how to do that yourself.
    case manual

    public var localizedTitle: String {
        switch self {
        case .safe: String(localized: "Güvenli")
        case .review: String(localized: "İncele")
        case .manual: String(localized: "Elle")
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.order < rhs.order }
    private var order: Int { switch self { case .safe: 0; case .review: 1; case .manual: 2 } }
}

/// What it takes to get an item back after it is removed.
public enum SystemDataRegeneration: String, Codable, Sendable {
    case rebuildsLocally, downloadsAgain, notNeededAgain, doesNotReturn

    public var localizedTitle: String {
        switch self {
        case .rebuildsLocally: String(localized: "Bu Mac’te yeniden oluşur")
        case .downloadsAgain: String(localized: "Yeniden indirilir")
        case .notNeededAgain: String(localized: "Bir daha gerekmez")
        case .doesNotReturn: String(localized: "Geri gelmez")
        }
    }

    public var needsNetwork: Bool { self == .downloadsAgain }
}

public enum SystemDataGroup: String, Codable, Sendable, CaseIterable, Identifiable {
    case snapshots, simulators, xcode, packages, toolchains, aiModels, logs, temporary
    case docker, virtualMachines, trash, backups, android, appData, appCaches, downloads, projects, system, other
    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .snapshots: String(localized: "Time Machine anlık görüntüleri")
        case .simulators: String(localized: "Simülatörler")
        case .xcode: String(localized: "Xcode")
        case .packages: String(localized: "Paket yöneticileri")
        case .toolchains: String(localized: "Geliştirici araçları")
        case .aiModels: String(localized: "Yapay zekâ modelleri ve araçları")
        case .logs: String(localized: "Günlükler ve tanılama")
        case .temporary: String(localized: "Geçici dosyalar")
        case .docker: String(localized: "Docker")
        case .virtualMachines: String(localized: "Sanal makineler")
        case .trash: String(localized: "Çöp Sepeti")
        case .backups: String(localized: "iOS aygıt yedekleri")
        case .android: String(localized: "Android")
        case .appData: String(localized: "Uygulama verileri ve önbellekleri")
        case .appCaches: String(localized: "Uygulama önbellekleri")
        case .downloads: String(localized: "İndirilenler")
        case .projects: String(localized: "Proje derleme klasörleri")
        case .system: String(localized: "Sistem")
        case .other: String(localized: "Diğer büyük klasörler")
        }
    }

    public var symbol: String {
        switch self {
        case .snapshots: "clock.arrow.circlepath"
        case .simulators: "iphone.gen3"
        case .xcode: "hammer"
        case .packages: "shippingbox"
        case .toolchains: "wrench.and.screwdriver"
        case .aiModels: "brain"
        case .logs: "list.bullet.rectangle"
        case .temporary: "timer"
        case .docker: "cube.box"
        case .virtualMachines: "desktopcomputer"
        case .trash: "trash"
        case .backups: "iphone.and.arrow.forward"
        case .android: "smartphone"
        case .appData: "archivebox"
        case .appCaches: "square.stack.3d.up"
        case .downloads: "arrow.down.circle"
        case .projects: "folder.badge.gearshape"
        case .system: "gearshape.2"
        case .other: "questionmark.folder"
        }
    }
}

/// An external program MacPocket would run for an item, shown verbatim before it runs.
public struct SystemDataCommand: Codable, Sendable, Equatable {
    public let executable: String
    public let arguments: [String]
    public let asAdministrator: Bool
    /// Run as the user first; ask for an administrator password only when that fails. Keeps a password prompt
    /// away from commands that macOS lets a user run on their own data (`tmutil deletelocalsnapshots` on a
    /// user snapshot).
    public let administratorFallback: Bool

    public init(_ executable: String, _ arguments: [String] = [], asAdministrator: Bool = false, administratorFallback: Bool = false) {
        self.executable = executable
        self.arguments = arguments
        self.asAdministrator = asAdministrator
        self.administratorFallback = administratorFallback
    }

    /// The same command, run as an administrator.
    public var elevated: SystemDataCommand { SystemDataCommand(executable, arguments, asAdministrator: true) }

    /// The command line as a person would type it, quoting only what needs it.
    public var displayLine: String {
        let line = ([executable] + arguments).map(Self.quoted).joined(separator: " ")
        return asAdministrator ? String(localized: "Yönetici olarak: \(line)") : line
    }

    static func quoted(_ word: String) -> String {
        guard !word.isEmpty, word.range(of: #"^[A-Za-z0-9_@%+=:,./-]+$"#, options: .regularExpression) == nil else { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// What removing an item means.
public enum SystemDataAction: Codable, Sendable, Equatable {
    /// The item's folder itself goes.
    case removeFolder
    /// Every direct child goes; the folder stays (a cache root macOS expects to exist).
    case removeContents
    /// Direct children not touched for this many days go.
    case removeContentsOlderThan(days: Int)
    /// Every direct child goes, except an entry with this name inside a child folder: that entry and the
    /// folder holding it stay (the notes a coding tool keeps next to its session logs).
    case removeContentsKeepingNested(String)
    /// The entry itself goes, but only while it is still untouched for this many days when removal runs: a
    /// saved report can be days old, and a file of the same name may have arrived since.
    case removeIfUntouched(days: Int)
    case run(SystemDataCommand)
    /// Not removable by MacPocket; the text says what to do.
    case manual(hint: String)

    /// Removes a folder's children rather than the folder: those skip what macOS protects.
    public var removesChildren: Bool {
        switch self {
        case .removeContents, .removeContentsOlderThan, .removeContentsKeepingNested: true
        default: false
        }
    }

    /// What to do instead, for a row MacPocket won't delete.
    public var manualHint: String? { if case .manual(let hint) = self { hint } else { nil } }
}

/// The Developer page section that removes a row's data instead of Disk Temizleyici (ADR 0016). Such a row is
/// shown with its size and a link there, never offered for removal here.
public enum SystemDataManagingPage: String, Codable, Sendable {
    /// Geliştirici › Simülatörler: each device is reset or deleted on its own.
    case developerSimulators
    /// Geliştirici › Depolama Yeri: the old copy of a tool moved to the developer disk.
    case developerStorageLocation
}

public struct SystemDataItem: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let group: SystemDataGroup
    public let title: String
    public let detail: String
    public let safety: SystemDataSafety
    public let regeneration: SystemDataRegeneration
    /// Folders this item measures, canonical and absolute. Empty for command-only items.
    public let paths: [String]
    public let sizeBytes: Int64
    /// Newest change seen inside the item, nil when it is not a folder MacPocket walked.
    public let lastActivity: Date?
    public let action: SystemDataAction
    /// Shown next to the confirmation when removal can lose data (Docker volumes, databases).
    public let warning: String?
    /// Apps that must be quit before this item is removed.
    public let busyBundleIDs: [String]
    /// False for items macOS cannot size (local snapshots); they are listed but never counted.
    public let sizeKnown: Bool
    /// The project folder a build output belongs to, so one project's costs can be grouped.
    public let projectPath: String?
    /// The Developer page section that removes this data; nil for rows Disk Temizleyici removes or explains.
    public let managedBy: SystemDataManagingPage?
    /// The drive (volume UUID) each of `paths` was on when the scan saw it, so a saved report never removes from
    /// another drive mounted at the same path. Nil in reports saved before drives were recorded.
    public let volumeIDs: [String]?

    public init(id: String, group: SystemDataGroup, title: String, detail: String, safety: SystemDataSafety,
                regeneration: SystemDataRegeneration, paths: [String], sizeBytes: Int64, lastActivity: Date? = nil,
                action: SystemDataAction, warning: String? = nil, busyBundleIDs: [String] = [],
                sizeKnown: Bool = true, projectPath: String? = nil, managedBy: SystemDataManagingPage? = nil, volumeIDs: [String]? = nil) {
        self.id = id
        self.group = group
        self.title = title
        self.detail = detail
        self.safety = safety
        self.regeneration = regeneration
        self.paths = paths
        self.sizeBytes = max(0, sizeBytes)
        self.lastActivity = lastActivity
        self.action = action
        self.warning = warning
        self.busyBundleIDs = busyBundleIDs
        self.sizeKnown = sizeKnown
        self.projectPath = projectPath
        self.managedBy = managedBy
        self.volumeIDs = volumeIDs
    }

    /// A single folder that is only read and costs something to rebuild can be packed into a verified archive
    /// instead of being deleted. An app's own folder (`.other`) is never one: the app may be writing to it, and
    /// nothing tells whether it is running.
    public var isArchivable: Bool {
        guard !isCompilerCache else { return false }
        guard case .removeFolder = action, paths.count == 1, safety == .review, sizeKnown, busyBundleIDs.isEmpty else { return false }
        return group == .projects || group == .xcode || group == .toolchains || group == .android
    }

    /// Rust's incremental cache is rewritten by every build, so keeping it packed would never pay off.
    private var isCompilerCache: Bool { id.hasPrefix(SystemDataCargoRows.incrementalPrefix) }

    /// Folders that are only ever read can be stored compressed instead of deleted, so every path keeps
    /// working. Not an app's own folder or an emulator's disk images: files there may be written at any time.
    public var isShrinkable: Bool {
        guard !isCompilerCache, safety == .review, sizeKnown, !paths.isEmpty, busyBundleIDs.isEmpty, id != SystemDataCatalog.androidDevicesID else { return false }
        switch action {
        case .removeFolder, .removeContents: break
        default: return false
        }
        return [.projects, .xcode, .toolchains, .android, .packages].contains(group)
    }

    /// The same item after its size changed (for example once it was shrunk).
    public func resized(to bytes: Int64) -> SystemDataItem {
        SystemDataItem(id: id, group: group, title: title, detail: detail, safety: safety, regeneration: regeneration, paths: paths,
                       sizeBytes: bytes, lastActivity: lastActivity, action: action, warning: warning, busyBundleIDs: busyBundleIDs,
                       sizeKnown: sizeKnown, projectPath: projectPath, managedBy: managedBy, volumeIDs: volumeIDs)
    }

    /// The same item with the drives its paths are on now; unchanged when a drive cannot be told.
    func onVolumes(_ volumeID: (String) -> String?) -> SystemDataItem {
        let ids = paths.compactMap(volumeID)
        guard !paths.isEmpty, ids.count == paths.count else { return self }
        return SystemDataItem(id: id, group: group, title: title, detail: detail, safety: safety, regeneration: regeneration, paths: paths,
                              sizeBytes: sizeBytes, lastActivity: lastActivity, action: action, warning: warning, busyBundleIDs: busyBundleIDs,
                              sizeKnown: sizeKnown, projectPath: projectPath, managedBy: managedBy, volumeIDs: ids)
    }

    public var isRemovable: Bool {
        if case .manual = action { return false }
        return safety != .manual
    }

    /// Days since the newest change inside the item; nil when unknown.
    public func idleDays(now: Date = Date()) -> Int? {
        guard let lastActivity else { return nil }
        return max(0, Int(now.timeIntervalSince(lastActivity) / 86_400))
    }
}

/// Why a System Data result is short, as the page words it.
public enum SystemDataPartialNotice: Equatable, Sendable {
    /// The time or entry budget ended the scan early.
    case timeLimit
    /// This many places were unreadable and Full Disk Access is not granted, so granting it may help.
    case unreadable(Int)
    /// This many places stay unreadable with Full Disk Access granted: macOS protects them from every app.
    case protectedBySystem(Int)
}

public struct SystemDataReport: Codable, Sendable, Equatable {
    public let scannedAt: Date
    public let items: [SystemDataItem]
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let purgeableBytes: Int64
    /// False when a time or entry budget (or a cancel) ended the scan early.
    public let complete: Bool
    /// How many places could not be read (no permission), so their sizes are missing from the totals. A
    /// finished scan with unreadable places is still a scan; the page says what is missing.
    public let unreadablePlaces: Int

    public init(scannedAt: Date, items: [SystemDataItem], totalBytes: Int64, freeBytes: Int64, purgeableBytes: Int64,
                complete: Bool, unreadablePlaces: Int = 0) {
        self.scannedAt = scannedAt
        self.items = items
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.purgeableBytes = purgeableBytes
        self.complete = complete
        self.unreadablePlaces = max(0, unreadablePlaces)
    }

    private enum CodingKeys: String, CodingKey {
        case scannedAt, items, totalBytes, freeBytes, purgeableBytes, complete, unreadablePlaces
    }

    /// Reports from before unreadable places were counted have none.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(scannedAt: try container.decode(Date.self, forKey: .scannedAt), items: try container.decode([SystemDataItem].self, forKey: .items),
                  totalBytes: try container.decode(Int64.self, forKey: .totalBytes), freeBytes: try container.decode(Int64.self, forKey: .freeBytes),
                  purgeableBytes: try container.decode(Int64.self, forKey: .purgeableBytes), complete: try container.decode(Bool.self, forKey: .complete),
                  unreadablePlaces: try container.decodeIfPresent(Int.self, forKey: .unreadablePlaces) ?? 0)
    }

    /// True when the numbers may be lower than reality for any reason.
    public var isPartial: Bool { !complete || unreadablePlaces > 0 }

    /// What to tell the person about a partial result, nil when there is nothing to say. A cut-off scan is
    /// reported as that and nothing else. For unreadable places the advice depends on Full Disk Access: it is
    /// only worth suggesting while it is missing, because the places still unread once it is granted (root-only
    /// system caches, the Spotlight index) are closed to every app.
    public func partialNotice(fullDiskAccessGranted: Bool) -> SystemDataPartialNotice? {
        if !complete { return .timeLimit }
        guard unreadablePlaces > 0 else { return nil }
        return fullDiskAccessGranted ? .protectedBySystem(unreadablePlaces) : .unreadable(unreadablePlaces)
    }

    /// A saved report as it can still be shown: rows the person hid or kept since (the same rule as a scan), and
    /// rows whose folders are gone, are dropped. Rows without folders (snapshots, simulators, Docker) stay: their
    /// command is shown before it runs and fails harmlessly when there is nothing left to remove. Rows the
    /// Developer page removes are shown only, as a scan would show them now. An unexplained folder a scan now
    /// explains is dropped.
    public func restored(hidden: Set<String>, keptPaths: Set<String>, keptOldCopies: [String] = [],
                         pathExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                         explainedLocations: () -> [String] = SystemDataScanner.liveExplainedLocations) -> SystemDataReport {
        let explained = items.contains(where: SystemDataScanner.offersUnexplainedFolder) ? Set(explainedLocations()) : []
        let kept = items.filter { item in
            !SystemDataScanner.isHidden(item, in: hidden) && !SystemDataScanner.touches(item, keptPaths) && item.paths.allSatisfy(pathExists)
                && !SystemDataScanner.offersExplainedFolder(item, explained: explained)
        }.map {
            SystemDataDeveloperManaged.shownOnly(SystemDataInstallRoots.shownOnly($0, kind: SystemDataInstallRoots.liveKind), keptOldCopies: keptOldCopies)
        }
        return SystemDataReport(scannedAt: scannedAt, items: kept, totalBytes: totalBytes, freeBytes: freeBytes,
                                purgeableBytes: purgeableBytes, complete: complete, unreadablePlaces: unreadablePlaces)
    }

    /// The report without the rows the person hid or kept while the scan ran: a scan reads both lists once, when it
    /// starts, and takes minutes.
    public func leavingOut(hidden: Set<String>, keptPaths: Set<String>) -> SystemDataReport {
        SystemDataReport(scannedAt: scannedAt,
                         items: items.filter { !SystemDataScanner.isHidden($0, in: hidden) && !SystemDataScanner.touches($0, keptPaths) },
                         totalBytes: totalBytes, freeBytes: freeBytes, purgeableBytes: purgeableBytes, complete: complete,
                         unreadablePlaces: unreadablePlaces)
    }

    public var systemDataBytes: Int64 { items.reduce(0) { $0 + $1.sizeBytes } }
    public var safeBytes: Int64 { items.filter { $0.safety == .safe && $0.isRemovable }.reduce(0) { $0 + $1.sizeBytes } }
    /// What the rows to confirm by hand would free: removable, of known size, not Safe.
    public var reviewBytes: Int64 { items.filter { $0.safety == .review && $0.isRemovable && $0.sizeKnown }.reduce(0) { $0 + $1.sizeBytes } }
}
