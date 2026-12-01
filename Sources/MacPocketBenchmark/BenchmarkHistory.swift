import MacPocketCore
import Foundation
import MacPocketShared

/// Past results, newest first, in one JSON file in Application Support.
public actor BenchmarkHistoryStore {
    public static let limit = 100
    private let url: URL
    private var cached: [BenchmarkResult]?

    public init(url: URL? = nil) {
        self.url = url ?? PocketIdentity.supportDirectory.appending(path: "benchmark-history.json")
    }

    /// Where an unreadable history is kept before a fresh one starts, so a bad file never loses data silently.
    public nonisolated var corruptBackupURL: URL { url.appendingPathExtension("corrupt") }

    /// Entries this version can't decode (say, written by a newer version with a test this one doesn't know),
    /// kept as raw JSON and written back unchanged so they survive until a version that reads them.
    private var unreadable: [Any] = []
    /// Each decoded entry as it was read. Results never change once saved, so writing the original back keeps
    /// fields a newer version added that this version's types would drop.
    private var originals: [UUID: [String: Any]] = [:]

    /// Only a file that isn't a JSON list at all is treated as corrupt (moved aside, history restarts).
    public func results() throws -> [BenchmarkResult] {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: url.path) else { cached = []; return [] }
        let data = try Data(contentsOf: url)
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            try? FileManager.default.removeItem(at: corruptBackupURL)
            try FileManager.default.moveItem(at: url, to: corruptBackupURL)
            cached = []
            return []
        }
        var decoded: [BenchmarkResult] = []
        unreadable = []
        originals = [:]
        for entry in entries {
            if let object = entry as? [String: Any], let entryData = try? JSONSerialization.data(withJSONObject: object),
               let result = try? Self.decoder.decode(BenchmarkResult.self, from: entryData) {
                decoded.append(result)
                originals[result.id] = object
            } else {
                unreadable.append(entry)
            }
        }
        cached = decoded
        return decoded
    }

    @discardableResult
    public func add(_ result: BenchmarkResult) throws -> [BenchmarkResult] {
        var values = try results()
        values.insert(result, at: 0)
        try write(values)
        return cached ?? values
    }

    @discardableResult
    public func remove(_ id: BenchmarkResult.ID) throws -> [BenchmarkResult] {
        let values = try results().filter { $0.id != id }
        try write(values)
        return values
    }

    /// Removes everything, including entries this version couldn't read.
    public func clear() throws {
        unreadable = []
        originals = [:]
        try write([])
    }

    /// Writes readable and unreadable entries together, newest first by date, keeping at most `limit`.
    private func write(_ values: [BenchmarkResult]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var readable: [Any] = []
        for value in values {
            if let original = originals[value.id] {
                readable.append(original)
            } else if let encoded = try JSONSerialization.jsonObject(with: Self.encoder.encode(value)) as? [String: Any] {
                readable.append(encoded)
                originals[value.id] = encoded
            }
        }
        // ISO 8601 dates in UTC sort as text; an entry without one counts as oldest. The sort is stable.
        let date = { (entry: Any) in (entry as? [String: Any])?["date"] as? String ?? "" }
        let kept = (readable + unreadable).enumerated()
            .sorted { date($0.element) != date($1.element) ? date($0.element) > date($1.element) : $0.offset < $1.offset }
            .prefix(Self.limit).map(\.element)
        let keptIDs = Set(kept.compactMap { ($0 as? [String: Any])?["id"] as? String })
        try JSONSerialization.data(withJSONObject: kept, options: [.sortedKeys]).write(to: url, options: .atomic)
        unreadable = unreadable.filter { entry in ((entry as? [String: Any])?["id"] as? String).map(keptIDs.contains) ?? true }
        let remaining = values.filter { keptIDs.contains($0.id.uuidString) }
        originals = originals.filter { id, _ in keptIDs.contains(id.uuidString) }
        cached = remaining
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

extension BenchmarkResult {
    /// The whole result as pretty-printed JSON, for saving or attaching to a report.
    public func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
