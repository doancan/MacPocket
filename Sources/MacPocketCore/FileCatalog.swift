import Foundation

/// A file collected during the area-map walk. Sizes are allocated bytes (what removing it frees); the logical
/// size is only informational because APFS clones and sparse files make it differ.
public struct CatalogFile: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let path: String
    public let kind: SpaceLensKind
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let modifiedSeconds: Int64
    /// lstat identity right after the walk; removal refuses the file when it changed since.
    public let identity: FileIdentity

    public var name: String { (path as NSString).lastPathComponent }
    public var url: URL { URL(fileURLWithPath: path) }
    public var modifiedAt: Date { Date(timeIntervalSince1970: Double(modifiedSeconds)) }
}

/// The bounded file lists of one scan: the largest files and the largest files nobody touched for a while.
/// Files inside packages and cloud-only placeholders are never listed.
public struct FileCatalog: Sendable, Equatable {
    /// Largest first.
    public var large: [CatalogFile] = []
    /// Not modified for the scan's stale period, largest first.
    public var stale: [CatalogFile] = []
    /// Bytes iCloud holds for files that are not downloaded; deleting them frees nothing here.
    public var cloudOnlyBytes: Int64 = 0
    public var cloudOnlyCount = 0

    public init() {}

    public var isEmpty: Bool { large.isEmpty && stale.isEmpty }

    /// Drops files at or below any of the given paths (a removed folder takes its files with it).
    public func removing(_ paths: Set<String>) -> FileCatalog {
        guard !paths.isEmpty else { return self }
        var copy = self
        copy.large.removeAll { isCovered($0.path, by: paths) }
        copy.stale.removeAll { isCovered($0.path, by: paths) }
        return copy
    }
}

/// True when `path` is one of `ancestors` or lies below one. Selections use it so a folder and its contents are
/// never counted or removed twice.
public func isCovered(_ path: String, by ancestors: Set<String>) -> Bool {
    if ancestors.contains(path) { return true }
    var current = path
    while true {
        let parent = (current as NSString).deletingLastPathComponent
        if parent == current || parent.isEmpty { return false }
        if ancestors.contains(parent) { return true }
        current = parent
    }
}

/// Metadata of one file seen by a walker, before its identity is read.
struct CatalogCandidate: Sendable {
    let path: String
    let allocatedBytes: Int64
    let logicalBytes: Int64
    let modified: Int64

    static func isLarger(_ lhs: CatalogCandidate, _ rhs: CatalogCandidate) -> Bool {
        lhs.allocatedBytes == rhs.allocatedBytes ? lhs.path < rhs.path : lhs.allocatedBytes > rhs.allocatedBytes
    }
}

/// What one walker gathered; merged into the shared collector when the walk ends.
struct LocalCatalog: Sendable {
    private let limit: Int
    private let largeThreshold: Int64
    private let staleCutoff: Int64
    private(set) var large: [CatalogCandidate] = []
    private(set) var stale: [CatalogCandidate] = []
    private(set) var cloudOnlyBytes: Int64 = 0
    private(set) var cloudOnlyCount = 0

    init(limit: Int, largeThreshold: Int64, staleCutoff: Int64) {
        self.limit = limit
        self.largeThreshold = largeThreshold
        self.staleCutoff = staleCutoff
    }

    mutating func addCloudOnly(logicalBytes: Int64) {
        cloudOnlyBytes += logicalBytes
        cloudOnlyCount += 1
    }

    mutating func add(_ candidate: CatalogCandidate) {
        guard candidate.allocatedBytes > 0 else { return }
        if candidate.allocatedBytes >= largeThreshold { large.append(candidate) }
        if candidate.modified < staleCutoff { stale.append(candidate) }
        // Trim in batches so a huge folder never holds more than twice the limit.
        if large.count > limit * 2 { Self.trim(&large, to: limit) }
        if stale.count > limit * 2 { Self.trim(&stale, to: limit) }
    }

    /// Sorts largest first and keeps at most `limit`.
    static func trim(_ list: inout [CatalogCandidate], to limit: Int) {
        list.sort(by: CatalogCandidate.isLarger)
        if list.count > limit { list.removeLast(list.count - limit) }
    }
}

/// Collects the catalog of all parallel walkers of one scan.
final class FileCatalogCollector: @unchecked Sendable {
    let limit: Int
    let largeThreshold: Int64
    /// Files modified before this time (seconds since 1970) are stale.
    let staleCutoff: Int64
    private let lock = NSLock()
    private var large: [CatalogCandidate] = []
    private var stale: [CatalogCandidate] = []
    private var cloudOnlyBytes: Int64 = 0
    private var cloudOnlyCount = 0

    init(limit: Int, largeThreshold: Int64, staleCutoff: Int64) {
        self.limit = max(1, limit)
        self.largeThreshold = largeThreshold
        self.staleCutoff = staleCutoff
    }

    func makeLocal() -> LocalCatalog { LocalCatalog(limit: limit, largeThreshold: largeThreshold, staleCutoff: staleCutoff) }

    func merge(_ local: LocalCatalog) {
        lock.withLock {
            large += local.large
            stale += local.stale
            cloudOnlyBytes += local.cloudOnlyBytes
            cloudOnlyCount += local.cloudOnlyCount
            if large.count > limit * 2 { LocalCatalog.trim(&large, to: limit) }
            if stale.count > limit * 2 { LocalCatalog.trim(&stale, to: limit) }
        }
    }

    /// Trims to the limit and reads identities. Files that vanished or changed during the walk are dropped:
    /// their sizes would be stale and a removal request could not be validated.
    func build() -> FileCatalog {
        let (large, stale, bytes, count) = lock.withLock { (self.large, self.stale, cloudOnlyBytes, cloudOnlyCount) }
        var cache: [String: CatalogFile?] = [:]
        func resolve(_ candidates: [CatalogCandidate]) -> [CatalogFile] {
            var list = candidates
            LocalCatalog.trim(&list, to: limit)
            return list.compactMap { candidate in
                if let cached = cache[candidate.path] { return cached }
                let file = Self.file(from: candidate)
                cache[candidate.path] = file
                return file
            }
        }
        var catalog = FileCatalog()
        catalog.large = resolve(large)
        catalog.stale = resolve(stale)
        catalog.cloudOnlyBytes = bytes
        catalog.cloudOnlyCount = count
        return catalog
    }

    private static func file(from candidate: CatalogCandidate) -> CatalogFile? {
        guard let identity = lstatIdentity(candidate.path), identity.isRegularFile,
              identity.size == candidate.logicalBytes, identity.modifiedSeconds == candidate.modified else { return nil }
        let name = (candidate.path as NSString).lastPathComponent
        return CatalogFile(path: candidate.path, kind: .forFile(extension: (name as NSString).pathExtension),
                           allocatedBytes: candidate.allocatedBytes, logicalBytes: candidate.logicalBytes,
                           modifiedSeconds: candidate.modified, identity: identity)
    }
}
