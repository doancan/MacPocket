import Foundation

@MainActor private let pocketByteFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .binary
    formatter.allowsNonnumericFormatting = false
    return formatter
}()

/// Disk and file sizes: macOS (Finder, System Settings) reports them in decimal units. Memory keeps
/// `pocketBytes`.
@MainActor private let pocketDiskByteFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowsNonnumericFormatting = false
    return formatter
}()

@MainActor
package func pocketDiskBytes(_ value: UInt64) -> String {
    pocketDiskByteFormatter.string(fromByteCount: Int64(clamping: value))
}

@MainActor
package func pocketDiskBytes(_ value: Int64) -> String {
    pocketDiskByteFormatter.string(fromByteCount: max(0, value))
}

@MainActor
package func pocketBytes(_ value: UInt64) -> String {
    pocketByteFormatter.string(fromByteCount: Int64(clamping: value))
}

@MainActor
package func pocketBytes(_ value: Int64) -> String {
    pocketByteFormatter.string(fromByteCount: max(0, value))
}

package func pocketDuration(_ seconds: Double) -> String {
    let minutes = Int(max(0, seconds) / 60)
    let days = minutes / 1440, hours = (minutes % 1440) / 60, rest = minutes % 60
    if days > 0 { return hours > 0 ? String(localized: "\(days) gün \(hours) sa") : String(localized: "\(days) gün") }
    if hours > 0 { return rest > 0 ? String(localized: "\(hours) sa \(rest) dk") : String(localized: "\(hours) sa") }
    return String(localized: "\(rest) dk")
}
