import Foundation
import MacPocketShared

/// What a finished stress run is remembered by: how it ended, what ran, the stability figures, memory errors and
/// the hottest reading. The per-second samples are not kept.
public struct StressRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public let seconds: Double
    public let reason: StressStopReason
    public let cpu: Bool
    public let gpu: Bool
    public let memory: Bool
    public let cpuStability: Double?
    public let gpuStability: Double?
    public let memoryStability: Double?
    public let memoryErrors: Int
    public let peakCelsius: Double?

    public init(id: UUID = UUID(), date: Date, summary: StressSummary, plan: StressTestPlan, peakCelsius: Double?) {
        self.id = id
        self.date = date
        seconds = summary.samples.last?.elapsed ?? 0
        reason = summary.reason
        cpu = plan.cpu
        gpu = plan.gpu
        memory = plan.memory
        cpuStability = summary.cpuStability
        gpuStability = summary.gpuStability
        memoryStability = summary.memoryStability
        memoryErrors = summary.memoryErrors
        self.peakCelsius = peakCelsius
    }

    /// The lowest stability among the workloads that ran.
    public var lowestStability: Double? {
        [(cpu, cpuStability), (gpu, gpuStability), (memory, memoryStability)].compactMap { used, value in used ? value : nil }.min()
    }
}

/// The last `limit` stress runs, newest first, in one JSON file next to the benchmark history.
public actor StressHistoryStore {
    public static let limit = 10
    private let url: URL
    private let now: @Sendable () -> Date
    private var cached: [StressRecord]?
    /// Where the last unreadable file was moved, until the page has said so.
    private var recoveredBackup: URL?
    /// Entries this version can't decode (a stop reason added by a newer version), kept as raw JSON and written back
    /// so they survive until a version that reads them.
    private var unreadable: [Any] = []
    /// Each decoded entry as it was read, written back unchanged so fields a newer version added are kept.
    private var originals: [UUID: [String: Any]] = [:]

    public init(url: URL? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.url = url ?? PocketIdentity.supportDirectory.appending(path: "stress-history.json")
        self.now = now
    }

    /// The copy of an unreadable history moved aside since the last call, if any; reported once.
    public func takeRecoveredBackup() -> URL? {
        defer { recoveredBackup = nil }
        return recoveredBackup
    }

    /// Only a file that isn't a JSON list at all is treated as corrupt: moved aside under its own name, reported
    /// through `takeRecoveredBackup()`, and the history restarts. A file that can't be opened still throws.
    public func records() throws -> [StressRecord] {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: url.path) else { cached = []; return [] }
        let data = try Data(contentsOf: url)
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            let backup = backupURL()
            try FileManager.default.moveItem(at: url, to: backup)
            recoveredBackup = backup
            cached = []
            return []
        }
        var decoded: [StressRecord] = []
        unreadable = []
        originals = [:]
        for entry in entries {
            if let object = entry as? [String: Any], let entryData = try? JSONSerialization.data(withJSONObject: object),
               let record = try? Self.decoder.decode(StressRecord.self, from: entryData) {
                decoded.append(record)
                originals[record.id] = object
            } else {
                unreadable.append(entry)
            }
        }
        cached = decoded
        return decoded
    }

    @discardableResult
    public func add(_ record: StressRecord) throws -> [StressRecord] {
        let values = [record] + (try records())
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
        try JSONSerialization.data(withJSONObject: kept, options: [.sortedKeys]).write(to: url, options: .atomic)
        let keptIDs = Set(kept.compactMap { ($0 as? [String: Any])?["id"] as? String })
        unreadable = unreadable.filter { entry in ((entry as? [String: Any])?["id"] as? String).map(keptIDs.contains) ?? true }
        originals = originals.filter { id, _ in keptIDs.contains(id.uuidString) }
        let remaining = values.filter { keptIDs.contains($0.id.uuidString) }
        cached = remaining
        return remaining
    }

    /// A name of its own for each unreadable file, next to the history, so a later one never replaces it.
    private func backupURL() -> URL {
        let stamp = now().formatted(.iso8601.year().month().day().dateSeparator(.omitted)
            .time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let base = url.deletingPathExtension().lastPathComponent + "-unreadable-" + stamp
        var candidate = url.deletingLastPathComponent().appending(path: base + ".json")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appending(path: base + "-\(counter).json")
            counter += 1
        }
        return candidate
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
