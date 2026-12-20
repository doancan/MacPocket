import CryptoKit
import Darwin
import Foundation

/// Files with identical content. `files[0]` is the one kept by default: one outside cache and temporary
/// folders when there is one, then the oldest, and among equally old files the one with the shortest path.
public struct DuplicateGroup: Identifiable, Sendable, Equatable {
    /// SHA-256 of the content.
    public let id: String
    public let files: [CatalogFile]

    /// Allocated bytes freed by removing every copy but one.
    public var reclaimableBytes: Int64 { files.dropFirst().reduce(0) { $0 + $1.allocatedBytes } }
    public var defaultKeeper: CatalogFile { files[0] }

    init(id: String, files: [CatalogFile]) {
        self.id = id
        self.files = files.sorted(by: Self.keepsFirst)
    }

    /// The group without files at or below the given paths; nil once fewer than two copies are left.
    public func removing(_ paths: Set<String>) -> DuplicateGroup? {
        let remaining = files.filter { !isCovered($0.path, by: paths) }
        return remaining.count >= 2 ? DuplicateGroup(id: id, files: remaining) : nil
    }

    /// A copy outside `removed` that is still the file the scan hashed (same file, size and modification time);
    /// nil when every such copy changed or is gone since, so removing the others could lose the content.
    public func intactCopy(outside removed: Set<String>) -> CatalogFile? {
        files.first { !isCovered($0.path, by: removed) && (try? FileIdentity.read($0.url)) == $0.identity }
    }

    static func keepsFirst(_ lhs: CatalogFile, _ rhs: CatalogFile) -> Bool {
        let lhsRisk = DuplicateFinder.disposalRisk(lhs.path), rhsRisk = DuplicateFinder.disposalRisk(rhs.path)
        if lhsRisk != rhsRisk { return lhsRisk < rhsRisk }
        if lhs.modifiedSeconds != rhs.modifiedSeconds { return lhs.modifiedSeconds < rhs.modifiedSeconds }
        if lhs.path.count != rhs.path.count { return lhs.path.count < rhs.path.count }
        return lhs.path < rhs.path
    }
}

public struct DuplicateProgress: Sendable, Equatable {
    public let completedBytes: Int64
    public let totalBytes: Int64

    public init(completedBytes: Int64, totalBytes: Int64) {
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }
}

/// Finds duplicates among catalog files: group by size, then by the hash of the first 64 KB, and only then
/// by a full SHA-256, so most files are never read completely. Cloud-only files are not in the catalog and
/// are never read.
public struct DuplicateFinder: Sendable {
    public static let prefixBytes = 65_536
    private static let chunkBytes = 1_048_576

    private let concurrency: Int

    public init(concurrency: Int = 4) { self.concurrency = max(1, concurrency) }

    /// `progress` is called from the hashing threads, one call at a time and in order; keep it quick.
    public func groups(in files: [CatalogFile], progress: @escaping @Sendable (DuplicateProgress) -> Void = { _ in }) async throws -> [DuplicateGroup] {
        // The hashing blocks on disk reads, so it runs on GCD threads; cancellation reaches them through a flag.
        let cancel = OneWayFlag()
        return try await withTaskCancellationHandler {
            try await compare(files, progress: progress, cancel: cancel)
        } onCancel: { cancel.set() }
    }

    /// Folders whose files belong to a tool (version control, dependencies, build output). Identical files in
    /// them are expected, and deleting one "copy" breaks the project.
    static let internalFolderNames: Set<String> = [".git", "node_modules", "Pods", ".venv", "venv", ".build", "DerivedData", "Carthage"]

    static func isInsideDeveloperInternals(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        if components.contains(where: { internalFolderNames.contains(String($0)) }) { return true }
        // Bundler installs gems into `vendor/bundle`; a folder merely named `vendor` is an ordinary folder.
        return zip(components, components.dropFirst()).contains { $0 == "vendor" && $1 == "bundle" }
    }

    /// A Trash folder (the home folder's, a volume's, iCloud Drive's). What sits there is on its way out, so it
    /// is never offered as a copy to keep or to delete.
    static func isInTrash(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// How likely a file's folder is to be emptied without anyone deciding on this file: 2 for a cache folder,
    /// 1 for a temporary folder, 0 for anywhere else. The copy kept by default is the one least at risk.
    static func disposalRisk(_ path: String) -> Int {
        let components = path.split(separator: "/")
        if zip(components, components.dropFirst()).contains(where: { $0 == "Library" && $1 == "Caches" }) { return 2 }
        return temporaryRoots.contains { path.hasPrefix($0) } ? 1 : 0
    }

    private static let temporaryRoots = ["/private/var/folders/", "/private/tmp/", "/tmp/", "/var/folders/"]

    private func compare(_ files: [CatalogFile], progress: @escaping @Sendable (DuplicateProgress) -> Void,
                         cancel: OneWayFlag) async throws -> [DuplicateGroup] {
        let eligible = files.filter { $0.logicalBytes > 0 && !Self.isInsideDeveloperInternals($0.path) && !Self.isInTrash($0.path) }
        let candidates = Dictionary(grouping: eligible, by: \.logicalBytes).values.filter { $0.count > 1 }.flatMap { $0 }
        let tracker = ProgressTracker(total: candidates.reduce(0) { $0 + $1.logicalBytes }, report: progress)
        progress(DuplicateProgress(completedBytes: 0, totalBytes: tracker.total))

        // Stage 1: the first 64 KB tells apart almost everything that merely shares a size.
        let prefixed = try await hashed(candidates) { file in Self.digest(of: file, limit: Self.prefixBytes, tracker: tracker, cancel: cancel) }
        var survivors: [CatalogFile] = []
        for group in Dictionary(grouping: prefixed, by: { Self.key($0.0.logicalBytes, $0.1) }).values {
            if group.count > 1 { survivors += group.map(\.0) } else { tracker.add(group[0].0.logicalBytes) }
        }

        // Stage 2: full content of what is still ambiguous.
        let full = try await hashed(survivors) { file in Self.digest(of: file, limit: nil, tracker: tracker, cancel: cancel) }
        return Dictionary(grouping: full, by: { $0.1 }).compactMap { hash, members in
            members.count > 1 ? DuplicateGroup(id: hash, files: members.map(\.0)) : nil
        }.sorted { $0.reclaimableBytes == $1.reclaimableBytes ? $0.id < $1.id : $0.reclaimableBytes > $1.reclaimableBytes }
    }

    private static func key(_ size: Int64, _ hash: String) -> String { "\(size):\(hash)" }

    /// Runs `hash` over the files with a bounded number of workers; files it cannot read (changed, vanished,
    /// permission denied) drop out instead of failing the whole comparison.
    private func hashed(_ files: [CatalogFile], _ hash: @escaping @Sendable (CatalogFile) -> String?) async throws -> [(CatalogFile, String)] {
        var results: [(CatalogFile, String)] = []
        try await withThrowingTaskGroup(of: (CatalogFile, String)?.self) { group in
            var iterator = files.makeIterator()
            func launch() {
                guard let file = iterator.next() else { return }
                group.addTask {
                    try Task.checkCancellation()
                    let value = await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos: .utility).async { continuation.resume(returning: hash(file)) }
                    }
                    guard let value else { return nil }
                    return (file, value)
                }
            }
            for _ in 0..<concurrency { launch() }
            while let next = try await group.next() {
                if let next { results.append(next) }
                try Task.checkCancellation()
                launch()
            }
        }
        return results
    }

    /// Nil when the file changed, vanished or is unreadable. `limit` nil reads the whole file and adds each chunk
    /// to the tracker; a file that drops out counts as done so progress still reaches 100%. A prefix read
    /// counts nothing: a file is done once its prefix proves it unique, or once it is fully read.
    private static func digest(of file: CatalogFile, limit: Int?, tracker: ProgressTracker, cancel: OneWayFlag) -> String? {
        var info = stat()
        guard lstat(file.path, &info) == 0, !info.isDataless,
              (try? FileIdentity.read(file.url)) == file.identity,
              let handle = try? FileHandle(forReadingFrom: file.url) else {
            tracker.add(file.logicalBytes)
            return nil
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = limit ?? Int.max
        var read: Int64 = 0
        while remaining > 0 {
            if cancel.isSet { return nil }
            guard let data = try? handle.read(upToCount: min(remaining, chunkBytes)), !data.isEmpty else { break }
            hasher.update(data: data)
            remaining -= data.count
            read += Int64(data.count)
            if limit == nil { tracker.add(Int64(data.count)) }
        }
        if limit == nil {
            tracker.add(max(0, file.logicalBytes - read))
            // A short read or a file changed meanwhile must not produce a hash that could group it wrongly.
            guard read == file.logicalBytes, (try? FileIdentity.read(file.url)) == file.identity else { return nil }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

final class ProgressTracker: @unchecked Sendable {
    let total: Int64
    private let report: @Sendable (DuplicateProgress) -> Void
    private let lock = NSLock()
    private var completed: Int64 = 0

    init(total: Int64, report: @escaping @Sendable (DuplicateProgress) -> Void) {
        self.total = total
        self.report = report
    }

    /// Reports under the lock, so files hashed side by side report in the order they were counted and the
    /// progress never steps back. `report` must be quick and must not call back into the tracker.
    func add(_ bytes: Int64) {
        lock.withLock {
            completed = min(total, completed + bytes)
            report(DuplicateProgress(completedBytes: completed, totalBytes: total))
        }
    }
}
