import Foundation

/// Finds items of an archive that would replace each other. Whether two names are the same is the volume's decision
/// (letter case, Unicode form), so names that could be are tried out on it with empty files.
enum ArchiveNameClash {
    /// `folder` is an empty folder on the destination's volume.
    static func check(_ items: [ArchiveListing.Item], in folder: URL) throws {
        let groups = Dictionary(grouping: items.map { (path: $0.paths[0], isFolder: $0.kind == .folder) }, by: { likeness($0.path) })
        for (number, group) in groups.values.filter({ $0.count > 1 }).enumerated() {
            let trial = folder.appendingPathComponent(String(number), isDirectory: true)
            try FileManager.default.createDirectory(at: trial, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: trial) }
            var placed: [(path: String, isFolder: Bool, id: ino_t)] = []
            for item in group {
                try Task.checkCancellation()
                let path = trial.path + "/" + item.path
                if let id = identifier(of: path), let first = placed.first(where: { $0.id == id }) {
                    // Folders are merged; anything else would be replaced.
                    guard first.isFolder, item.isFolder else { throw ArchiveExtractionError.clashingNames(first.path, item.path) }
                    continue
                }
                let parent = item.isFolder ? path : (path as NSString).deletingLastPathComponent
                // A name the volume refuses fails in the reader too.
                guard (try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)) != nil,
                      item.isFolder || FileManager.default.createFile(atPath: path, contents: nil),
                      let id = identifier(of: path) else { continue }
                placed.append((item.path, item.isFolder, id))
            }
        }
    }

    /// Equal for all names any volume could take for the same, and for some that none does.
    private static func likeness(_ path: String) -> String {
        path.decomposedStringWithCompatibilityMapping.uppercased().lowercased()
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func identifier(of path: String) -> ino_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_ino : nil
    }
}
