import Foundation

/// The temporary folder of one extraction, on the volume the result goes to so that the last step is a rename.
///
/// A locked file in it says that its MacPocket still runs. The lock ends with the process, so a folder a crash left
/// behind is recognized, and removed, by the next extraction that goes to the same place.
final class StagingFolder {
    static let ownerFileName = "macpocket-extraction.lock"
    private static let hiddenPrefix = ".MacPocket-"

    let url: URL
    let contents: URL
    /// Where names are tried out, see `ArchiveNameClash`.
    let trials: URL
    private let owner: Int32

    init(for destination: URL) throws {
        let files = FileManager.default
        let system = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        if let system, Self.volume(of: system) == Self.volume(of: destination) {
            url = system
            Self.removeAbandoned(in: system.deletingLastPathComponent())
        } else {
            // Some network volumes have no temporary folder of their own.
            if let system { try? files.removeItem(at: system) }
            url = destination.appendingPathComponent(Self.hiddenPrefix + UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: url, withIntermediateDirectories: false)
            Self.removeAbandoned(in: destination)
        }
        contents = url.appendingPathComponent("contents", isDirectory: true)
        trials = url.appendingPathComponent("names", isDirectory: true)
        owner = Self.markOwned(url)
        do {
            for folder in [contents, trials] { try files.createDirectory(at: folder, withIntermediateDirectories: false) }
        } catch {
            remove()
            throw error
        }
    }

    deinit { if owner >= 0 { close(owner) } }

    func remove() { Self.remove(url) }

    /// Puts the locked file into `folder` and returns its descriptor. macOS creates a file first and locks it after, so
    /// it gets the name another MacPocket looks for only once it is locked. Where locks do not work the name is left
    /// out (-1), and the folder is never taken for abandoned.
    static func markOwned(_ folder: URL) -> Int32 {
        let unnamed = folder.appendingPathComponent(ownerFileName + ".new").path
        let lock = open(unnamed, O_CREAT | O_EXCL | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        if lock >= 0 { _ = rename(unnamed, folder.appendingPathComponent(ownerFileName).path) }
        return lock
    }

    /// Removes the folders in `parent` whose MacPocket is gone.
    static func removeAbandoned(in parent: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        // The names macOS and `init` give these folders.
        for name in names where name.hasPrefix("NSIRD_") || name.hasPrefix(hiddenPrefix) {
            let folder = parent.appendingPathComponent(name, isDirectory: true)
            let lock = open(folder.appendingPathComponent(ownerFileName).path, O_RDWR | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
            guard lock >= 0 else { continue }
            remove(folder)
            close(lock)
        }
    }

    private static func remove(_ folder: URL) {
        if (try? FileManager.default.removeItem(at: folder)) != nil { return }
        // Folders extracted without write permission keep their contents until it is given back.
        try? ExtractedTree(root: folder).makeWritable()
        try? FileManager.default.removeItem(at: folder)
    }

    private static func volume(of url: URL) -> dev_t? {
        var info = stat()
        return stat(url.path, &info) == 0 ? info.st_dev : nil
    }
}
