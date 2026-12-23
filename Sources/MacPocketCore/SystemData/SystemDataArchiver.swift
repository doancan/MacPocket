import Darwin
import Foundation
import MacPocketShared

/// How an archive stores its folder, so it is unpacked the same way.
public enum SystemDataArchiveFormat: String, Codable, Sendable {
    /// ditto's default: extended attributes and resource forks travel as AppleDouble entries under `__MACOSX/`.
    case appleDouble
    /// Every name stored as it is, for folders that hold real files named `._*`: the default would take such a
    /// file for another file's AppleDouble companion and merge it away or drop it. Extended attributes, resource
    /// forks and ACLs are not stored, so this is only used when the folder has none to lose.
    case exactNames

    var packOptions: [String] { self == .exactNames ? Self.exactOptions : ["--sequesterRsrc"] }
    var unpackOptions: [String] { self == .exactNames ? Self.exactOptions : [] }
    private static let exactOptions = ["--norsrc", "--noextattr", "--noacl"]
}

public struct SystemDataArchiveRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let originalPath: String
    public let archivePath: String
    public let originalBytes: Int64
    public let archiveBytes: Int64
    public let createdAt: Date
    /// Missing in records written before formats existed; those archives are `.appleDouble`.
    public let format: SystemDataArchiveFormat?
    /// Whether the archive was found when the records were read. One on a disk that is not connected, or moved or
    /// deleted by hand, stays listed (it may be the only copy of the folder) but cannot be restored. Not stored.
    public internal(set) var isAvailable = true
    public var savedBytes: Int64 { max(0, originalBytes - archiveBytes) }

    private enum CodingKeys: String, CodingKey {
        case id, title, originalPath, archivePath, originalBytes, archiveBytes, createdAt, format
    }
}

public enum SystemDataArchiveError: Error, LocalizedError, Equatable {
    case notAFolder
    case sharedFiles
    case notEnoughSpace
    case changedWhileArchiving
    case verificationFailed(String)
    case targetExists
    case toolFailed(String)
    case unreadable(String)
    case metadataWouldBeLost(String)
    case archiveNotRemoved(path: String, reason: String)
    case folderNotFullyRemoved(String)
    /// The archive's record could not be written, so the folder was not touched; `leftoverArchive` is the archive
    /// when it could not be discarded either.
    case recordNotSaved(reason: String, leftoverArchive: String?)
    case inProgress
    case specialFile(String)
    /// The list of archives exists but cannot be read (damaged, or written by a newer version); nothing that
    /// would rewrite it is done, or the records it holds would be lost.
    case manifestUnreadable(path: String, reason: String)
    case archiveUnavailable(String)
    case archiveStillExists(String)

    public var errorDescription: String? {
        switch self {
        case .notAFolder: String(localized: "Arşivlenecek öğe bir klasör olmalı.")
        case .sharedFiles: String(localized: "Klasördeki dosyalar başka yerlerle sabit bağlı (örneğin pnpm deposu); arşivlenirse bu bağlar kopar.")
        case .notEnoughSpace: String(localized: "Arşiv için diskte yeterli boş alan yok.")
        case .changedWhileArchiving: String(localized: "Klasör arşivlenirken değişti; hiçbir şey silinmedi.")
        case .verificationFailed(let detail): String(localized: "Arşiv doğrulanamadı; klasör olduğu gibi duruyor. \(detail)")
        case .targetExists: String(localized: "Geri yüklenecek yerde aynı adlı bir öğe var.")
        case .toolFailed(let detail): String(localized: "Arşivleme aracı başarısız oldu: \(detail)")
        case .unreadable(let path): String(localized: "Klasörün bir kısmı okunamadı; arşiv doğrulanamayacağı için hiçbir şey yapılmadı: \(path)")
        case .metadataWouldBeLost(let path):
            String(localized: "Klasörde adı ._ ile başlayan dosyalar var ve bir öğe ek bilgi (genişletilmiş öznitelik ya da erişim listesi) taşıyor; arşiv ikisini birlikte saklayamadığı için klasör olduğu gibi duruyor: \(path)")
        case .archiveNotRemoved(let path, let reason): String(localized: "Klasör geri yüklendi ama arşiv silinemedi (\(reason)). Kendin silebilirsin: \(path)")
        case .folderNotFullyRemoved(let reason):
            String(localized: "Arşiv doğrulandı ama klasör tamamen silinemedi (\(reason)). Arşiv saklandı; klasörün kalanını silip “Arşivler”den geri yükleyebilirsin.")
        case .recordNotSaved(let reason, nil):
            String(localized: "Arşivin kaydı yazılamadı (\(reason)); klasör olduğu gibi duruyor ve arşiv silindi.")
        case .recordNotSaved(let reason, let archive?):
            String(localized: "Arşivin kaydı yazılamadı (\(reason)); klasör olduğu gibi duruyor. Kaydı olmayan arşivi kendin silebilirsin: \(archive)")
        case .inProgress: String(localized: "Bu arşivle ilgili bir işlem zaten sürüyor.")
        case .specialFile(let path):
            String(localized: "Klasörde arşivlenemeyen özel bir öğe var (adlandırılmış kanal, soket ya da aygıt); klasör olduğu gibi duruyor: \(path)")
        case .manifestUnreadable(let path, let reason):
            String(localized: "Arşiv listesi okunamadı (\(reason)). İçindeki kayıtlar kaybolmasın diye arşivleme, geri yükleme ve silme yapılmıyor: \(path)")
        case .archiveUnavailable(let path):
            String(localized: "Arşiv bulunamıyor; bulunduğu disk bağlı değil ya da dosya taşınmış veya silinmiş: \(path)")
        case .archiveStillExists(let path): String(localized: "Arşiv yerinde duruyor; kayıt listeden kaldırılmadı: \(path)")
        }
    }
}

/// "Shrink instead of delete" for folders that are only ever read: build output, old toolchains, archives.
///
/// The folder is packed into a compressed zip next to it, the zip is verified (every entry's checksum, and its
/// listing against the folder: same paths, kinds and sizes), the folder is checked for changes made meanwhile and
/// only then removed. Restoring unpacks it into a hidden folder, checks the result against the listing the same
/// way and only then moves it where it was. Transparent filesystem
/// compression is not available through public APIs on this macOS (`ditto --hfsCompression` clones instead of
/// compressing), so this trades a restore step for the space.
public actor SystemDataArchiver {
    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String]) async -> (status: Int32, message: String)

    public static let folderName = ".MacPocket Archives"
    public static let spaceMargin: Int64 = 200_000_000

    private let manifest: URL
    private let run: CommandRunner
    private let availableBytes: @Sendable (URL) -> Int64?
    private let trash: FileTrashService
    /// Records being archived, restored or deleted: the actor is re-entered while ditto runs or a folder is removed,
    /// and a second call on the same record must not touch the first one's folder, unpacked copy or archive.
    private var busyRecords: Set<String> = []

    public init(manifest: URL = SystemDataArchiver.defaultManifest,
                run: @escaping CommandRunner = SystemDataArchiver.liveRunner,
                availableBytes: @escaping @Sendable (URL) -> Int64? = { url in
                    (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
                },
                trash: FileTrashService = FileTrashService()) {
        self.manifest = manifest
        self.run = run
        self.availableBytes = availableBytes
        self.trash = trash
    }

    public static var defaultManifest: URL {
        PocketIdentity.supportDirectory.appending(path: "system-data-archives.json", directoryHint: .notDirectory)
    }

    public static let liveRunner: CommandRunner = { executable, arguments in
        do {
            let result = try await BoundedProcess.run(executable, arguments, timeout: 3_600)
            return (result.status, result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch { return (1, error.localizedDescription) }
    }

    // MARK: Records

    /// Every record, those whose archive cannot be found included (marked unavailable).
    /// - Throws: ``SystemDataArchiveError/manifestUnreadable(path:reason:)`` when the list exists but cannot be read.
    public func records() throws -> [SystemDataArchiveRecord] {
        try load().map { record in
            var record = record
            record.isAvailable = FileManager.default.fileExists(atPath: record.archivePath)
            return record
        }
    }

    /// What is stored, as it is. Only a missing list is empty; anything else that cannot be read stops the caller
    /// before it changes anything, since writing a list built from it would drop the records it holds.
    private func load() throws -> [SystemDataArchiveRecord] {
        let data: Data
        do { data = try Data(contentsOf: manifest) } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            throw SystemDataArchiveError.manifestUnreadable(path: manifest.path, reason: error.localizedDescription)
        }
        do { return try Self.decoder.decode([SystemDataArchiveRecord].self, from: data) } catch {
            throw SystemDataArchiveError.manifestUnreadable(path: manifest.path, reason: error.localizedDescription)
        }
    }

    /// Writes the list, keeping the one it replaces beside it (`<name>.previous.json`) so a bad write can be undone.
    private func save(_ records: [SystemDataArchiveRecord]) throws {
        try FileManager.default.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: manifest.path) {
            try Data(contentsOf: manifest).write(to: Self.previousManifest(of: manifest), options: .atomic)
        }
        try Self.writeDurably(Self.encoder.encode(records), to: manifest)
    }

    /// Writes beside the file, flushes it to the disk and only then renames it over the old one: an archive's
    /// record must be on the disk before its folder is removed, and `Data.write(options: .atomic)` does not flush.
    static func writeDurably(_ data: Data, to url: URL) throws {
        func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let temporary = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent)-\(UUID().uuidString.prefix(8))", directoryHint: .notDirectory)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw failure() }
        var opened = true
        var renamed = false
        defer {
            if opened { close(descriptor) }
            if !renamed { unlink(temporary.path) }
        }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = write(descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw failure() }
                offset += count
            }
        }
        // Some file systems (SMB, FAT) do not support F_FULLFSYNC; fsync is the most they offer. Any other failure
        // is a write that did not reach the disk.
        if fcntl(descriptor, F_FULLFSYNC) != 0 {
            guard [ENOTSUP, EINVAL, ENOTTY].contains(errno), fsync(descriptor) == 0 else { throw failure() }
        }
        opened = false
        guard close(descriptor) == 0 else { throw failure() }
        guard rename(temporary.path, url.path) == 0 else { throw failure() }
        renamed = true
    }

    static func previousManifest(of manifest: URL) -> URL {
        manifest.deletingPathExtension().appendingPathExtension("previous.json")
    }

    // MARK: Archive

    /// - Parameter folder: a canonical absolute folder path measured by the scanner.
    public func archive(folder path: String, title: String) async throws -> SystemDataArchiveRecord {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard let identity = try? FileIdentity.read(folder), identity.isDirectory, !identity.isSymbolicLink,
              existingCanonicalPath(folder) == path else { throw SystemDataArchiveError.notAFolder }
        // ditto would wait forever on a named pipe, and a socket or device cannot be restored from a zip.
        if let special = TreeWalker.firstSpecialFile(under: path) { throw SystemDataArchiveError.specialFile(special) }
        let before = Self.survey(of: path)
        if let unreadable = before.unreadable { throw SystemDataArchiveError.unreadable(unreadable) }
        guard before.fingerprint.hardLinked == 0 else { throw SystemDataArchiveError.sharedFiles }
        let format: SystemDataArchiveFormat = before.hasAppleDoubleNames ? .exactNames : .appleDouble
        if format == .exactNames, let item = Self.firstItemWithMetadata(under: path) { throw SystemDataArchiveError.metadataWouldBeLost(item) }

        _ = try load()   // an unreadable list is found before anything is packed or removed

        let parent = folder.deletingLastPathComponent()
        let archives = parent.appending(path: Self.folderName, directoryHint: .isDirectory)
        if let available = availableBytes(parent), available < before.fingerprint.bytes / 2 + Self.spaceMargin { throw SystemDataArchiveError.notEnoughSpace }
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: true)

        let id = UUID().uuidString
        let final = archives.appending(path: "\(folder.lastPathComponent)-\(id.prefix(8)).zip")
        let partial = final.appendingPathExtension("partial")
        func discardPartial() { try? FileManager.default.removeItem(at: partial) }

        let packed = await run("/usr/bin/ditto", ["-c", "-k"] + format.packOptions + ["--keepParent", path, partial.path])
        guard packed.status == 0 else { discardPartial(); throw SystemDataArchiveError.toolFailed(packed.message) }
        let verified = await run("/usr/bin/unzip", ["-tq", partial.path])
        guard verified.status == 0 else { discardPartial(); throw SystemDataArchiveError.verificationFailed(verified.message) }
        if let problem = Self.listingProblem(archive: partial, format: format, expected: before.entries) {
            discardPartial()
            throw SystemDataArchiveError.verificationFailed(problem)
        }
        guard Self.survey(of: path) == before else { discardPartial(); throw SystemDataArchiveError.changedWhileArchiving }

        try FileManager.default.moveItem(at: partial, to: final)
        let size = (try? final.resourceValues(forKeys: [.fileAllocatedSizeKey]))?.fileAllocatedSize.map(Int64.init) ?? 0
        let record = SystemDataArchiveRecord(id: id, title: title, originalPath: path, archivePath: final.path,
                                             originalBytes: before.fingerprint.bytes, archiveBytes: size, createdAt: Date(), format: format)
        // The record is on the disk before the folder is touched: once removal starts the archive may be the only
        // copy, and a disk short of space is exactly when writing the record afterwards could fail. Until removal
        // ends the record is busy, so the archive cannot be deleted or restored while the folder is going away.
        busyRecords.insert(id)
        defer { busyRecords.remove(id) }
        do { try save(load() + [record]) } catch { throw Self.discardUnrecorded(final, reason: error.localizedDescription) }
        // The verified archive is kept even when removal fails: removal can stop partway (a file the person may
        // not delete), and then the archive is the only complete copy.
        let request = FileTrashRequest(url: folder, identity: identity, root: parent)
        let results = await trash.remove([request], mode: .deletePermanently)
        guard let outcome = results.first else { throw SystemDataArchiveError.folderNotFullyRemoved(String(localized: "İşlem durduruldu.")) }
        if let failure = outcome.error { throw SystemDataArchiveError.folderNotFullyRemoved(failure) }
        return record
    }

    /// The folder is untouched, so an archive without a record is only taking space.
    private static func discardUnrecorded(_ archive: URL, reason: String) -> SystemDataArchiveError {
        do { try FileManager.default.removeItem(at: archive) } catch {
            return .recordNotSaved(reason: reason, leftoverArchive: archive.path)
        }
        return .recordNotSaved(reason: reason, leftoverArchive: nil)
    }

    // MARK: Restore and delete

    public func restore(_ record: SystemDataArchiveRecord) async throws {
        guard busyRecords.insert(record.id).inserted else { throw SystemDataArchiveError.inProgress }
        defer { busyRecords.remove(record.id) }
        _ = try load()   // the record is removed from the list at the end; an unreadable list stops it first
        let target = URL(fileURLWithPath: record.originalPath)
        guard lstatIdentity(target.path) == nil else { throw SystemDataArchiveError.targetExists }
        let archive = URL(fileURLWithPath: record.archivePath)
        guard FileManager.default.fileExists(atPath: archive.path) else { throw SystemDataArchiveError.archiveUnavailable(archive.path) }
        let format = record.format ?? .appleDouble
        // Unpacked next to the archive first (same volume as the target), so a bad result never lands in place.
        let staging = archive.deletingLastPathComponent().appending(path: ".restore-\(record.id.prefix(8))", directoryHint: .isDirectory)
        if lstatIdentity(staging.path) != nil { try FileManager.default.removeItem(at: staging) }   // an earlier attempt's
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        func failing(_ error: SystemDataArchiveError) -> SystemDataArchiveError {
            try? FileManager.default.removeItem(at: staging)   // only the unpacked copy; the archive stays
            return error
        }

        // Every entry's checksum first: ditto unpacks a corrupted entry without complaint.
        let checked = await run("/usr/bin/unzip", ["-tq", archive.path])
        guard checked.status == 0 else { throw failing(.verificationFailed(checked.message)) }
        let result = await run("/usr/bin/ditto", ["-x", "-k"] + format.unpackOptions + [archive.path, staging.path])
        guard result.status == 0 else { throw failing(.toolFailed(result.message)) }
        let name = target.lastPathComponent
        let unpacked = staging.appending(path: name, directoryHint: .isDirectory)
        let survey = Self.survey(of: unpacked.path)
        guard (try? FileManager.default.contentsOfDirectory(atPath: staging.path)) == [name], survey.unreadable == nil else {
            throw failing(.verificationFailed(String(localized: "Açılan klasör arşivin listesiyle tutmuyor.")))
        }
        if let problem = Self.listingProblem(archive: archive, format: format, expected: survey.entries) { throw failing(.verificationFailed(problem)) }
        guard renamex_np(unpacked.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            let error = errno
            throw failing(error == EEXIST ? .targetExists : .toolFailed(String(cString: strerror(error))))
        }
        rmdir(staging.path)   // empty now; a leftover empty hidden folder is harmless and reused next time

        try save(load().filter { $0.id != record.id })
        do { try FileManager.default.removeItem(at: archive) } catch {
            throw SystemDataArchiveError.archiveNotRemoved(path: archive.path, reason: error.localizedDescription)
        }
    }

    /// Gives the space up for good: the archive goes and the folder is not coming back. A record is only taken off
    /// the list without its archive when the archive is known to be gone (deleted or moved by hand) from a disk that
    /// is connected; when that is not certain (a disk that is not connected, a folder that cannot be read) the
    /// record is kept, since the archive may be the only copy of the folder.
    public func deleteArchive(_ record: SystemDataArchiveRecord) throws {
        guard !busyRecords.contains(record.id) else { throw SystemDataArchiveError.inProgress }
        let stored = try load()
        var info = stat()
        if lstat(record.archivePath, &info) == 0 {
            try FileManager.default.removeItem(atPath: record.archivePath)
        } else if errno != ENOENT || !Self.volumeIsConnected(record.archivePath) {
            throw SystemDataArchiveError.archiveUnavailable(record.archivePath)
        }
        try save(stored.filter { $0.id != record.id })
    }

    /// Takes a record off the list when its archive is already gone, and never deletes a file: the archive may
    /// have come back (its disk reconnected) since the list was read.
    public func removeRecord(_ record: SystemDataArchiveRecord) throws {
        guard !busyRecords.contains(record.id) else { throw SystemDataArchiveError.inProgress }
        let stored = try load()
        var info = stat()
        guard lstat(record.archivePath, &info) != 0 else { throw SystemDataArchiveError.archiveStillExists(record.archivePath) }
        guard errno == ENOENT, Self.volumeIsConnected(record.archivePath) else {
            throw SystemDataArchiveError.archiveUnavailable(record.archivePath)
        }
        try save(stored.filter { $0.id != record.id })
    }

    /// Archive paths are canonical, so one on another disk starts with `/Volumes/<name>`, which is a mount point
    /// (another device than `/Volumes`) only while that disk is connected; a folder left there after a disk went
    /// away does not count. Any other path is on the startup disk.
    static func volumeIsConnected(_ path: String) -> Bool {
        let components = URL(fileURLWithPath: path).pathComponents
        guard components.count > 2, components[1] == "Volumes" else { return true }
        var volume = stat(), volumes = stat()
        guard stat("/Volumes/\(components[2])", &volume) == 0, stat("/Volumes", &volumes) == 0 else { return false }
        return volume.st_dev != volumes.st_dev
    }

    // MARK: Survey

    struct Fingerprint: Equatable {
        var files = 0
        var bytes: Int64 = 0
        var newestModification: Int64 = 0
        var hardLinked = 0
    }

    struct Listed: Equatable {
        let kind: ZipDirectoryEntry.Kind
        let size: Int64
    }

    /// What must not change between packing and removing, and what the archive must list.
    struct Survey: Equatable {
        var fingerprint = Fingerprint()
        /// Every item by its path relative to the folder's parent, the way `ditto --keepParent` stores it.
        var entries: [String: Listed] = [:]
        /// A name ditto's default format would read as AppleDouble metadata: `._*` or `__MACOSX`.
        var hasAppleDoubleNames = false
        /// The first part that could not be read; nothing can be verified then.
        var unreadable: String?
    }

    static func survey(of path: String) -> Survey {
        var result = Survey()
        let name = (path as NSString).lastPathComponent
        let started = TreeWalker.walk(path) { entry in
            let key = name + entry.path.dropFirst(path.count)
            if entry.level > 0, let last = entry.path.split(separator: "/").last, last.hasPrefix("._") || last == "__MACOSX" {
                result.hasAppleDoubleNames = true
            }
            switch entry.kind {
            case .file:
                result.fingerprint.files += 1
                result.fingerprint.bytes += entry.allocatedBytes
                result.fingerprint.newestModification = max(result.fingerprint.newestModification, entry.modified)
                if entry.links > 1 { result.fingerprint.hardLinked += 1 }
                result.entries[key] = Listed(kind: .file, size: entry.logicalBytes)
            case .symlink:
                result.fingerprint.files += 1
                result.entries[key] = Listed(kind: .symlink, size: entry.logicalBytes)
            case .directory: result.entries[key] = Listed(kind: .directory, size: 0)
            case .other: result.entries[key] = Listed(kind: .other, size: 0)
            case .unreadable: result.unreadable = result.unreadable ?? entry.path
            case .directoryPost: break
            }
            return .proceed
        }
        if !started { result.unreadable = path }
        return result
    }

    /// Why the archive's listing does not match `expected`, or nil when it does. In `.appleDouble` archives the
    /// `__MACOSX/` entries are ditto's metadata, not part of the folder.
    static func listingProblem(archive: URL, format: SystemDataArchiveFormat, expected: [String: Listed]) -> String? {
        guard let entries = try? ZipDirectory.entries(of: archive) else { return String(localized: "Arşivin içerik listesi okunamadı.") }
        var listed: [String: Listed] = [:]
        for entry in entries {
            if format == .appleDouble, entry.path == "__MACOSX" || entry.path.hasPrefix("__MACOSX/") { continue }
            guard listed.updateValue(Listed(kind: entry.kind, size: entry.kind == .directory ? 0 : entry.size), forKey: entry.path) == nil else {
                return String(localized: "Arşivdeki liste klasörle tutmuyor: \(entry.path)")
            }
        }
        guard let first = Set(listed.keys).union(expected.keys).sorted().first(where: { listed[$0] != expected[$0] }) else { return nil }
        return String(localized: "Arşivdeki liste klasörle tutmuyor: \(first)")
    }

    /// Extended attributes a restored folder can do without: set by macOS itself and rewritten as files are used.
    static let disposableAttributes: Set<String> = ["com.apple.provenance", "com.apple.lastuseddate#PS"]

    /// The first item carrying an extended attribute (other than ``disposableAttributes``), a resource fork or an
    /// ACL: what `.exactNames` would not keep.
    static func firstItemWithMetadata(under path: String) -> String? {
        var found: String?
        TreeWalker.walk(path) { entry in
            guard entry.kind == .file || entry.kind == .symlink || entry.kind == .directory else { return .proceed }
            if hasMetadata(entry.path) { found = entry.path; return .stop }
            return .proceed
        }
        return found
    }

    private static func hasMetadata(_ path: String) -> Bool {
        let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        if length < 0 { return true }   // unknown counts as present: fail closed
        if length > 0 {
            var buffer = [CChar](repeating: 0, count: length)
            let read = listxattr(path, &buffer, length, XATTR_NOFOLLOW)
            guard read >= 0 else { return true }
            let names = buffer.prefix(read).split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
            if names.contains(where: { !disposableAttributes.contains($0) }) { return true }
        }
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return errno != ENOENT }   // ENOENT: no ACL
        acl_free(UnsafeMutableRawPointer(acl))
        return true
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
