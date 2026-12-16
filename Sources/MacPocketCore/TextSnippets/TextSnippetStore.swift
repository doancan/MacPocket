import Foundation
import MacPocketShared

public enum TextSnippetStoreError: Error, LocalizedError, Equatable, Sendable {
    case tooLarge
    case unreadable
    case unsupportedVersion(Int)
    case tooManySnippets

    public var isNewerVersion: Bool {
        if case .unsupportedVersion(let version) = self { return version > TextSnippetStore.version }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .tooLarge: String(localized: "Dosya metin kısayolları için fazla büyük.")
        case .unreadable: String(localized: "Dosya okunamadı ya da metin kısayolu dosyası değil.")
        case .unsupportedVersion(let version): String(localized: "Bu dosya MacPocket’in daha yeni bir sürümünden (biçim \(version)).")
        case .tooManySnippets: String(localized: "Dosyada en fazla \(TextSnippetValidation.maximumSnippetCount) metin kısayolu olabilir.")
        }
    }
}

/// The snippet file in the support folder, also the import and export format: `{"version": 1, "snippets": [...]}`.
/// Written atomically. A file that cannot be read is never replaced by an empty one: the caller moves it aside first.
public struct TextSnippetStore: Sendable {
    public static let fileName = "text-snippets.json"
    public static let version = 1
    /// Room for a full library at the validation limits (every snippet at the longest expansion, in characters of up
    /// to two UTF-8 bytes, which covers Turkish), so a wrong file is refused before it is parsed. Saving refuses
    /// anything larger, so a saved library always loads back.
    public static let maximumFileBytes = TextSnippetValidation.maximumSnippetCount
        * (TextSnippetValidation.maximumExpansionLength * 2 + maximumSnippetOverheadBytes)
    /// JSON keys, id, dates, trigger, title and per-app exclusions of one snippet.
    static let maximumSnippetOverheadBytes = 4 * 1024

    public let url: URL

    public init(url: URL = TextSnippetStore.defaultURL) { self.url = url }

    public static var defaultURL: URL {
        PocketIdentity.supportDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    private struct Document: Codable {
        var version: Int
        var snippets: [TextSnippet]
    }

    /// The stored snippets; an empty library when there is no file yet.
    public func load() throws -> [TextSnippet] {
        let data: Data
        do { data = try Data(contentsOf: url) } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        return try Self.decode(data)
    }

    public func save(_ snippets: [TextSnippet]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encode(snippets).write(to: url, options: .atomic)
    }

    /// Renames an unreadable file to `text-snippets.unreadable-<time>.json` next to it, so saving starts a new one
    /// without losing what was there. Returns the new location.
    @discardableResult
    public func moveAside(now: Date = Date()) throws -> URL {
        let stamp = Int(now.timeIntervalSince1970)
        let target = url.deletingLastPathComponent().appending(path: "text-snippets.unreadable-\(stamp).json", directoryHint: .notDirectory)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// The file's bytes. Throws for what `decode` would refuse, so neither a save nor an export writes a file that
    /// cannot be read back.
    public static func encode(_ snippets: [TextSnippet]) throws -> Data {
        guard snippets.count <= TextSnippetValidation.maximumSnippetCount else { throw TextSnippetStoreError.tooManySnippets }
        let data = try encoder.encode(Document(version: version, snippets: snippets))
        guard data.count <= maximumFileBytes else { throw TextSnippetStoreError.tooLarge }
        return data
    }

    public static func decode(_ data: Data) throws -> [TextSnippet] {
        guard data.count <= maximumFileBytes else { throw TextSnippetStoreError.tooLarge }
        // The version is read first, so a newer file is reported as newer instead of unreadable.
        struct Versioned: Decodable { var version: Int }
        guard let versioned = try? decoder.decode(Versioned.self, from: data) else { throw TextSnippetStoreError.unreadable }
        guard versioned.version >= 1 && versioned.version <= version else {
            throw TextSnippetStoreError.unsupportedVersion(versioned.version)
        }
        guard let document = try? decoder.decode(Document.self, from: data) else { throw TextSnippetStoreError.unreadable }
        guard document.snippets.count <= TextSnippetValidation.maximumSnippetCount else { throw TextSnippetStoreError.tooManySnippets }
        return document.snippets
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

/// Adding imported snippets to a library.
public enum TextSnippetImport {
    public struct Result: Equatable, Sendable {
        public let library: [TextSnippet]
        public let added: Int
        /// Snippets whose trigger the library already has; the library's own is kept.
        public let existing: Int
        /// Snippets left out because the library reached `TextSnippetValidation.maximumSnippetCount`.
        public let overLimit: Int
    }

    /// Appends the imported snippets whose trigger is new, with fresh ids and no usage, up to the library limit.
    /// Imported snippets that conflict in other ways arrive with their issues shown and do not expand until fixed.
    public static func merge(_ imported: [TextSnippet], into library: [TextSnippet]) -> Result {
        var result = library
        var triggers = Set(library.map(\.trigger))
        var added = 0
        var existing = 0
        var overLimit = 0
        for snippet in imported {
            guard triggers.insert(snippet.trigger).inserted else { existing += 1; continue }
            guard result.count < TextSnippetValidation.maximumSnippetCount else { overLimit += 1; continue }
            result.append(TextSnippet(trigger: snippet.trigger, expansion: snippet.expansion, title: snippet.title,
                                      isEnabled: snippet.isEnabled, excludedApps: snippet.excludedApps))
            added += 1
        }
        return Result(library: result, added: added, existing: existing, overLimit: overLimit)
    }
}
