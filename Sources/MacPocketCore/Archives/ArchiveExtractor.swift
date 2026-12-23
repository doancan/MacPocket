import Foundation

/// Extracts a RAR archive with the system's own reader, `/usr/bin/bsdtar`, in a process of its own.
///
/// Everything is extracted into a temporary folder on the destination's volume, checked there, and moved into place
/// with one rename, so the destination never holds a part of an archive.
public struct ArchiveExtractor: Sendable {
    public struct Progress: Equatable, Sendable {
        public var writtenBytes: Int64
        public var totalBytes: Int64

        public init(writtenBytes: Int64, totalBytes: Int64) {
            self.writtenBytes = writtenBytes
            self.totalBytes = totalBytes
        }

        public var fraction: Double { totalBytes > 0 ? min(1, Double(writtenBytes) / Double(totalBytes)) : 0 }
    }

    public typealias CommandRunner = @Sendable (_ path: String, _ arguments: [String], _ timeout: TimeInterval,
                                                _ environment: [String: String]) async throws -> BoundedProcess.Result

    static let listTimeout: TimeInterval = 60 * 60
    static let extractTimeout: TimeInterval = 12 * 60 * 60
    /// Left free on the disk, so an archive never fills it.
    static let reservedBytes: Int64 = 500_000_000
    /// How far the written bytes may pass the listed ones before the archive counts as lying about its size.
    static let sizeTolerance: Int64 = 16_000_000

    private let run: CommandRunner
    private let freeBytes: @Sendable (URL) -> Int64?
    private let waitForNextReading: @Sendable () async throws -> Void

    public init(run: @escaping CommandRunner = { try await BoundedProcess.run($0, $1, timeout: $2, environment: $3) },
                freeBytes: @escaping @Sendable (URL) -> Int64? = ArchiveExtractor.availableBytes,
                waitForNextReading: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(400)) }) {
        self.run = run
        self.freeBytes = freeBytes
        self.waitForNextReading = waitForNextReading
    }

    /// Returns the item placed in `destination`. Throws `ArchiveExtractionError`.
    public func extract(_ archive: URL, into destination: URL,
                        progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> URL {
        do {
            return try await extractChecked(archive, into: destination, progress: progress)
        } catch {
            throw Task.isCancelled ? .cancelled : Self.extractionError(error)
        }
    }

    private func extractChecked(_ archive: URL, into destination: URL,
                                progress: @escaping @Sendable (Progress) -> Void) async throws -> URL {
        let parts = try RARVolumeSet.resolve(archive)
        let volumes = parts.map(\.url)
        try Self.checkWritable(destination)
        let staging = try StagingFolder(for: destination)
        defer { staging.remove() }

        let source = try Source(volumes: volumes, staging: staging.url)
        let listing = try await list(source)
        let archiveBytes = volumes.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        guard !listing.isSuspicious(archiveBytes: archiveBytes) else { throw ArchiveExtractionError.suspiciousSize }
        let needed = listing.diskBytes + Self.reservedBytes
        if let free = freeBytes(destination), free < needed { throw ArchiveExtractionError.notEnoughSpace(needed: needed) }

        try RARVolumeSet.verifyStoredFiles(parts)
        try await unpack(source, listing: listing, into: staging.contents, progress: progress)
        try Task.checkCancellation()

        let items = try FileManager.default.contentsOfDirectory(atPath: staging.contents.path)
        guard let first = items.first else { throw ArchiveExtractionError.damaged }
        // One top-level item is placed as it is, so its links may not leave the item itself.
        let single = items.count == 1 ? staging.contents.appendingPathComponent(first) : nil
        try ExtractedTree(root: single ?? staging.contents).secure(quarantine: Self.quarantine(of: volumes))
        try Task.checkCancellation()
        return try Self.place(single ?? staging.contents,
                              named: single == nil ? ArchivePlacement.folderName(forArchive: archive.lastPathComponent) : first,
                              in: destination)
    }

    // MARK: Reader

    /// What bsdtar reads: the archive's file, or the parts of a multi-part archive one after the other on its standard
    /// input. libarchive reads such a stream like the files opened together, except that it needs at least 512 bytes
    /// after the start of a RAR5 part to find it: `padding` follows a last part that is shorter.
    private struct Source {
        private static let paddingBytes = 4_096
        private let files: [String]

        init(volumes: [URL], staging: URL) throws {
            guard volumes.count > 1 else { files = volumes.map(\.path); return }
            let padding = staging.appendingPathComponent("padding")
            try Data(count: Self.paddingBytes).write(to: padding)
            files = volumes.map(\.path) + [padding.path]
        }

        /// The shell gets the paths as arguments and never as part of the script.
        func command(_ arguments: [String]) -> (path: String, arguments: [String]) {
            guard files.count > 1 else { return ("/usr/bin/bsdtar", arguments + ["-f", files[0]]) }
            let script = #"count=$1; shift; reader=("${@:1:$count}"); shift "$count"; /bin/cat -- "$@" | /usr/bin/bsdtar "${reader[@]}" -f -"#
            return ("/bin/bash", ["-c", script, "bsdtar", String(arguments.count)] + arguments + files)
        }
    }

    /// Without a UTF-8 locale bsdtar cannot write names such as `Çalışma.txt`.
    private static let environment = ["PATH": "/usr/bin:/bin", "LC_CTYPE": "en_US.UTF-8"]

    private func list(_ source: Source) async throws -> ArchiveListing {
        let command = source.command(["-t", "-v", "--numeric-owner"])
        let result = try await run(command.path, command.arguments, Self.listTimeout, Self.environment)
        guard result.status == 0 else { throw Self.readerError(result.errorOutput) }
        return try ArchiveListing(output: result.output)
    }

    /// Runs the reader and measures what it writes, for the progress and to stop an archive that unpacks more than it
    /// listed.
    private func unpack(_ source: Source, listing: ArchiveListing, into folder: URL,
                        progress: @escaping @Sendable (Progress) -> Void) async throws {
        // bsdtar refuses absolute paths, `..` and writing through links by default; what the archive says about
        // owners, permissions beyond the umask, flags and attributes is left out.
        let command = source.command(["-x", "-C", folder.path, "--no-same-owner", "--no-same-permissions", "--no-acls",
                                      "--no-xattrs", "--no-fflags", "--no-mac-metadata"])
        let run = run, waitForNextReading = waitForNextReading
        let total = listing.contentBytes
        let measure: @Sendable () throws -> Void = {
            let written = ExtractedTree(root: folder).writtenBytes()
            guard written <= total + Self.sizeTolerance else { throw ArchiveExtractionError.suspiciousSize }
            progress(Progress(writtenBytes: written, totalBytes: total))
        }
        let result = try await withThrowingTaskGroup(of: BoundedProcess.Result?.self) { group in
            group.addTask { try await run(command.path, command.arguments, Self.extractTimeout, Self.environment) }
            group.addTask {
                while true {
                    try await waitForNextReading()
                    try measure()
                }
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        guard let result else { throw ArchiveExtractionError.damaged }
        guard result.status == 0 else {
            if result.errorOutput.contains("No space left on device") {
                throw ArchiveExtractionError.notEnoughSpace(needed: listing.diskBytes + Self.reservedBytes)
            }
            throw Self.readerError(result.errorOutput)
        }
        try measure()
    }

    private static func readerError(_ message: String) -> ArchiveExtractionError {
        let text = message.lowercased()
        if text.contains("encrypt") { return .passwordProtected }
        return ["unsupported", "not supported", "no support", "unavailable"].contains(where: text.contains) ? .unsupported : .damaged
    }

    // MARK: Destination

    /// Creates and removes a hidden folder: macOS answers permission questions about protected folders such as
    /// Downloads only when something is written.
    private static func checkWritable(_ destination: URL) throws {
        let probe = destination.appendingPathComponent(".MacPocket-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: false)
        } catch CocoaError.fileWriteOutOfSpace {
            throw ArchiveExtractionError.notEnoughSpace(needed: reservedBytes)
        } catch {
            throw ArchiveExtractionError.destinationNotWritable
        }
        try? FileManager.default.removeItem(at: probe)
    }

    /// Never overwrites: a name taken in the meantime is passed over for the next free one.
    private static func place(_ item: URL, named name: String, in destination: URL) throws -> URL {
        let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        while true {
            let free = ArchivePlacement.freeName(name, isFolder: values.isDirectory == true && values.isPackage != true) {
                // Unlike `fileExists`, also true for a link whose target is gone.
                (try? FileManager.default.attributesOfItem(atPath: destination.appendingPathComponent($0).path)) != nil
            }
            let target = destination.appendingPathComponent(free, isDirectory: values.isDirectory == true)
            if renamex_np(item.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            switch errno {
            case EEXIST: continue
            case ENOTSUP, EINVAL:
                // A file system without the exclusive rename: this one checks first.
                try FileManager.default.moveItem(at: item, to: target)
                return target
            case EACCES, EPERM, EROFS: throw ArchiveExtractionError.destinationNotWritable
            default: throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    public static func availableBytes(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else { return nil }
        // External and network volumes report no capacity for important usage.
        return max(values.volumeAvailableCapacityForImportantUsage ?? 0, Int64(values.volumeAvailableCapacity ?? 0))
    }

    private static func quarantine(of volumes: [URL]) -> [UInt8]? {
        volumes.lazy.compactMap { FileQuarantine.read(from: $0.path) }.first
    }

    private static func extractionError(_ error: Error) -> ArchiveExtractionError {
        switch error {
        case let error as ArchiveExtractionError: error
        case BoundedProcess.Failure.timedOut: .timedOut
        case BoundedProcess.Failure.cancelled, is CancellationError: .cancelled
        case CocoaError.fileWriteOutOfSpace: .notEnoughSpace(needed: reservedBytes)
        case CocoaError.fileWriteNoPermission, CocoaError.fileWriteVolumeReadOnly: .destinationNotWritable
        default: .damaged
        }
    }
}

/// The temporary folder of one extraction, on the volume the result goes to so that the last step is a rename.
private struct StagingFolder {
    let url: URL
    let contents: URL

    init(for destination: URL) throws {
        let files = FileManager.default
        let system = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        if let system, Self.volume(of: system) == Self.volume(of: destination) {
            url = system
        } else {
            // Some network volumes have no temporary folder of their own.
            if let system { try? files.removeItem(at: system) }
            url = destination.appendingPathComponent(".MacPocket-\(UUID().uuidString)", isDirectory: true)
            try files.createDirectory(at: url, withIntermediateDirectories: false)
        }
        contents = url.appendingPathComponent("contents", isDirectory: true)
        try files.createDirectory(at: contents, withIntermediateDirectories: false)
    }

    func remove() {
        if (try? FileManager.default.removeItem(at: url)) != nil { return }
        // Folders extracted without write permission keep their contents until it is given back.
        try? ExtractedTree(root: url).makeWritable()
        try? FileManager.default.removeItem(at: url)
    }

    private static func volume(of url: URL) -> dev_t? {
        var info = stat()
        return stat(url.path, &info) == 0 ? info.st_dev : nil
    }
}

/// Files that came out of an archive, walked without following links.
private struct ExtractedTree {
    let root: URL

    func writtenBytes() -> Int64 {
        var total: Int64 = 0
        // Items appear and get renamed while the reader works; what cannot be read now counts at the next reading.
        try? walk { _, info, _ in
            if info.st_mode & S_IFMT == S_IFREG { total += info.st_size }
        }
        return total
    }

    func makeWritable() throws { try walk(preparing: true) { _, _, _ in } }

    /// Refuses links that lead out of the root, lets the person open and delete everything, and marks it as downloaded
    /// when the archive was.
    func secure(quarantine: [UInt8]?) throws {
        try walk(preparing: true) { path, info, depth in
            try Task.checkCancellation()
            switch info.st_mode & S_IFMT {
            case S_IFLNK:
                let target = try FileManager.default.destinationOfSymbolicLink(atPath: path)
                // The root itself has no folder inside the tree to be resolved from.
                guard depth >= 0, ArchivePathSafety.linkStaysInside(target: target, depth: depth) else {
                    throw ArchiveExtractionError.unsafeContents
                }
            case S_IFREG, S_IFDIR:
                if let quarantine { try FileQuarantine.write(quarantine, to: path) }
            default:
                throw ArchiveExtractionError.unsafeContents
            }
        }
    }

    /// `depth` is the number of folders between the root and the item; the root's own is -1.
    private func walk(preparing: Bool = false, _ visit: (_ path: String, _ info: stat, _ depth: Int) throws -> Void) throws {
        var pending = [(path: root.path, depth: -1)]
        while let (path, depth) = pending.popLast() {
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            let isFolder = info.st_mode & S_IFMT == S_IFDIR
            if preparing, isFolder || info.st_mode & S_IFMT == S_IFREG {
                let needed = isFolder ? S_IRWXU : S_IRUSR | S_IWUSR
                if info.st_mode & needed != needed, chmod(path, info.st_mode & 0o777 | needed) != 0 {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
            try visit(path, info, depth)
            guard isFolder else { continue }
            let names: [String]
            do { names = try FileManager.default.contentsOfDirectory(atPath: path) } catch {
                // Only while the reader is still writing may a folder be out of reach.
                if preparing { throw error }
                continue
            }
            pending += names.map { (path + "/" + $0, depth + 1) }
        }
    }
}

/// The mark macOS puts on downloaded files, which makes Gatekeeper check what is opened.
enum FileQuarantine {
    private static let attribute = "com.apple.quarantine"

    static func read(from path: String) -> [UInt8]? {
        let size = getxattr(path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var value = [UInt8](repeating: 0, count: size)
        let count = getxattr(path, attribute, &value, size, 0, 0)
        return count > 0 ? Array(value.prefix(count)) : nil
    }

    static func write(_ value: [UInt8], to path: String) throws {
        // A volume without extended attributes cannot keep the mark on any file, the archive included.
        guard setxattr(path, attribute, value, value.count, 0, XATTR_NOFOLLOW) == 0 || errno == ENOTSUP else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
