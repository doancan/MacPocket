import Foundation

public enum DeveloperStorageCopyError: Error, LocalizedError, Equatable {
    case destinationNotEmpty(String)
    case copyFailed(String)
    case verificationFailed
    case sourceChanged
    case notOnVolume(String)
    case sourceIsLink(String)
    case unsafeDestination(String)

    public var errorDescription: String? {
        switch self {
        case .destinationNotEmpty(let path): String(localized: "Hedef klasör boş değil: \(path)")
        case .copyFailed(let detail): String(localized: "Kopyalama başarısız oldu: \(detail)")
        case .verificationFailed: String(localized: "Kopya doğrulanamadı (dosya sayısı ya da boyut tutmuyor); ayar değiştirilmedi.")
        case .sourceChanged: String(localized: "Veri kopyalanırken değişti; ayar değiştirilmedi. Araç kapalıyken yeniden dene.")
        case .notOnVolume(let path): String(localized: "Hedef seçilen diskte değil: \(path)")
        case .sourceIsLink(let path): String(localized: "Kaynak bir sembolik bağlantı; MacPocket bağlantıları taşımaz: \(path)")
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

    /// Makes `destination` hold a verified copy of `source`. A missing source only creates the folder, so the
    /// tool starts there. An empty destination folder is reused, one that already holds the same data (an
    /// earlier attempt) is accepted, and anything else in the way is refused. With `volumeRoot`, every folder
    /// between it and `destination` must be a real folder on that volume (see ``makeFolders(to:within:)``).
    public func copy(from source: String, to destination: String, within volumeRoot: String? = nil) async throws {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: source)) != nil { throw DeveloperStorageCopyError.sourceIsLink(source) }
        if let volumeRoot { try Self.makeFolders(to: destination, within: volumeRoot) }
        let sourceExists = FileManager.default.fileExists(atPath: source)
        if sourceExists, isNonEmptyFolder(destination), Self.fingerprint(of: destination) == Self.fingerprint(of: source) { return }
        try prepare(destination)
        guard sourceExists else {
            try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
            return
        }
        // A name of its own, so nothing that happens to sit next to the destination is touched.
        let partial = destination + ".partial-" + UUID().uuidString.prefix(8)
        let before = Self.fingerprint(of: source)
        let copied = await run("/usr/bin/ditto", [source, partial])
        func discard() { try? FileManager.default.removeItem(atPath: partial) }
        guard copied.status == 0 else {
            discard()
            throw DeveloperStorageCopyError.copyFailed(copied.message)
        }
        guard Self.fingerprint(of: source) == before else {
            discard()
            throw DeveloperStorageCopyError.sourceChanged
        }
        guard Self.fingerprint(of: partial) == before else {
            discard()
            throw DeveloperStorageCopyError.verificationFailed
        }
        // rename(2) replaces an empty folder and fails if anything was written there meanwhile.
        guard rename(partial, destination) == 0 else {
            discard()
            throw DeveloperStorageCopyError.destinationNotEmpty(destination)
        }
    }

    private func isNonEmptyFolder(_ path: String) -> Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { $0 != ".DS_Store" }.isEmpty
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
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: destination)) ?? []
            guard isDirectory.boolValue, contents.allSatisfy({ $0 == ".DS_Store" }) else {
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

    struct Fingerprint: Equatable {
        var files = 0
        var directories = 0
        var bytes: Int64 = 0
    }

    /// Logical bytes, not allocated ones: allocation differs between volumes (clones, compression).
    static func fingerprint(of path: String) -> Fingerprint {
        var result = Fingerprint()
        TreeWalker.walk(path) { entry in
            switch entry.kind {
            case .file:
                result.files += 1
                result.bytes += entry.logicalBytes
            case .symlink: result.files += 1
            case .directory where entry.level > 0: result.directories += 1
            default: break
            }
            return .proceed
        }
        return result
    }
}
