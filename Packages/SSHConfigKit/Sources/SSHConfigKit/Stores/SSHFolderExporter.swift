import Foundation

public struct SSHExportResult: Equatable, Sendable {
    /// The new folder holding the copy.
    public let folder: URL
    /// Copied files, relative to the folder, sorted.
    public let files: [String]
    /// Entries the backup lacks (symlinked folders, unreadable or too large files), relative to the source, sorted; a
    /// config or known_hosts used from outside it by its full path. Sockets, FIFOs and devices hold nothing to back up
    /// and are not listed.
    public let skipped: [String]
}

public enum SSHExportError: Error, Equatable, Sendable {
    case sourceMissing(String)
    /// The chosen folder is inside the folder being copied.
    case destinationInsideSource
}

/// Copies `~/.ssh` into a new private folder (0700, every file 0600) that `SSHImporter` can restore from.
/// Symlinked files are copied as their contents (a config kept in dotfiles comes along); sockets, FIFOs and
/// symlinked folders are skipped. Nothing outside the new folder is written, and nothing is ever replaced.
public struct SSHFolderExporter: Sendable {
    public static let folderPrefix = "ssh-backup-"
    private static let maxDepth = 8
    private static let maxFileSize = 16 << 20

    private let source: URL
    private let configFile: URL?
    private let knownHostsFile: URL?
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - configFile, knownHostsFile: the files the app manages when they live outside `source` (a custom
    ///     path). The config then becomes the backup's `config`; the known_hosts entries are merged into the
    ///     backup's `known_hosts`. Files inside `source` are copied with it anyway.
    public init(source: URL, configFile: URL? = nil, knownHostsFile: URL? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.source = source
        self.configFile = configFile
        self.knownHostsFile = knownHostsFile
        self.now = now
    }

    public func export(into parent: URL) throws -> SSHExportResult {
        let sourcePath = source.resolvingSymlinksInPath().standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourcePath, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw SSHExportError.sourceMissing(source.path)
        }
        let parentPath = parent.resolvingSymlinksInPath().standardizedFileURL.path
        guard parentPath != sourcePath, !parentPath.hasPrefix(sourcePath + "/") else {
            throw SSHExportError.destinationInsideSource
        }
        let folder = try makeFolder(in: parent)
        var files: [String] = []
        var skipped: [String] = []
        try copyContents(of: URL(filePath: sourcePath), to: folder, relative: "", depth: 0, files: &files, skipped: &skipped)
        try addOutsideFiles(to: folder, sourcePath: sourcePath, files: &files, skipped: &skipped)
        return SSHExportResult(folder: folder, files: files.sorted(), skipped: skipped.sorted())
    }

    /// `ssh-backup-<yyyyMMdd-HHmmss>` (local time), `_2`, `_3` … when taken; created exclusively, mode 0700.
    private func makeFolder(in parent: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = Self.folderPrefix + formatter.string(from: now())
        var name = base
        var counter = 2
        while true {
            let url = parent.appending(path: name, directoryHint: .isDirectory)
            if mkdir(url.path, 0o700) == 0 {
                guard chmod(url.path, 0o700) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                return url
            }
            guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            name = "\(base)_\(counter)"
            counter += 1
        }
    }

    private func copyContents(of directory: URL, to target: URL, relative: String, depth: Int,
                              files: inout [String], skipped: inout [String]) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        for name in names where !name.hasPrefix(".sshcm-") && name != ".DS_Store" {
            let item = directory.appending(path: name)
            let path = relative.isEmpty ? name : relative + "/" + name
            var info = stat()
            guard lstat(item.path, &info) == 0 else { skipped.append(path); continue }
            if Self.isSpecialFile(item) { continue }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                guard depth < Self.maxDepth else { skipped.append(path); continue }
                let sub = target.appending(path: name, directoryHint: .isDirectory)
                guard mkdir(sub.path, 0o700) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                try copyContents(of: item, to: sub, relative: path, depth: depth + 1, files: &files, skipped: &skipped)
            case S_IFREG, S_IFLNK:
                // A symlink is copied only when it ends at a regular file (RegularFile refuses anything else).
                guard let data = try? RegularFile.read(item, limit: Self.maxFileSize + 1), data.count <= Self.maxFileSize else {
                    skipped.append(path)
                    continue
                }
                try Self.writeNew(data, to: target.appending(path: name))
                files.append(path)
            default:
                continue
            }
        }
    }

    /// A socket (ControlMaster, an agent's), FIFO or device, or a link to one.
    private static func isSpecialFile(_ url: URL) -> Bool {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return false }
        return ![S_IFDIR, S_IFREG].contains(info.st_mode & S_IFMT)
    }

    /// A config or known_hosts the app uses from outside `source`: what restoring must bring back. One that is there
    /// but cannot be read is named in `skipped`.
    private func addOutsideFiles(to folder: URL, sourcePath: String, files: inout [String], skipped: inout [String]) throws {
        func outside(_ url: URL?) -> URL? {
            guard let url else { return nil }
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            return path.hasPrefix(sourcePath + "/") ? nil : url
        }
        func contents(of url: URL) -> Data? {
            if let data = try? RegularFile.read(url, limit: Self.maxFileSize + 1), data.count <= Self.maxFileSize { return data }
            if (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil { skipped.append(url.path) }
            return nil
        }
        if let config = outside(configFile), let data = contents(of: config) {
            let target = folder.appending(path: "config")
            unlink(target.path)   // the copy of ~/.ssh/config just made in our own new folder
            try Self.writeNew(data, to: target)
            if !files.contains("config") { files.append("config") }
        }
        if let known = outside(knownHostsFile), let data = contents(of: known) {
            let target = folder.appending(path: "known_hosts")
            let ours = (try? RegularFile.read(target, limit: Self.maxFileSize)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let merged = KnownHostsMerge.appending(KnownHostsMerge.linesToAdd(from: String(decoding: data, as: UTF8.self), into: ours), to: ours)
            unlink(target.path)
            try Self.writeNew(Data(merged.utf8), to: target)
            if !files.contains("known_hosts") { files.append("known_hosts") }
        }
    }

    /// Creates the file exclusively with mode 0600 from the start; never follows or replaces anything.
    private static func writeNew(_ data: Data, to url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            guard fchmod(fd, 0o600) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            unlink(url.path)
            throw error
        }
    }
}
