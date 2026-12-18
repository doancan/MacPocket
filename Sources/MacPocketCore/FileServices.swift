import Darwin
import Foundation

/// Foundation may represent /private/var and /var differently while enumerating.
/// Use the filesystem's canonical path for containment and relative paths.
func canonicalFileURL(_ url: URL) throws -> URL {
    guard let path = realpath(url.path, nil) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { free(path) }
    return URL(fileURLWithPath: String(cString: path))
}

public struct FileIdentity: Codable, Equatable, Sendable {
    public let device: Int32
    public let inode: UInt64
    public let size: Int64
    public let modifiedSeconds: Int64
    public let modifiedNanoseconds: Int64
    public let mode: UInt16
    public let links: UInt16

    public static func read(_ url: URL) throws -> Self {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return Self(device: info.st_dev, inode: info.st_ino, size: info.st_size,
                    modifiedSeconds: Int64(info.st_mtimespec.tv_sec), modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec),
                    mode: info.st_mode, links: info.st_nlink)
    }
    public var isSymbolicLink: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFLNK) }

    /// Newest modification, in seconds since 1970, of the item at `path` (which has this identity) or anything
    /// inside it. A folder's own date changes only with its direct children, so a change deeper inside shows
    /// only here.
    func newestModification(at path: String) -> TimeInterval {
        var newest = Double(modifiedSeconds)
        guard isDirectory else { return newest }
        TreeWalker.walk(path) { entry in
            if entry.kind == .file || entry.kind == .directory { newest = max(newest, Double(entry.modified)) }
            return .proceed
        }
        return newest
    }
    public var isDirectory: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFDIR) }
    public var isRegularFile: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFREG) }
    var objectKey: String { "\(device):\(inode)" }
}

/// True for bundles such as .app or .photoslibrary. Their contents are measured but never offered one by one:
/// removing a single resource corrupts the whole package.
func isPackageDirectory(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
}

public enum FileServiceError: Error, LocalizedError {
    case notDirectory, unreadable, changed, outsideScope, protectedItem, symbolicLink, insidePackage
    public var errorDescription: String? {
        switch self {
        case .notDirectory: String(localized: "Bir klasör seçmelisin.")
        case .unreadable: String(localized: "Klasör okunamadı. Erişim iznini kontrol et.")
        case .changed: String(localized: "Öğe taramadan sonra değişti. Yeniden tarayıp seçmelisin.")
        case .outsideScope: String(localized: "Öğe seçilen tarama kapsamının dışında.")
        case .protectedItem: String(localized: "Bu sistem veya kullanıcı kök klasörü korunuyor.")
        case .symbolicLink: String(localized: "Bağlantı ya da bağlantı üzerinden erişilen öğe taşınmaz.")
        case .insidePackage: String(localized: "Paket içindeki tek bir öğe taşınmaz; paketin bütünlüğü bozulur.")
        }
    }
}

public struct FileTrashRequest: Sendable {
    public let url: URL
    public let identity: FileIdentity
    public let root: URL
    public let applicationBundle: Bool
    /// When the person saw the item's contents (the scan's start). A folder with anything newer inside is
    /// refused: those files were never part of what was confirmed. Nil checks the item's own identity only.
    public let unchangedSince: Date?
    public init(url: URL, identity: FileIdentity, root: URL, applicationBundle: Bool = false, unchangedSince: Date? = nil) {
        self.url = url
        self.identity = identity
        self.root = root
        self.applicationBundle = applicationBundle
        self.unchangedSince = unchangedSince
    }

    public func validate() throws {
        guard try canonicalFileURL(url).path == url.path, try canonicalFileURL(root).path == root.path,
              !identity.isSymbolicLink else { throw FileServiceError.symbolicLink }
        let prefixes = ["/System", "/usr", "/bin", "/sbin", "/private", "/dev"]
        let home = FileManager.default.homeDirectoryForCurrentUser
        let protected = ["/", "/Users", "/Applications", "/Library", home.path,
                         home.appendingPathComponent("Library").path,
                         home.appendingPathComponent("Library/Caches").path,
                         home.appendingPathComponent("Library/Logs").path]
        if protected.contains(url.path) || prefixes.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) {
            // Owned test fixtures under the per-user temporary directory are valid scopes.
            let temporary = try canonicalFileURL(FileManager.default.temporaryDirectory).path
            guard !protected.contains(url.path), (root.path == temporary || root.path.hasPrefix(temporary + "/")),
                  url.path.hasPrefix(root.path + "/") else {
                throw FileServiceError.protectedItem
            }
        }
        let descendant = url.path.hasPrefix(root.path == "/" ? "/" : root.path + "/") && url.path != root.path
        let appRoot = applicationBundle && url == root && url.pathExtension == "app"
            && Bundle(url: url)?.bundleIdentifier != nil
        guard descendant || appRoot else { throw FileServiceError.outsideScope }
        if descendant {
            var ancestor = url.deletingLastPathComponent()
            while ancestor.path.count > root.path.count, ancestor.path.hasPrefix(root.path) {
                if isPackageDirectory(ancestor) { throw FileServiceError.insidePackage }
                ancestor = ancestor.deletingLastPathComponent()
            }
        }
        guard try FileIdentity.read(url) == identity else { throw FileServiceError.changed }
        if let unchangedSince, identity.isDirectory, identity.newestModification(at: url.path) > unchangedSince.timeIntervalSince1970 {
            throw FileServiceError.changed
        }
    }
}

extension FileTrashRequest {
    /// The same item as it is now. A refused delete may still have removed part of a folder, which changes its
    /// dates; an administrator retry checks against what that attempt left.
    public func refreshed() -> FileTrashRequest {
        FileTrashRequest(url: url, identity: (try? FileIdentity.read(url)) ?? identity, root: root, applicationBundle: applicationBundle)
    }
}

public struct FileTrashResult: Identifiable, Sendable {
    public var id: String { source.path }
    public let source: URL
    /// Where the item went in the Trash; nil when it was deleted permanently or the removal failed.
    public let trashURL: URL?
    public let error: String?
    public let mode: RemovalMode
    /// The removal failed only for lack of permission; an administrator retry would be allowed to delete it.
    public let permissionDenied: Bool
    public var succeeded: Bool { error == nil }
    public init(source: URL, trashURL: URL?, error: String?, mode: RemovalMode = .moveToTrash, permissionDenied: Bool = false) {
        self.source = source
        self.trashURL = trashURL
        self.error = error
        self.mode = mode
        self.permissionDenied = permissionDenied
    }
}

extension FileTrashResult {
    /// Items that could not be removed, in one message: how many, the first `shown` as "name: reason", and how
    /// many more. Nil when there are none.
    public static func failureSummary(_ failures: [(name: String, reason: String)], shown: Int = 3) -> String? {
        guard let first = failures.first else { return nil }
        if failures.count == 1 { return "\(first.name): \(first.reason)" }
        var lines = [String(localized: "\(failures.count) öğe kaldırılamadı:")]
        lines += failures.prefix(shown).map { "\($0.name): \($0.reason)" }
        if failures.count > shown { lines.append(String(localized: "… ve \(failures.count - shown) öğe daha")) }
        return lines.joined(separator: "\n")
    }

    /// The failed results of a removal, named by the item's file name.
    public static func failures(in results: [FileTrashResult]) -> [(name: String, reason: String)] {
        results.compactMap { result in result.error.map { (result.source.lastPathComponent, $0) } }
    }
}

/// Removes validated items, either recoverably (Trash) or for good.
public actor FileTrashService {
    private let move: @Sendable (URL) throws -> URL
    private let delete: @Sendable (URL) throws -> Void
    private let administrator: AdministratorRemover
    /// Moving or deleting a large folder can block for minutes. That work runs here, one item at a time, so it never
    /// holds one of the few shared threads every Swift task runs on.
    private let fileSystemQueue = DispatchQueue(label: "MacPocket.file-removal", qos: .userInitiated)

    public init() {
        move = { try OwnedTreeAccess.trashOwned($0) }
        delete = { try OwnedTreeAccess.deleteOwned($0) }
        administrator = AdministratorRemover()
    }
    init(move: @escaping @Sendable (URL) throws -> URL,
         delete: @escaping @Sendable (URL) throws -> Void = { try OwnedTreeAccess.deleteOwned($0) },
         administrator: AdministratorRemover = AdministratorRemover()) {
        self.move = move
        self.delete = delete
        self.administrator = administrator
    }

    /// Each item is revalidated immediately before the recoverable Trash operation.
    public func trash(_ requests: [FileTrashRequest]) async -> [FileTrashResult] {
        await remove(requests, mode: .moveToTrash)
    }

    /// Each item is revalidated immediately before it is removed. With `administratorPrompt`, items that fail
    /// only for lack of permission are retried together as root after one password prompt. Only permanent
    /// deletion is ever retried that way: the Trash stays recoverable or fails.
    public func remove(_ requests: [FileTrashRequest], mode: RemovalMode,
                       administratorPrompt: String? = nil, launchdLabels: [String] = []) async -> [FileTrashResult] {
        var results: [FileTrashResult] = []
        var needsAdministrator: [FileTrashRequest] = []
        for request in requests {
            if Task.isCancelled { break }
            do {
                let trashURL = try await removeOnFileSystemQueue(request, mode: mode)
                results.append(.init(source: request.url, trashURL: trashURL, error: nil, mode: mode))
            } catch {
                let denied = FileRemovalClassifier.isPermissionFailure(error)
                if administratorPrompt != nil, mode == .deletePermanently, denied {
                    // The item was validated just before this attempt, and a refused delete may still have removed
                    // part of it, which changes its folder's dates. The retry checks against what this attempt left.
                    needsAdministrator.append(request.refreshed())
                } else {
                    results.append(.init(source: request.url, trashURL: nil, error: error.localizedDescription, mode: mode,
                                         permissionDenied: denied))
                }
            }
        }
        if let administratorPrompt, !needsAdministrator.isEmpty {
            results += await removeAsAdministrator(needsAdministrator, prompt: administratorPrompt, launchdLabels: launchdLabels)
        }
        return results
    }

    /// Revalidates the item and removes it; returns where it went in the Trash, or nil when it was deleted.
    private func removeOnFileSystemQueue(_ request: FileTrashRequest, mode: RemovalMode) async throws -> URL? {
        let move = move, delete = delete
        return try await withCheckedThrowingContinuation { continuation in
            fileSystemQueue.async {
                continuation.resume(with: Result {
                    try request.validate()
                    switch mode {
                    case .moveToTrash: return try move(request.url)
                    case .deletePermanently: try delete(request.url); return nil
                    }
                })
            }
        }
    }

    private func removeAsAdministrator(_ requests: [FileTrashRequest], prompt: String, launchdLabels: [String]) async -> [FileTrashResult] {
        // Identity may have changed while the first pass ran; only still-valid items reach the root shell.
        var valid: [FileTrashRequest] = []
        var results: [FileTrashResult] = []
        for request in requests {
            do { try request.validate(); valid.append(request) }
            catch { results.append(.init(source: request.url, trashURL: nil, error: error.localizedDescription, mode: .deletePermanently)) }
        }
        guard !valid.isEmpty else { return results }
        do {
            let outcome = try await administrator.remove(valid.map(\.url), launchdLabels: launchdLabels, prompt: prompt)
            let remaining = Set(outcome.remaining.map(\.path))
            let reason = outcome.diagnostic.flatMap { $0.isEmpty ? nil : $0 } ?? FileRemovalError.stillExists.localizedDescription
            results += valid.map { request in
                remaining.contains(request.url.path)
                    ? .init(source: request.url, trashURL: nil, error: FileRemovalError.administratorFailed(reason).localizedDescription, mode: .deletePermanently)
                    : .init(source: request.url, trashURL: nil, error: nil, mode: .deletePermanently)
            }
        } catch {
            results += valid.map { .init(source: $0.url, trashURL: nil, error: error.localizedDescription, mode: .deletePermanently) }
        }
        return results
    }
}
