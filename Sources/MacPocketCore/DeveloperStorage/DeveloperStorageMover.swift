import Foundation

public enum DeveloperStorageCopyError: Error, LocalizedError, Equatable {
    case destinationNotEmpty(String)
    case copyFailed(String)
    case verificationFailed
    case sourceChanged
    case notOnVolume(String)
    case sourceIsLink(String)
    case unsafeDestination(String)
    case unreadable(String)
    case partialLeft(reason: String, path: String)

    public var errorDescription: String? {
        switch self {
        case .destinationNotEmpty(let path): String(localized: "Hedef klasör boş değil: \(path)")
        case .copyFailed(let detail): String(localized: "Kopyalama başarısız oldu: \(detail)")
        case .verificationFailed: String(localized: "Kopya doğrulanamadı (dosya sayısı ya da boyut tutmuyor); ayar değiştirilmedi.")
        case .sourceChanged: String(localized: "Veri kopyalanırken değişti; ayar değiştirilmedi. Araç kapalıyken yeniden dene.")
        case .notOnVolume(let path): String(localized: "Hedef seçilen diskte değil: \(path)")
        case .sourceIsLink(let path): String(localized: "Kaynak bir sembolik bağlantı; MacPocket bağlantıları taşımaz: \(path)")
        case .unreadable(let path): String(localized: "Bir kısmı okunamadığı için kopya doğrulanamaz; hiçbir şey değiştirilmedi: \(path)")
        case .partialLeft(let reason, let path):
            String(localized: "Kopyalama yarıda kaldı ve yarım kopya silinemedi (\(reason)). Kendin silebilirsin: \(path)")
        case .unsafeDestination(let path):
            String(localized: "Hedef yolda bir sembolik bağlantı ya da klasör olmayan bir öğe var; MacPocket oraya yazmaz: \(path)")
        }
    }
}

/// Copies a tool's data to the volume: into a `.partial` folder first, verified by file count and logical
/// bytes against the source before and after, and only then renamed into place. The source is never changed.
public struct DeveloperStorageMover: Sendable {
    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String]) async -> (status: Int32, message: String)

    private let run: CommandRunner

    public init(run: @escaping CommandRunner = DeveloperStorageMover.liveRunner) { self.run = run }

    public static let liveRunner: CommandRunner = { executable, arguments in
        do {
            let result = try await BoundedProcess.run(executable, arguments, timeout: 6 * 3_600)
            return (result.status, result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch { return (1, error.localizedDescription) }
    }

    /// Makes `destination` hold a verified copy of `source` and returns the verified fingerprint (nil when there
    /// was no source). A missing source only creates the folder, so the tool starts there. An empty destination
    /// folder is reused, one that already holds the same data (an earlier attempt) is accepted, and anything else
    /// in the way is refused. With `volumeRoot`, every folder between it and `destination` must be a real folder
    /// on that volume (see ``makeFolders(to:within:)``).
    @discardableResult
    public func copy(from source: String, to destination: String, within volumeRoot: String? = nil) async throws -> DeveloperStorageFingerprint? {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: source)) != nil { throw DeveloperStorageCopyError.sourceIsLink(source) }
        if let volumeRoot {
            // The destination itself appears only when the verified copy is renamed into place.
            try Self.makeFolders(to: (destination as NSString).deletingLastPathComponent, within: volumeRoot)
            var info = stat()
            if lstat(destination, &info) == 0, info.st_mode & S_IFMT != S_IFDIR { throw DeveloperStorageCopyError.unsafeDestination(destination) }
        }
        guard FileManager.default.fileExists(atPath: source) else {
            try prepare(destination)
            try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
            return nil
        }
        let before = try Self.readableFingerprint(of: source)
        if try isNonEmptyFolder(destination), Self.fingerprint(of: destination) == before { return before }
        try prepare(destination)
        // A name of its own, so nothing that happens to sit next to the destination is touched.
        let partial = destination + ".partial-" + UUID().uuidString.prefix(8)
        let copied = await run("/usr/bin/ditto", [source, partial])
        guard copied.status == 0 else { throw discarding(partial, after: .copyFailed(copied.message)) }
        guard Self.fingerprint(of: source) == before else { throw discarding(partial, after: .sourceChanged) }
        guard Self.fingerprint(of: partial) == before else { throw discarding(partial, after: .verificationFailed) }
        // rename(2) replaces an empty folder and fails if anything was written there meanwhile.
        guard rename(partial, destination) == 0 else { throw discarding(partial, after: .destinationNotEmpty(destination)) }
        return before
    }

    /// Removes an unfinished copy. When even that fails, the error says where the leftover is.
    private func discarding(_ partial: String, after error: DeveloperStorageCopyError) -> DeveloperStorageCopyError {
        do {
            if FileManager.default.fileExists(atPath: partial) { try FileManager.default.removeItem(atPath: partial) }
            return error
        } catch {
            return .partialLeft(reason: error.localizedDescription, path: partial)
        }
    }

    private func isNonEmptyFolder(_ path: String) throws -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        return try !FileManager.default.contentsOfDirectory(atPath: path).filter { $0 != ".DS_Store" }.isEmpty
    }

    /// Creates the folder a switched tool starts filling.
    public func createFolder(_ destination: String, within volumeRoot: String? = nil) throws {
        if let volumeRoot { try Self.makeFolders(to: destination, within: volumeRoot) }
        try prepare(destination)
        try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
    }

    private func prepare(_ destination: String) throws {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: destination, isDirectory: &isDirectory) {
            guard isDirectory.boolValue, try FileManager.default.contentsOfDirectory(atPath: destination).allSatisfy({ $0 == ".DS_Store" }) else {
                throw DeveloperStorageCopyError.destinationNotEmpty(destination)
            }
            // Finder's view settings would stop the rename that puts the copy in place.
            try? FileManager.default.removeItem(atPath: destination + "/.DS_Store")
        }
        try FileManager.default.createDirectory(atPath: (destination as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    }

    /// Creates the folders from `volumeRoot` down to `path` one at a time, never following a link: each one
    /// must be a real folder on the same device as `volumeRoot`, so a link planted on the volume (say, the
    /// "MacPocket Developer" folder pointing into the home folder) cannot redirect what MacPocket writes.
    static func makeFolders(to path: String, within volumeRoot: String) throws {
        // Plain string comparison: standardizingPath drops "/private" only from paths that exist.
        let root = volumeRoot.hasSuffix("/") ? String(volumeRoot.dropLast()) : volumeRoot
        let components = path.hasPrefix(root + "/") ? path.dropFirst(root.count + 1).split(separator: "/") : []
        guard !components.isEmpty, !components.contains(where: { $0 == ".." || $0 == "." }) else {
            throw DeveloperStorageCopyError.notOnVolume(path)
        }
        var rootInfo = stat()
        guard stat(root, &rootInfo) == 0 else { throw DeveloperStorageCopyError.notOnVolume(path) }
        var current = root
        for component in components {
            current += "/" + component
            var info = stat()
            if lstat(current, &info) != 0 {
                guard errno == ENOENT, mkdir(current, 0o755) == 0 || errno == EEXIST, lstat(current, &info) == 0 else {
                    throw DeveloperStorageCopyError.copyFailed(String(cString: strerror(errno)) + ": " + current)
                }
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw DeveloperStorageCopyError.unsafeDestination(current) }
            guard info.st_dev == rootInfo.st_dev else { throw DeveloperStorageCopyError.notOnVolume(current) }
        }
    }

    // MARK: Fingerprint

    /// Logical bytes, not allocated ones: allocation differs between volumes (clones, compression). Nil when the
    /// folder cannot be walked completely: a part that cannot be read cannot be compared either.
    public static func fingerprint(of path: String) -> DeveloperStorageFingerprint? {
        var result = DeveloperStorageFingerprint()
        var complete = true
        let started = TreeWalker.walk(path) { entry in
            switch entry.kind {
            case .file:
                result.files += 1
                result.bytes += entry.logicalBytes
            case .symlink: result.files += 1
            case .directory where entry.level > 0: result.directories += 1
            case .unreadable:
                complete = false
                return .stop
            default: break
            }
            return .proceed
        }
        return started && complete ? result : nil
    }

    static func readableFingerprint(of path: String) throws -> DeveloperStorageFingerprint {
        guard let fingerprint = fingerprint(of: path) else { throw DeveloperStorageCopyError.unreadable(path) }
        return fingerprint
    }
}

/// What a copy is checked against: counts and logical bytes of everything under a folder.
public struct DeveloperStorageFingerprint: Codable, Equatable, Sendable {
    public var files = 0
    public var directories = 0
    public var bytes: Int64 = 0

    public init(files: Int = 0, directories: Int = 0, bytes: Int64 = 0) {
        self.files = files
        self.directories = directories
        self.bytes = bytes
    }
}
