import Foundation
import MacPocketShared

/// One tool MacPocket moved: what its setting was before, where its data went, and where it stands now. Undo
/// restores `originalValue` exactly, including its absence.
public struct DeveloperStorageEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Phase: String, Codable, Sendable {
        /// Recorded before the setting changed; resolved by reading the setting back.
        case switching
        /// The tool uses the external volume.
        case active
        /// The volume is away; the tool temporarily uses its old location.
        case fallback
        /// Someone changed the setting outside MacPocket; it is left alone from now on.
        case changedElsewhere
    }

    public let tool: DeveloperStorageTool
    /// The explicit setting before the move. Nil means it was not set, and undo removes it again.
    public let originalValue: String?
    /// Where the data was before the move (the explicit setting or the tool's default).
    public let originalLocation: String
    /// The tool's folder relative to the volume root.
    public let relativePath: String
    /// The value last written to the setting; a remount at another path writes a new one.
    public var appliedValue: String
    public var phase: Phase
    /// The data was copied to the volume (rather than switched, leaving the tool to rebuild it).
    public let dataCopied: Bool
    /// The copy's verified fingerprint at the move. The old copy may only be deleted while it still matches:
    /// anything added or changed there since would exist nowhere else.
    public var copiedFingerprint: DeveloperStorageFingerprint?
    /// The person confirmed deleting the data at `originalLocation`.
    public var oldCopyRemoved: Bool
    /// The last time the tool fell back to its old location. Data written there meanwhile exists only there,
    /// so the old copy is no longer offered for deletion.
    public var lastFallbackAt: Date?
    public let movedAt: Date
    public var updatedAt: Date

    public var id: DeveloperStorageTool { tool }

    public init(tool: DeveloperStorageTool, originalValue: String?, originalLocation: String, relativePath: String, appliedValue: String,
                phase: Phase, dataCopied: Bool, copiedFingerprint: DeveloperStorageFingerprint? = nil, oldCopyRemoved: Bool = false,
                movedAt: Date, updatedAt: Date? = nil) {
        self.tool = tool
        self.originalValue = originalValue
        self.originalLocation = originalLocation
        self.relativePath = relativePath
        self.appliedValue = appliedValue
        self.phase = phase
        self.dataCopied = dataCopied
        self.copiedFingerprint = copiedFingerprint
        self.oldCopyRemoved = oldCopyRemoved
        self.movedAt = movedAt
        self.updatedAt = updatedAt ?? movedAt
    }
}

/// Every tool moved to one volume. There is at most one record, for one volume at a time.
public struct DeveloperStorageRecord: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var volumeUUID: String
    public var volumeName: String
    public var entries: [DeveloperStorageEntry]

    public init(volumeUUID: String, volumeName: String, entries: [DeveloperStorageEntry] = []) {
        version = Self.currentVersion
        self.volumeUUID = volumeUUID
        self.volumeName = volumeName
        self.entries = entries
    }

    public var isEmpty: Bool { entries.isEmpty }

    public func entry(for tool: DeveloperStorageTool) -> DeveloperStorageEntry? { entries.first { $0.tool == tool } }

    public mutating func upsert(_ entry: DeveloperStorageEntry) {
        if let index = entries.firstIndex(where: { $0.tool == entry.tool }) { entries[index] = entry } else { entries.append(entry) }
    }

    public mutating func remove(_ tool: DeveloperStorageTool) { entries.removeAll { $0.tool == tool } }

    /// The old locations this record still manages: the tool was moved and its old copy was not deleted. Only
    /// the Storage Location page removes them (ADR 0016): undo points the tool back at a kept copy, and after a
    /// fallback the copy may hold data that exists nowhere else. A setting changed outside MacPocket is no longer
    /// managed, so its old location is an ordinary folder again.
    public var keptOldCopies: [String] {
        entries.filter { entry in
            // A fallback, now or since the move, may have written data there that exists nowhere else, whether
            // or not the copy from before the move was deleted.
            entry.phase != .changedElsewhere && (!entry.oldCopyRemoved || entry.phase == .fallback || entry.lastFallbackAt != nil)
        }.map(\.originalLocation)
    }
}

public enum DeveloperStorageRecordError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case newerVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail): String(localized: "Geliştirici depolama kaydı okunamadı: \(detail)")
        case .newerVersion: String(localized: "Geliştirici depolama kaydı MacPocket'in daha yeni bir sürümüyle yazılmış.")
        }
    }
}

/// Keeps the record in Application Support. A record that cannot be read is an error, never an empty record:
/// treating it as empty would forget old values that undo needs.
public struct DeveloperStorageRecordStore: Sendable {
    public static let fileName = "developer-storage.json"

    public let url: URL

    public init(url: URL = DeveloperStorageRecordStore.defaultURL) { self.url = url }

    public static var defaultURL: URL {
        PocketIdentity.supportDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    /// The other build's record (release ↔ development); both write the same global settings.
    public static var otherBuildURL: URL {
        URL.applicationSupportDirectory
            .appending(path: PocketIdentity.folderName(development: !PocketIdentity.isDevelopment), directoryHint: .isDirectory)
            .appending(path: fileName, directoryHint: .notDirectory)
    }

    public func load() throws -> DeveloperStorageRecord? {
        let data: Data
        do { data = try Data(contentsOf: url) } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch { throw DeveloperStorageRecordError.unreadable(error.localizedDescription) }
        let record: DeveloperStorageRecord
        do { record = try Self.decoder.decode(DeveloperStorageRecord.self, from: data) } catch {
            throw DeveloperStorageRecordError.unreadable(error.localizedDescription)
        }
        guard record.version <= DeveloperStorageRecord.currentVersion else { throw DeveloperStorageRecordError.newerVersion(record.version) }
        return record
    }

    /// The old copies both builds' records keep, as canonical paths where they exist, so they compare with Disk
    /// Temizleyici's rows.
    public static let liveKeptOldCopies: @Sendable () -> [String] = {
        let context = DeveloperStorageContext(home: FileManager.default.homeDirectoryForCurrentUser.path,
                                              environment: ProcessInfo.processInfo.environment)
        return keptOldCopies(in: [defaultURL, otherBuildURL].map { url in Result { try DeveloperStorageRecordStore(url: url).load() } },
                             context: context)
    }

    /// A record that exists but cannot be read keeps every location a tool can be moved from: without it nobody
    /// can tell which of them holds an old copy, and the Storage Location page reports the error.
    static func keptOldCopies(in readings: [Result<DeveloperStorageRecord?, any Error>], context: DeveloperStorageContext) -> [String] {
        readings.flatMap { reading -> [String] in
            switch reading {
            case .success(let record): record?.keptOldCopies ?? []
            case .failure: DeveloperStorageTool.allCases.filter { $0.setting != .guided }.map { $0.defaultLocation(context) }
            }
        }.map { existingCanonicalPath(URL(fileURLWithPath: $0)) ?? $0 }
    }

    /// Writes atomically; an empty record removes the file.
    public func save(_ record: DeveloperStorageRecord?) throws {
        guard let record, !record.isEmpty else {
            do { try FileManager.default.removeItem(at: url) } catch let error as CocoaError where error.code == .fileNoSuchFile {}
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(record).write(to: url, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
