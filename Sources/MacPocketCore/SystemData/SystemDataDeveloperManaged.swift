import Foundation

/// Data that the Developer page removes, not Disk Temizleyici (ADR 0016). Disk Temizleyici still measures it, so
/// the totals stay true, but shows such a row with its size and a link and never offers it for removal:
///
/// - Simulator device data. Each device is reset or deleted on its own in Geliştirici › Simülatörler; an
///   "erase every device" row would be a second, coarser way to lose the same app data.
/// - The old copy of a tool moved to the developer disk. Geliştirici › Depolama Yeri deletes it only after
///   proving the tool uses the drive's copy, and its undo depends on the copy being kept until then.
///
/// One rewrite serves the scan and a restored saved report, so a report written before this rule cannot bring
/// back a removable row.
public enum SystemDataDeveloperManaged {
    static let simulatorDevicesID = "simulator.devices"

    static var simulatorsHint: String {
        String(localized: "Geliştirici › Simülatörler’de aygıtları tek tek sıfırla ya da sil.")
    }

    static var oldCopyHint: String {
        String(localized: "Bu klasör, harici diske taşınan bir aracın eski kopyası. Geliştirici › Depolama Yeri’nden silinir.")
    }

    /// `item` as Disk Temizleyici may show it, given the old copies the Storage Location records keep.
    public static func shownOnly(_ item: SystemDataItem, keptOldCopies: [String]) -> SystemDataItem {
        guard item.isRemovable else { return item }
        if item.id == simulatorDevicesID { return managed(item, by: .developerSimulators, hint: simulatorsHint) }
        if SystemDataScanner.touches(item, Set(keptOldCopies)) {
            return managed(item, by: .developerStorageLocation, hint: oldCopyHint)
        }
        return item
    }

    static func managed(_ item: SystemDataItem, by page: SystemDataManagingPage, hint: String) -> SystemDataItem {
        SystemDataItem(id: item.id, group: item.group, title: item.title, detail: item.detail, safety: .manual,
                       regeneration: item.regeneration, paths: item.paths, sizeBytes: item.sizeBytes, lastActivity: item.lastActivity,
                       action: .manual(hint: hint), busyBundleIDs: item.busyBundleIDs, sizeKnown: item.sizeKnown,
                       projectPath: item.projectPath, managedBy: page)
    }
}
