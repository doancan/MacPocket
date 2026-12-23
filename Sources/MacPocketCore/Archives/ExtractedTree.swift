import Foundation

/// Files that came out of an archive, walked without following links.
struct ExtractedTree {
    let root: URL

    func writtenBytes() -> Int64 {
        var total: Int64 = 0
        // Hard links share one file's contents.
        var counted: Set<ino_t> = []
        // Items appear and get renamed while the reader works; what cannot be read now counts at the next reading.
        try? walk { _, info, _ in
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 || counted.insert(info.st_ino).inserted else { return }
            let (sum, overflow) = total.addingReportingOverflow(info.st_size)
            total = overflow ? .max : sum
        }
        return total
    }

    func makeWritable() throws { try walk(preparing: true) { _, _, _ in } }

    /// The reader's own success is not enough: every listed item has to be there, with its kind and size, and nothing
    /// that was not listed.
    func verify(against listing: ArchiveListing) throws {
        var files = 0
        try walk(preparing: true) { _, info, _ in
            if info.st_mode & S_IFMT != S_IFDIR { files += 1 }
        }
        var listedFiles = 0
        for item in listing.items {
            try Task.checkCancellation()
            if item.kind != .folder { listedFiles += 1 }
            let isThere = item.paths.contains { path in
                var info = stat()
                guard lstat(root.path + "/" + path, &info) == 0 else { return false }
                switch item.kind {
                case .folder: return info.st_mode & S_IFMT == S_IFDIR
                case .link: return info.st_mode & S_IFMT == S_IFLNK
                case .hardLink: return info.st_mode & S_IFMT == S_IFREG
                case .file: return info.st_mode & S_IFMT == S_IFREG && info.st_size == item.byteCount
                }
            }
            guard isThere else { throw ArchiveExtractionError.damaged }
        }
        guard files == listedFiles else { throw ArchiveExtractionError.damaged }
    }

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
