import Foundation
import MacPocketShared

public struct SystemDataScanRecord: Codable, Sendable, Equatable {
    public let date: Date
    /// Item id → bytes at that scan.
    public let itemBytes: [String: Int64]
    /// Group raw value → bytes at that scan.
    public let groupBytes: [String: Int64]

    public init(date: Date, itemBytes: [String: Int64], groupBytes: [String: Int64]) {
        self.date = date
        self.itemBytes = itemBytes
        self.groupBytes = groupBytes
    }

    public init(report: SystemDataReport) {
        var groups: [String: Int64] = [:]
        for item in report.items { groups[item.group.rawValue, default: 0] += item.sizeBytes }
        self.init(date: report.scannedAt, itemBytes: Dictionary(report.items.map { ($0.id, $0.sizeBytes) }, uniquingKeysWith: +),
                  groupBytes: groups)
    }
}

/// One removal attempt: what went, or what was skipped or failed and why.
public struct SystemDataDeletionRecord: Codable, Sendable, Equatable {
    public let date: Date
    public let itemID: String
    public let title: String
    /// What was freed; zero unless removed.
    public let bytes: Int64
    public let paths: [String]
    public let status: SystemDataRemovalOutcome.Status
    /// Why it was skipped or failed.
    public let reason: String?
    /// Removed into the Trash: `bytes` is what left the item, and the disk gets it back when the Trash is emptied.
    public let movedToTrash: Bool

    public init(date: Date, itemID: String, title: String, bytes: Int64, paths: [String],
                status: SystemDataRemovalOutcome.Status = .removed, reason: String? = nil, movedToTrash: Bool = false) {
        self.date = date
        self.itemID = itemID
        self.title = title
        self.bytes = bytes
        self.paths = paths
        self.status = status
        self.reason = reason
        self.movedToTrash = movedToTrash
    }

    public init(outcome: SystemDataRemovalOutcome, item: SystemDataItem, date: Date, mode: RemovalMode = .deletePermanently) {
        self.init(date: date, itemID: item.id, title: item.title, bytes: outcome.sizeBytes, paths: item.paths,
                  status: outcome.status, reason: outcome.error, movedToTrash: outcome.succeeded && SystemDataRemover.movesToTrash(item, chosen: mode))
    }

    private enum CodingKeys: String, CodingKey { case date, itemID, title, bytes, paths, status, reason, movedToTrash }

    /// Records saved before attempts were kept hold only removals.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(date: try container.decode(Date.self, forKey: .date), itemID: try container.decode(String.self, forKey: .itemID),
                  title: try container.decode(String.self, forKey: .title), bytes: try container.decode(Int64.self, forKey: .bytes),
                  paths: try container.decode([String].self, forKey: .paths),
                  status: try container.decodeIfPresent(SystemDataRemovalOutcome.Status.self, forKey: .status) ?? .removed,
                  reason: try container.decodeIfPresent(String.self, forKey: .reason),
                  movedToTrash: try container.decodeIfPresent(Bool.self, forKey: .movedToTrash) ?? false)
    }
}

extension SystemDataDeletionRecord: Identifiable {
    /// One removal run stamps all its records with the same date and records each item once, so the date and the
    /// item tell records apart. Derived rather than stored, so saved history decodes unchanged.
    public struct ID: Hashable, Sendable {
        public let date: Date
        public let itemID: String
    }

    public var id: ID { ID(date: date, itemID: itemID) }
}

/// A category that grew well past its recent size.
public struct SystemDataGrowthAlert: Sendable, Equatable {
    public let group: SystemDataGroup
    public let currentBytes: Int64
    public let medianBytes: Int64
    public var growthBytes: Int64 { currentBytes - medianBytes }
}

/// An item that was deleted and is large again.
public struct SystemDataReturnedItem: Sendable, Equatable {
    public let itemID: String
    public let title: String
    public let deletedBytes: Int64
    public let currentBytes: Int64
    public let deletedAt: Date
}

public struct SystemDataHistory: Codable, Sendable, Equatable {
    /// Six months of scans is what the history view can use; older records only cost disk.
    public static let retentionDays = 183
    public static let maximumScans = 400
    public static let maximumDeletions = 2_000
    public static let growthWindow = 14
    public static let growthRatio = 1.5
    public static let growthMinimumBytes: Int64 = 2_000_000_000

    public private(set) var scans: [SystemDataScanRecord] = []
    public private(set) var deletions: [SystemDataDeletionRecord] = []
    /// Per group: the size at which a growth alert last fired, so the same growth does not speak twice.
    public private(set) var lastAlertBytes: [String: Int64] = [:]

    public init() {}

    public mutating func record(_ report: SystemDataReport) {
        scans.append(SystemDataScanRecord(report: report))
        scans.sort { $0.date < $1.date }
        prune(now: report.scannedAt)
    }

    public mutating func recordDeletion(_ record: SystemDataDeletionRecord) {
        deletions.append(record)
        prune(now: record.date)
    }

    public mutating func markAlerted(_ alert: SystemDataGrowthAlert) {
        lastAlertBytes[alert.group.rawValue] = alert.currentBytes
    }

    private mutating func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-Double(Self.retentionDays) * 86_400)
        scans.removeAll { $0.date < cutoff }
        deletions.removeAll { $0.date < cutoff }
        if scans.count > Self.maximumScans { scans.removeFirst(scans.count - Self.maximumScans) }
        if deletions.count > Self.maximumDeletions { deletions.removeFirst(deletions.count - Self.maximumDeletions) }
    }

    // MARK: Analysis

    /// Sizes of one item over the last scans, oldest first; scans that did not know the item are skipped.
    public func trend(forItem id: String, limit: Int = 12) -> [Int64] {
        Array(scans.compactMap { $0.itemBytes[id] }.suffix(max(0, limit)))
    }

    /// Change of one item against the newest scan taken at least `days` days before `now`; nil without such a
    /// scan.
    public func change(forItem id: String, currentBytes: Int64, overDays days: Int, now: Date = Date()) -> Int64? {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        guard let earlier = scans.last(where: { $0.date <= cutoff }), let before = earlier.itemBytes[id] else { return nil }
        return currentBytes - before
    }

    /// Change of the whole of System Data over `days` days.
    public func totalChange(currentBytes: Int64, overDays days: Int, now: Date = Date()) -> Int64? {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        guard let earlier = scans.last(where: { $0.date <= cutoff }) else { return nil }
        return currentBytes - earlier.groupBytes.values.reduce(0, +)
    }

    /// Groups at least 50% and 2 GB above their median over the last 14 scans before the newest one. A group
    /// that already alerted stays quiet until it is another 2 GB larger.
    public func growthAlerts() -> [SystemDataGrowthAlert] {
        guard let latest = scans.last else { return [] }
        let previous = Array(scans.dropLast().suffix(Self.growthWindow))
        guard previous.count >= 3 else { return [] }
        return SystemDataGroup.allCases.compactMap { group in
            let key = group.rawValue
            guard let current = latest.groupBytes[key] else { return nil }
            let median = Self.median(previous.map { $0.groupBytes[key] ?? 0 })
            let grew = current - median
            guard grew >= Self.growthMinimumBytes, Double(current) >= Double(median) * Self.growthRatio else { return nil }
            if let last = lastAlertBytes[key], current < last + Self.growthMinimumBytes { return nil }
            return SystemDataGrowthAlert(group: group, currentBytes: current, medianBytes: median)
        }.sorted { $0.growthBytes > $1.growthBytes }
    }

    /// Items inside a group, ordered by how much they grew over their own median, for the history view.
    public func growthDrivers(in group: SystemDataGroup, items: [SystemDataItem]) -> [(item: SystemDataItem, usualBytes: Int64?)] {
        let previous = Array(scans.dropLast().suffix(Self.growthWindow))
        return items.filter { $0.group == group }.map { item -> (SystemDataItem, Int64?) in
            let sizes = previous.compactMap { $0.itemBytes[item.id] }
            return (item, sizes.isEmpty ? nil : Self.median(sizes))
        }.sorted { ($0.0.sizeBytes - ($0.1 ?? 0)) > ($1.0.sizeBytes - ($1.1 ?? 0)) }
    }

    /// Deleted items that have regrown to at least half their deleted size and 500 MB, newest deletion per
    /// item.
    public func returnedItems(current: [SystemDataItem], now: Date = Date()) -> [SystemDataReturnedItem] {
        let sizes = Dictionary(current.map { ($0.id, $0.sizeBytes) }, uniquingKeysWith: max)
        var latest: [String: SystemDataDeletionRecord] = [:]
        for deletion in deletions where deletion.date <= now && deletion.status == .removed && !deletion.movedToTrash && deletion.bytes > 0 { latest[deletion.itemID] = deletion }
        return latest.values.compactMap { deletion -> SystemDataReturnedItem? in
            guard let size = sizes[deletion.itemID], size >= 500_000_000, size * 2 >= deletion.bytes else { return nil }
            return SystemDataReturnedItem(itemID: deletion.itemID, title: deletion.title, deletedBytes: deletion.bytes,
                                          currentBytes: size, deletedAt: deletion.date)
        }.sorted { $0.currentBytes > $1.currentBytes }
    }

    static func median(_ values: [Int64]) -> Int64 {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}

/// The history file exists but cannot be read (damaged, or written by a newer version). Nothing is written over
/// it, or the records it holds would be lost.
public enum SystemDataHistoryError: Error, LocalizedError, Equatable {
    case unreadable(path: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path, let reason):
            String(localized: "Sistem Verisi geçmişi okunamadı (\(reason)). İçindeki kayıtlar kaybolmasın diye yeni kayıt eklenmiyor; baştan başlamak için “Neyin değiştiğini hatırla” seçeneğini kapatıp açın: \(path)")
        }
    }
}

/// The history file, and next to it the last finished report so the page can show results without scanning
/// again. A missing or damaged file reads as an empty history (or no report); the app must never fail to open
/// because of it, and both hold only sizes and paths the window already showed. A damaged history is never
/// written over: a change to it throws ``SystemDataHistoryError/unreadable(path:reason:)`` instead.
///
/// The page, the automatic scan and Shortcuts each hold their own store on the same file, so a store keeps no
/// copy in memory: every read goes to the file, and every change reads, changes and writes it under one lock
/// shared by all stores, so no store writes back an older history over what another one wrote or erased.
public actor SystemDataHistoryStore {
    private let url: URL
    private let reportURL: URL
    private static let fileLock = NSLock()

    /// - Parameter url: the history file; the last report is kept beside it, named after it.
    public init(url: URL = SystemDataHistoryStore.defaultURL) {
        self.url = url
        reportURL = url.deletingLastPathComponent()
            .appending(path: url.deletingPathExtension().lastPathComponent + "-last-report.json", directoryHint: .notDirectory)
    }

    public static var defaultURL: URL {
        PocketIdentity.supportDirectory.appending(path: "system-data-history.json", directoryHint: .notDirectory)
    }

    public func load() -> SystemDataHistory {
        Self.fileLock.withLock { (try? readHistory()) ?? SystemDataHistory() }
    }

    public func update(_ change: @Sendable (inout SystemDataHistory) -> Void) throws -> SystemDataHistory {
        try Self.fileLock.withLock {
            var current = try readHistory()
            change(&current)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(current).write(to: url, options: .atomic)
            return current
        }
    }

    /// Switching "remember what changed" off removes both files.
    public func erase() throws {
        try Self.fileLock.withLock {
            for file in [url, reportURL] where FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Only a missing file is an empty history; any other failure stops a change before it writes.
    private func readHistory() throws -> SystemDataHistory {
        let data: Data
        do { data = try Data(contentsOf: url) } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return SystemDataHistory()
        } catch {
            throw SystemDataHistoryError.unreadable(path: url.path, reason: error.localizedDescription)
        }
        do { return try Self.decoder.decode(SystemDataHistory.self, from: data) } catch {
            throw SystemDataHistoryError.unreadable(path: url.path, reason: error.localizedDescription)
        }
    }

    /// The saved report with the catalog revision it was made with.
    private struct SavedReport: Codable {
        let catalogRevision: String
        let report: SystemDataReport
    }

    /// Nil when there is none, or when another catalog (an older or newer MacPocket) wrote it: safety levels
    /// and owning apps change between versions, and a row must never be offered under old rules.
    public func loadLastReport() -> SystemDataReport? {
        Self.fileLock.withLock { readLastReport() }
    }

    public func saveLastReport(_ report: SystemDataReport) throws {
        try Self.fileLock.withLock {
            try FileManager.default.createDirectory(at: reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(SavedReport(catalogRevision: SystemDataCatalog.revision, report: report)).write(to: reportURL, options: .atomic)
        }
    }

    private func readLastReport() -> SystemDataReport? {
        guard let data = try? Data(contentsOf: reportURL), let saved = try? Self.decoder.decode(SavedReport.self, from: data),
              saved.catalogRevision == SystemDataCatalog.revision else { return nil }
        return saved.report
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
