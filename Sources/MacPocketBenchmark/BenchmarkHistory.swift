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
        for entry in entries {
            if let entryData = try? JSONSerialization.data(withJSONObject: entry),
               let result = try? Self.decoder.decode(BenchmarkResult.self, from: entryData) {
                decoded.append(result)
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
        if values.count > Self.limit { values.removeLast(values.count - Self.limit) }
        try write(values)
        return values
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
        try write([])
    }

    private func write(_ values: [BenchmarkResult]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var entries = try JSONSerialization.jsonObject(with: Self.encoder.encode(values)) as? [Any] ?? []
        entries += unreadable
        try JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys]).write(to: url, options: .atomic)
        cached = values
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
