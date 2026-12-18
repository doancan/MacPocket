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
    private var cached: [StressRecord]?

    public init(url: URL? = nil) {
        self.url = url ?? PocketIdentity.supportDirectory.appending(path: "stress-history.json")
    }

    /// A file that can't be read throws, and `add` refuses to write over it, so a damaged history is never lost.
    public func records() throws -> [StressRecord] {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: url.path) else { cached = []; return [] }
        let values = try Self.decoder.decode([StressRecord].self, from: Data(contentsOf: url))
        cached = values
        return values
    }

    @discardableResult
    public func add(_ record: StressRecord) throws -> [StressRecord] {
        let values = Array(([record] + (try records())).prefix(Self.limit))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(values).write(to: url, options: .atomic)
        cached = values
        return values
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
