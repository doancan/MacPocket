import Foundation
import MacPocketShared

public struct PowerHistoryEntry: Codable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let source: String
    public let chargePercent: Double?
    public let charging: Bool?
    public let lowPower: Bool
    public let thermalState: String
    public let event: String
}

/// Append-only JSON Lines log: one small write per sample instead of rewriting the whole history.
/// Compacted to `maximumEntries` once it grows past a slack margin. Legacy single-document files migrate.
public actor PowerHistoryStore {
    private struct LegacyDocument: Codable { var version = 1; var entries: [PowerHistoryEntry] }
    private let url: URL
    public nonisolated let maximumEntries: Int
    /// The store keeps only what the next record needs. The caller holds the history itself and appends the
    /// returned entry: a copy kept here as well made every minute's append copy the whole array, up to 20,160
    /// entries.
    private var lastEntry: PowerHistoryEntry?
    private var loaded = false
    private var linesOnDisk = 0
    public init(url: URL? = nil, maximumEntries: Int = 20_160) {
        self.url = url ?? PocketIdentity.supportDirectory.appendingPathComponent("power-history.json")
        self.maximumEntries = max(1, maximumEntries)
    }

    /// Where an unreadable history is preserved before a fresh log starts.
    public nonisolated var corruptBackupURL: URL { url.appendingPathExtension("corrupt") }

    /// Reads the whole history from disk, at most `maximumEntries`, oldest first.
    public func entries() throws -> [PowerHistoryEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { remember([]); return [] }
        let data = try Data(contentsOf: url)
        if let legacy = try? JSONDecoder().decode(LegacyDocument.self, from: data), legacy.version == 1 {
            let values = Array(legacy.entries.suffix(maximumEntries))
            try rewrite(values)
            remember(values)
            return values
        }
        let decoder = JSONDecoder()
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        // A torn final line after a crash is skipped; a file with no readable line is corrupt.
        let decoded = lines.compactMap { try? decoder.decode(PowerHistoryEntry.self, from: Data($0)) }
        if decoded.isEmpty && !lines.isEmpty {
            try? FileManager.default.removeItem(at: corruptBackupURL)
            try FileManager.default.moveItem(at: url, to: corruptBackupURL)
            linesOnDisk = 0
            remember([])
            return []
        }
        linesOnDisk = lines.count
        let values = Array(decoded.suffix(maximumEntries))
        remember(values)
        return values
    }

    /// Appends a sample (at most one per `minimumInterval`) or an event. Returns the new entry for the caller's
    /// history, or nil when a sample came too soon after the last entry.
    @discardableResult
    public func record(_ snapshot: SystemSnapshot, event: String = "sample", minimumInterval: TimeInterval = 60) throws -> PowerHistoryEntry? {
        if !loaded { _ = try entries() }
        if event == "sample", let previous = lastEntry {
            let interval = snapshot.capturedAt.timeIntervalSince(previous.date)
            if interval >= 0 && interval < minimumInterval { return nil }
        }
        let entry = PowerHistoryEntry(id: UUID(), date: snapshot.capturedAt, source: snapshot.power.source,
                                      chargePercent: snapshot.power.chargePercent, charging: snapshot.power.isCharging,
                                      lowPower: snapshot.power.lowPowerMode, thermalState: snapshot.thermalState, event: event)
        if linesOnDisk + 1 > maximumEntries + max(64, maximumEntries / 4) {
            // Compaction happens once every few thousand entries; the file is the only full copy here.
            let values = try entries() + [entry]
            try rewrite(Array(values.suffix(maximumEntries)))
        } else {
            try append(entry)
        }
        lastEntry = entry
        return entry
    }

    private func remember(_ values: [PowerHistoryEntry]) {
        lastEntry = values.last
        loaded = true
    }

    /// Deletes the history file (and any corrupt backup) and starts an empty log.
    public func clear() throws {
        for file in [url, corruptBackupURL] where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
        remember([])
        linesOnDisk = 0
    }

    private func append(_ entry: PowerHistoryEntry) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var line = try JSONEncoder().encode(entry)
        line.append(UInt8(ascii: "\n"))
        if !FileManager.default.fileExists(atPath: url.path) {
            try line.write(to: url, options: .atomic)
        } else {
            // A crash can leave a half-written last line; end it so this record starts on its own line.
            if try !endsWithNewline() { line.insert(UInt8(ascii: "\n"), at: line.startIndex) }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        }
        linesOnDisk += 1
    }

    /// True for an empty file or one whose last byte is a newline.
    private func endsWithNewline() throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        guard end > 0 else { return true }
        try handle.seek(toOffset: end - 1)
        return try handle.read(upToCount: 1)?.first == UInt8(ascii: "\n")
    }

    private func rewrite(_ values: [PowerHistoryEntry]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        var data = Data()
        for value in values {
            data.append(try encoder.encode(value))
            data.append(UInt8(ascii: "\n"))
        }
        try data.write(to: url, options: .atomic)
        linesOnDisk = values.count
    }
}
