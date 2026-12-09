import Foundation

/// What undoing a move would leave behind on the drive: undo points the setting back at the old copy that was
/// kept, and anything the tool wrote to the drive after the move exists only there. Read-only; nothing here
/// copies or deletes.
public enum DeveloperStorageDriveOnlyData: Equatable, Sendable {
    /// A top-level entry of the drive copy that the kept copy lacks or that changed after the move.
    public struct Item: Equatable, Sendable {
        public let name: String
        public let bytes: Int64

        public init(name: String, bytes: Int64) {
            self.name = name
            self.bytes = bytes
        }
    }

    /// Both copies were read completely; the items, largest first, exist only on the drive. Empty means the
    /// drive copy holds nothing written after the move.
    case checked([Item])
    /// The comparison did not finish (drive away, unreadable folder, out of time); nothing is claimed.
    case unknown

    public static let defaultTimeout: TimeInterval = 15

    /// Finder's view settings, not the tool's data.
    static let ignoredNames: Set<String> = [".DS_Store"]

    /// Compares the top-level entries of `driveFolder` with `keptFolder`. An entry counts as drive-only when the
    /// kept copy has no entry of that name, or when anything inside it (folders included, so additions and
    /// removals count too) was modified after `movedAt`. Any read error or passing `deadline` gives `.unknown`.
    /// - Parameter ignoring: top-level names left out of the comparison (parts an undo copies back itself).
    public static func find(driveFolder: String, keptFolder: String, movedAt: Date, deadline: Date, ignoring: Set<String> = [],
                            now: () -> Date = { Date() }) -> DeveloperStorageDriveOnlyData {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: driveFolder, isDirectory: &isFolder), isFolder.boolValue,
              let driveNames = try? files.contentsOfDirectory(atPath: driveFolder) else { return .unknown }
        let keptNames: Set<String>
        if files.fileExists(atPath: keptFolder) {
            guard let names = try? files.contentsOfDirectory(atPath: keptFolder) else { return .unknown }
            keptNames = Set(names)
        } else {
            keptNames = []
        }
        var items: [Item] = []
        for name in driveNames.sorted() where !ignoredNames.contains(name) && !ignoring.contains(name) {
            guard let tree = summary(of: URL(fileURLWithPath: driveFolder).appending(path: name), deadline: deadline, now: now) else {
                return .unknown
            }
            if !keptNames.contains(name) || tree.latestChange > movedAt { items.append(Item(name: name, bytes: tree.bytes)) }
        }
        return .checked(items.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) })
    }

    private struct TreeSummary {
        var latestChange: Date
        var bytes: Int64
    }

    private static let keys: Set<URLResourceKey> = [.contentModificationDateKey, .totalFileAllocatedSizeKey, .isDirectoryKey]

    /// The newest modification date and the allocated size of `url` and everything inside it, without
    /// following links. Nil when anything could not be read or the deadline passed.
    private static func summary(of url: URL, deadline: Date, now: () -> Date) -> TreeSummary? {
        guard now() < deadline, let values = try? url.resourceValues(forKeys: keys), let changed = values.contentModificationDate else {
            return nil
        }
        var summary = TreeSummary(latestChange: changed, bytes: Int64(values.totalFileAllocatedSize ?? 0))
        guard values.isDirectory == true else { return summary }
        var failed = false
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                                        errorHandler: { _, _ in
                                                            failed = true
                                                            return false
                                                        }) else { return nil }
        for case let child as URL in walk {
            guard now() < deadline, let values = try? child.resourceValues(forKeys: keys), let changed = values.contentModificationDate else {
                return nil
            }
            summary.latestChange = max(summary.latestChange, changed)
            summary.bytes += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return failed ? nil : summary
    }
}
