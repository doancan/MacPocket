import Foundation

/// The one thing MacPocket may do without being asked item by item: remove Safe items. Drawn as narrowly as
/// the confirmation dialog allows: nothing marked Review, nothing that needs an administrator password,
/// nothing whose owning app is open, and never an item whose size is unknown.
public enum SystemDataAutoClean {
    /// `unattended`: the weekly clean and Shortcuts run with nobody looking, so they keep to the known catalog
    /// rows; every other app's own cache folder (found by name, possibly tens of gigabytes) waits for a person.
    public static func eligible(_ items: [SystemDataItem], runningBundleIDs: Set<String> = [], unattended: Bool = false,
                                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> [SystemDataItem] {
        items.filter { item in
            guard isSafeCandidate(item), !(unattended && item.group == .appCaches), item.busyBundleIDs.allSatisfy({ !runningBundleIDs.contains($0) }) else { return false }
            let preview = SystemDataRemovalPlanner.preview(items: [item], mode: .deletePermanently, home: home, temporaryDirectory: temporaryDirectory)
            return !(preview.lines.first?.requiresAdministrator ?? true)
        }
    }

    /// What "the Safe items" means wherever they are picked together ("Güvenlileri Seç", one tap, the weekly
    /// clean): Safe, removable, with a known size. The Trash is Safe to empty but never emptied as part of
    /// them, because what it holds does not come back.
    public static func isSafeCandidate(_ item: SystemDataItem) -> Bool {
        item.safety == .safe && item.isRemovable && item.sizeKnown && item.sizeBytes > 0 && item.group != .trash
    }

    /// A weekly clean is due once seven days have passed since the last one (or there never was one).
    public static func isDue(lastRun: Date?, now: Date = Date()) -> Bool {
        guard let lastRun else { return true }
        return now.timeIntervalSince(lastRun) >= 7 * 86_400
    }
}
