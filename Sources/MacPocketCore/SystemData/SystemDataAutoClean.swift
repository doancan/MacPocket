import Foundation

/// Why a Safe row is left out of a one-tap clean.
public enum SystemDataCleanBlock: Equatable, Sendable {
    /// An app's own cache folder, found by name (offline media, downloaded browsers): only a person picks it.
    case pickByHand
    /// Part of it is outside the home folder; removing it would ask for a password.
    case needsPassword
    /// Its owning app is open; it is cleaned once the app is closed.
    case appOpen(bundleID: String)
}

/// The one thing MacPocket may do without being asked item by item: remove Safe items. Drawn as narrowly as
/// the confirmation dialog allows: nothing marked Review, nothing that needs an administrator password,
/// nothing whose owning app is open, never an item whose size is unknown, and never an app's own cache
/// folder. Every one-tap clean (the button, the weekly clean, Shortcuts) uses this one rule.
public enum SystemDataAutoClean {
    public static func eligible(_ items: [SystemDataItem], runningBundleIDs: Set<String> = [],
                                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> [SystemDataItem] {
        items.filter { item in
            isSafeCandidate(item) && block(for: item, runningBundleIDs: runningBundleIDs, home: home, temporaryDirectory: temporaryDirectory) == nil
        }
    }

    /// Why a Safe candidate is not part of a one-tap clean, or nil when it is. One reason per row, the one that
    /// still holds after the others are gone: closing an app does not make a row need no password.
    public static func block(for item: SystemDataItem, runningBundleIDs: Set<String>,
                             home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> SystemDataCleanBlock? {
        if item.group == .appCaches { return .pickByHand }
        let preview = SystemDataRemovalPlanner.preview(items: [item], mode: .deletePermanently, home: home, temporaryDirectory: temporaryDirectory)
        if preview.lines.first?.requiresAdministrator ?? true { return .needsPassword }
        if let open = item.busyBundleIDs.first(where: runningBundleIDs.contains) { return .appOpen(bundleID: open) }
        return nil
    }

    /// Runs a one-tap clean with nobody watching (the weekly clean, Shortcuts): no password dialog may appear,
    /// so whatever needs one fails instead.
    public static func removeUnattended(_ items: [SystemDataItem], remover: SystemDataRemover, mode: RemovalMode) async -> [SystemDataRemovalOutcome] {
        await remover.remove(items, mode: mode, administratorPrompt: nil)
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
