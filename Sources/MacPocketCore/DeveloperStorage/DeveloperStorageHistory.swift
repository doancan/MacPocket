import Foundation
import MacPocketShared

/// What happened to one tool in one operation: moved, skipped with a reason, or failed with a reason.
public struct DeveloperStorageEvent: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable {
        case move, undo, removeOldCopy, fallback, reapply
    }

    public enum Outcome: Codable, Equatable, Sendable {
        case done
        case skipped(String)
        case failed(String)
    }

    public let date: Date
    public let tool: DeveloperStorageTool
    public let action: Action
    public let outcome: Outcome

    public init(date: Date, tool: DeveloperStorageTool, action: Action, outcome: Outcome) {
        self.date = date
        self.tool = tool
        self.action = action
        self.outcome = outcome
    }
}

extension Array where Element == DeveloperStorageEvent {
    /// The failure reason of each tool that failed.
    public var failures: [DeveloperStorageTool: String] {
        reduce(into: [:]) { result, event in
            if case .failed(let reason) = event.outcome { result[event.tool] = reason }
        }
    }
}

/// The latest results kept next to the record, newest last, so a failure can be read after the page closed.
public struct DeveloperStorageHistoryStore: Sendable {
    public static let fileName = "developer-storage-history.json"
    public static let limit = 200

    public let url: URL

    public init(url: URL = DeveloperStorageHistoryStore.defaultURL) { self.url = url }

    public static var defaultURL: URL {
        PocketIdentity.supportDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    public func load() throws -> [DeveloperStorageEvent] {
        let data: Data
        do { data = try Data(contentsOf: url) } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        return try Self.decoder.decode([DeveloperStorageEvent].self, from: data)
    }

    /// A damaged history is started again rather than blocking the record it describes.
    public func append(_ events: [DeveloperStorageEvent]) throws {
        guard !events.isEmpty else { return }
        let kept = ((try? load()) ?? []) + events
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(Array(kept.suffix(Self.limit))).write(to: url, options: .atomic)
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
