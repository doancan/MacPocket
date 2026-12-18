import Foundation

/// When the startup disk runs low, developer caches are often the largest thing that can live elsewhere: the
/// Overview suggests Storage Location, which only plans; nothing moves until the person confirms a move there.
public enum DeveloperStorageSuggestion {
    /// The startup disk is as full as the Overview and the health report call a warning (same thresholds), and the
    /// developer disk is not away: while it is away its tools write to the Mac and moving more cannot help.
    public static func applies(startupAvailableBytes: Int64, startupTotalBytes: Int64, status: DeveloperStorageStatus) -> Bool {
        if case .away = status { return false }
        return SystemHealth.diskLevel(availableBytes: startupAvailableBytes, totalBytes: startupTotalBytes) != .normal
    }

    /// The tools to name first: those with a measured size above zero, largest first.
    public static func largest(_ sizes: [DeveloperStorageTool: Int64], limit: Int = 3) -> [DeveloperStorageTool] {
        sizes.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .prefix(limit).map(\.key)
    }
}
