import Foundation

/// The note for a low-space clean that could not run.
public enum SystemDataLowSpaceNotice {
    /// History id of the note that the low-space clean did not run.
    public static let incompleteScanRecordID = "autoClean.lowSpace"

    public static var incompleteLowSpaceScan: String {
        String(localized: "Disk dolmak üzere; tarama tamamlanamadığı için otomatik temizlik yapılmadı.")
    }
}
