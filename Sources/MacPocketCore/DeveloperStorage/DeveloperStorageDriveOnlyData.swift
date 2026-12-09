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

    /// Why a comparison did not finish.
    public enum UnknownReason: Error, Equatable, Sendable {
        /// The recorded drive is not mounted, or not at a path that confirms its UUID.
        case driveAway
        /// The time limit passed before both copies were read.
        case timedOut
        /// This path could not be read, or a file's size could not be read.
        case unreadable(String)

        public var explanation: String {
            switch self {
            case .driveAway: String(localized: "disk takılı değil")
            case .timedOut: String(localized: "süre doldu")
            case .unreadable(let path): String(localized: "\((path as NSString).abbreviatingWithTildeInPath) okunamadı")
            }
        }
    }

    /// Both copies were read completely; the items, largest first, exist only on the drive. Empty means the
    /// drive copy holds nothing written after the move.
    case checked([Item])
    /// The comparison did not finish; nothing is claimed.
    case unknown(UnknownReason)

    public static let defaultTimeout: TimeInterval = 15

    /// Finder's view settings, not the tool's data.
    static let ignoredNames: Set<String> = [".DS_Store"]

    /// Compares the top-level entries of `driveFolder` with `keptFolder`. An entry counts as drive-only when the
    /// kept copy has no entry of that name, or when anything inside it (folders included, so additions and
    /// removals count too) was modified after `movedAt`. Any read error or passing `deadline` gives `.unknown`.
    /// - Parameter ignoring: top-level names left out of the comparison (parts an undo copies back itself).
    public static func find(driveFolder: String, keptFolder: String, movedAt: Date, deadline: Date, ignoring: Set<String> = [],
                            now: () -> Date = { Date() }) -> DeveloperStorageDriveOnlyData {
        do {
            let files = FileManager.default
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: driveFolder, isDirectory: &isFolder), isFolder.boolValue else {
                throw UnknownReason.unreadable(driveFolder)
            }
            let driveNames = try names(in: driveFolder)
            let keptNames: Set<String> = files.fileExists(atPath: keptFolder) ? Set(try names(in: keptFolder)) : []
            var items: [Item] = []
            for name in driveNames.sorted() where !ignoredNames.contains(name) && !ignoring.contains(name) {
                let tree = try summary(of: URL(fileURLWithPath: driveFolder).appending(path: name), deadline: deadline, now: now)
                if !keptNames.contains(name) || tree.latestChange > movedAt { items.append(Item(name: name, bytes: tree.bytes)) }
            }
            return .checked(items.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) })
        } catch let reason as UnknownReason {
            return .unknown(reason)
        } catch {
            return .unknown(.unreadable(driveFolder))
        }
    }

    private static func names(in folder: String) throws(UnknownReason) -> [String] {
        do { return try FileManager.default.contentsOfDirectory(atPath: folder) } catch { throw .unreadable(folder) }
    }

    private struct TreeSummary {
        var latestChange: Date
        var bytes: Int64
    }

    private static let keys: Set<URLResourceKey> = [.contentModificationDateKey, .totalFileAllocatedSizeKey, .isDirectoryKey,
                                                    .isRegularFileKey]

    /// The newest modification date and the allocated size of `url` and everything inside it, without
    /// following links. Throws when anything could not be read or the deadline passed.
    private static func summary(of url: URL, deadline: Date, now: () -> Date) throws(UnknownReason) -> TreeSummary {
        let (changed, bytes, isDirectory) = try read(url, deadline: deadline, now: now)
        var summary = TreeSummary(latestChange: changed, bytes: bytes)
        guard isDirectory else { return summary }
        var failure: String?
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                                        errorHandler: { failed, _ in
                                                            failure = failed.path
                                                            return false
                                                        }) else { throw .unreadable(url.path) }
        for case let child as URL in walk {
            let (changed, bytes, _) = try read(child, deadline: deadline, now: now)
            summary.latestChange = max(summary.latestChange, changed)
            summary.bytes += bytes
        }
        if let failure { throw .unreadable(failure) }
        return summary
    }

    private static func read(_ url: URL, deadline: Date, now: () -> Date) throws(UnknownReason) -> (Date, Int64, Bool) {
        guard now() < deadline else { throw .timedOut }
        guard let values = try? url.resourceValues(forKeys: keys), let changed = values.contentModificationDate else {
            throw .unreadable(url.path)
        }
        let bytes = try allocatedBytes(isRegularFile: values.isRegularFile == true, allocated: values.totalFileAllocatedSize, path: url.path)
        return (changed, bytes, values.isDirectory == true)
    }

    /// A file's allocated size. A regular file whose size cannot be read makes the result unknown: counting it as
    /// zero would understate what stays only on the drive. Folders and links carry no size of their own.
    static func allocatedBytes(isRegularFile: Bool, allocated: Int?, path: String) throws(UnknownReason) -> Int64 {
        if let allocated { return Int64(allocated) }
        guard !isRegularFile else { throw .unreadable(path) }
        return 0
    }
}
