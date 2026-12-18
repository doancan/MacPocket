import Foundation

/// Ties a row to the drives its folders were on. Drives are mounted by name, so another drive of the same name
/// can sit at the same `/Volumes/<Name>` path when a saved report is used days later.
public enum SystemDataVolumeIdentity {
    public typealias Reader = @Sendable (String) -> String?

    /// The UUID of the volume holding `path`, read from the nearest folder that exists (a removed folder still
    /// tells which drive is mounted there); nil when no volume answers.
    public static let live: Reader = { path in
        var url = URL(fileURLWithPath: path)
        while true {
            if let uuid = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString { return uuid }
            guard url.path != "/" else { return nil }
            url = url.deletingLastPathComponent()
        }
    }

    /// Why `item` must not be removed now: one of its folders is on another drive than the scan saw, or a
    /// folder on an external drive cannot be tied to the drive it was scanned on. Nil when every folder is
    /// where it was.
    static func refusal(for item: SystemDataItem, volumeID: Reader) -> SystemDataRemovalError? {
        guard let scanned = item.volumeIDs, scanned.count == item.paths.count else {
            // A report saved before drives were recorded: the startup disk cannot be swapped, a drive can.
            return item.paths.contains(where: isOnExternalMount) ? .driveNotVerified : nil
        }
        for (path, id) in zip(item.paths, scanned) {
            guard let now = volumeID(path) else { return .driveNotVerified }
            if now != id { return .driveChanged }
        }
        return nil
    }

    static func isOnExternalMount(_ path: String) -> Bool { path.hasPrefix("/Volumes/") }
}
