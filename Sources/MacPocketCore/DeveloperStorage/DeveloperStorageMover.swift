import Foundation

public enum DeveloperStorageCopyError: Error, LocalizedError, Equatable {
    case destinationNotEmpty(String)
    case copyFailed(String)
    /// `firstDifference`: the first path, relative to the copied folder, that differs between source and copy.
    case verificationFailed(firstDifference: String?)
    case sourceChanged
    case notOnVolume(String)
    case sourceIsLink(String)
    case unsafeDestination(String)
    case unreadable(String)
    case partialLeft(reason: String, path: String)
    case specialFile(String)

    public var errorDescription: String? {
        switch self {
        case .destinationNotEmpty(let path): String(localized: "Hedef klasör boş değil: \(path)")
        case .copyFailed(let detail): String(localized: "Kopyalama başarısız oldu: \(detail)")
        case .verificationFailed(let path?):
            String(localized: "Kopya doğrulanamadı: \(path) kopyada kaynaktakiyle aynı değil; ayar değiştirilmedi.")
        case .verificationFailed(nil): String(localized: "Kopya doğrulanamadı (dosya sayısı ya da boyut tutmuyor); ayar değiştirilmedi.")
        case .sourceChanged: String(localized: "Veri kopyalanırken değişti; ayar değiştirilmedi. Araç kapalıyken yeniden dene.")
        case .notOnVolume(let path): String(localized: "Hedef seçilen diskte değil: \(path)")
        case .sourceIsLink(let path): String(localized: "Kaynak bir sembolik bağlantı; MacPocket bağlantıları taşımaz: \(path)")
        case .unreadable(let path): String(localized: "Bir kısmı okunamadığı için kopya doğrulanamaz; hiçbir şey değiştirilmedi: \(path)")
        case .partialLeft(let reason, let path):
            String(localized: "Kopyalama yarıda kaldı ve yarım kopya silinemedi (\(reason)). Kendin silebilirsin: \(path)")
        case .specialFile(let path):
            String(localized: "Klasörde kopyalanamayan özel bir öğe var (adlandırılmış kanal, soket ya da aygıt); hiçbir şey değiştirilmedi. Aracı kapatıp yeniden dene: \(path)")
        case .unsafeDestination(let path):
            String(localized: "Hedef yolda bir sembolik bağlantı ya da klasör olmayan bir öğe var; MacPocket oraya yazmaz: \(path)")
        }
    }
}

/// Copies a tool's data to the volume: into a `.partial` folder first, verified by file count and logical
/// bytes against the source before and after, and only then renamed into place. The source is never changed, and
/// a copy that fails removes the folders it created on the way.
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
    /// folder is reused, one that already holds the same data byte for byte (an earlier attempt) is accepted, and
    /// anything else in the way is refused: a copy left by an undo may match in counts, sizes and dates yet hold
    /// older contents. With `volumeRoot`, every folder between it and `destination` must be a real folder
    /// on that volume (see ``makeFolders(to:within:)``). `beforeCopying` gets the source's fingerprint right before
    /// anything is written for the copy; when it throws, the folders created so far are removed and nothing is copied.
    @discardableResult
    public func copy(from source: String, to destination: String, within volumeRoot: String? = nil,
                     beforeCopying: (DeveloperStorageFingerprint) throws -> Void = { _ in }) async throws -> DeveloperStorageFingerprint? {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: source)) != nil { throw DeveloperStorageCopyError.sourceIsLink(source) }
        // ditto would wait forever on a named pipe; refuse before anything is written.
        if let special = TreeWalker.firstSpecialFile(under: source) { throw DeveloperStorageCopyError.specialFile(special) }
        var created: [String] = []
        do {
            if let volumeRoot {
                // The destination itself appears only when the verified copy is renamed into place.
                created = try Self.makeFolders(to: (destination as NSString).deletingLastPathComponent, within: volumeRoot)
                var info = stat()
                if lstat(destination, &info) == 0, info.st_mode & S_IFMT != S_IFDIR { throw DeveloperStorageCopyError.unsafeDestination(destination) }
            }
            guard FileManager.default.fileExists(atPath: source) else {
                created += try prepare(destination)
                try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
                return nil
            }
            let before = try Self.readableFingerprint(of: source)
            if try isNonEmptyFolder(destination), Self.holdsSameData(destination, as: source) { return before }
            try beforeCopying(before)
            created += try prepare(destination)
            try await copyVerified(source, to: destination, matching: before)
            return before
        } catch {
            Self.removeEmptyFolders(created)
            throw error
        }
    }

    /// `--norsrc` with `--extattr --acl --qtn`: by default ditto takes a regular file named `._name` for an
    /// AppleDouble companion and merges it into `name`'s metadata, so files with such names (Core ML bundles in
    /// Playwright's browsers ship `._metadata.json`) would vanish from the copy. This mode copies every name as
    /// it is and keeps hard links, permissions, ACLs and extended attributes; only the legacy resource fork and
    /// Finder info, which developer tools do not use, are not copied.
    static let dittoArguments = ["--norsrc", "--extattr", "--acl", "--qtn"]

    private func copyVerified(_ source: String, to destination: String, matching before: DeveloperStorageFingerprint) async throws {
        // A name of its own, so nothing that happens to sit next to the destination is touched.
        let partial = destination + ".partial-" + UUID().uuidString.prefix(8)
        let copied = await run("/usr/bin/ditto", Self.dittoArguments + [source, partial])
        guard copied.status == 0 else { throw discarding(partial, after: .copyFailed(copied.message)) }
        guard Self.fingerprint(of: source) == before else { throw discarding(partial, after: .sourceChanged) }
        guard Self.fingerprint(of: partial) == before else {
            throw discarding(partial, after: .verificationFailed(firstDifference: Self.firstDifference(between: source, and: partial)))
        }
        // rename(2) replaces an empty folder and fails if anything was written there meanwhile.
        guard rename(partial, destination) == 0 else { throw discarding(partial, after: .destinationNotEmpty(destination)) }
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

    /// Creates the folder a switched tool starts filling. With `keepingContents`, a folder already there (a
    /// rebuildable cache's own, kept by an undo) is used as it is; otherwise it must be empty.
    public func createFolder(_ destination: String, within volumeRoot: String? = nil, keepingContents: Bool = false) throws {
        var created: [String] = []
        do {
            if let volumeRoot { created = try Self.makeFolders(to: destination, within: volumeRoot) }
            if !keepingContents { created += try prepare(destination) }
            try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
        } catch {
            Self.removeEmptyFolders(created)
            throw error
        }
    }

    /// Checks that `destination` is free and creates its missing parent folders; returns the ones it created.
    private func prepare(_ destination: String) throws -> [String] {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: destination, isDirectory: &isDirectory) {
            guard isDirectory.boolValue, try FileManager.default.contentsOfDirectory(atPath: destination).allSatisfy({ $0 == ".DS_Store" }) else {
                throw DeveloperStorageCopyError.destinationNotEmpty(destination)
            }
            // Finder's view settings would stop the rename that puts the copy in place.
            try? FileManager.default.removeItem(atPath: destination + "/.DS_Store")
        }
        return try Self.createMissingFolders((destination as NSString).deletingLastPathComponent)
    }

    /// Creates `path` with its missing parents and returns the folders created, outermost first.
    private static func createMissingFolders(_ path: String) throws -> [String] {
        var missing: [String] = []
        var current = path
        while !current.isEmpty, current != "/", !FileManager.default.fileExists(atPath: current) {
            missing.insert(current, at: 0)
            current = (current as NSString).deletingLastPathComponent
        }
        // One mkdir(2) at a time, so only folders this call made are reported, also when it stops partway.
        var created: [String] = []
        for folder in missing {
            if mkdir(folder, 0o755) == 0 {
                created.append(folder)
            } else if errno != EEXIST {
                let reason = String(cString: strerror(errno))
                removeEmptyFolders(created)
                throw DeveloperStorageCopyError.copyFailed(reason + ": " + folder)
            }
        }
        return created
    }

    /// Removes folders this copy created, innermost first, with rmdir(2): a folder that holds anything (another
    /// tool's data, a partial copy that could not be removed) stays.
    private static func removeEmptyFolders(_ folders: [String]) {
        for folder in folders.reversed() { rmdir(folder) }
    }

    /// Creates the folders from `volumeRoot` down to `path` one at a time, never following a link: each one
    /// must be a real folder on the same device as `volumeRoot`, so a link planted on the volume (say, the
    /// "MacPocket Developer" folder pointing into the home folder) cannot redirect what MacPocket writes.
    /// Returns the folders it created, outermost first; when it fails, it removes them again.
    @discardableResult
    static func makeFolders(to path: String, within volumeRoot: String) throws -> [String] {
        // Plain string comparison: standardizingPath drops "/private" only from paths that exist.
        let root = volumeRoot.hasSuffix("/") ? String(volumeRoot.dropLast()) : volumeRoot
        let components = path.hasPrefix(root + "/") ? path.dropFirst(root.count + 1).split(separator: "/") : []
        guard !components.isEmpty, !components.contains(where: { $0 == ".." || $0 == "." }) else {
            throw DeveloperStorageCopyError.notOnVolume(path)
        }
        var rootInfo = stat()
        guard stat(root, &rootInfo) == 0 else { throw DeveloperStorageCopyError.notOnVolume(path) }
        var current = root
        var created: [String] = []
        do {
            for component in components {
                current += "/" + component
                var info = stat()
                if lstat(current, &info) != 0 {
                    guard errno == ENOENT else { throw DeveloperStorageCopyError.copyFailed(String(cString: strerror(errno)) + ": " + current) }
                    if mkdir(current, 0o755) == 0 {
                        created.append(current)
                    } else if errno != EEXIST {
                        throw DeveloperStorageCopyError.copyFailed(String(cString: strerror(errno)) + ": " + current)
                    }
                    guard lstat(current, &info) == 0 else {
                        throw DeveloperStorageCopyError.copyFailed(String(cString: strerror(errno)) + ": " + current)
                    }
                }
                guard info.st_mode & S_IFMT == S_IFDIR else { throw DeveloperStorageCopyError.unsafeDestination(current) }
                guard info.st_dev == rootInfo.st_dev else { throw DeveloperStorageCopyError.notOnVolume(current) }
            }
        } catch {
            removeEmptyFolders(created)
            throw error
        }
        return created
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

    /// The first path, relative to the compared folders and in sorted order, that is missing on one side or differs
    /// in kind or logical size: what a failed verification names. Nil when either side cannot be walked completely
    /// or no single path differs.
    static func firstDifference(between source: String, and copy: String) -> String? {
        guard let original = inventory(of: source), let copied = inventory(of: copy) else { return nil }
        return Set(original.keys).union(copied.keys).sorted().first { original[$0] != copied[$0] }
    }

    /// True when `copy` holds exactly `source`'s entries, every file with the same bytes and every link with the
    /// same target. Walks and reads both trees; anything unreadable counts as different.
    static func holdsSameData(_ copy: String, as source: String) -> Bool {
        let sourceRoot = trimmingSlash(source), copyRoot = trimmingSlash(copy)
        guard let original = inventory(of: sourceRoot), original == inventory(of: copyRoot) else { return false }
        return original.allSatisfy { relative, item in
            let first = sourceRoot + "/" + relative, second = copyRoot + "/" + relative
            switch item.kind {
            case .file: return sameContents(first, second)
            case .symlink:
                guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: first) else { return false }
                return (try? FileManager.default.destinationOfSymbolicLink(atPath: second)) == target
            default: return true
            }
        }
    }

    private static let comparisonChunkBytes = 1 << 20

    private static func sameContents(_ first: String, _ second: String) -> Bool {
        guard let left = FileHandle(forReadingAtPath: first), let right = FileHandle(forReadingAtPath: second) else { return false }
        defer {
            try? left.close()
            try? right.close()
        }
        do {
            while true {
                let leftChunk = try left.read(upToCount: comparisonChunkBytes) ?? Data()
                let rightChunk = try right.read(upToCount: comparisonChunkBytes) ?? Data()
                guard leftChunk == rightChunk else { return false }
                if leftChunk.isEmpty { return true }
            }
        } catch { return false }
    }

    private static func trimmingSlash(_ folder: String) -> String {
        folder.hasSuffix("/") && folder.count > 1 ? String(folder.dropLast()) : folder
    }

    private struct InventoryItem: Equatable {
        let kind: WalkEntry.Kind
        let bytes: Int64
    }

    /// Relative path to kind and logical size, walked the same way as ``fingerprint(of:)``.
    private static func inventory(of folder: String) -> [String: InventoryItem]? {
        let root = trimmingSlash(folder)
        var items: [String: InventoryItem] = [:]
        var complete = true
        let started = TreeWalker.walk(root) { entry in
            switch entry.kind {
            case .unreadable:
                complete = false
                return .stop
            case .directoryPost: return .proceed
            default: break
            }
            guard entry.level > 0 else { return .proceed }
            let relative = String(entry.path.dropFirst(root.count + 1))
            items[relative] = InventoryItem(kind: entry.kind, bytes: entry.kind == .file ? entry.logicalBytes : 0)
            return .proceed
        }
        return started && complete ? items : nil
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
