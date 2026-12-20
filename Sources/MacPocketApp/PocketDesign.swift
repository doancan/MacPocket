import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import MacPocketShared

// MARK: - Icons

// MARK: - Formatting

/// See `AppLocale.current`: the app language with the user's region, shared with the core formatters.
let pocketLocale: Locale = AppLocale.current

/// The "Boyut birimi" choice (Stats Bar › Genel) for network rates and transferred data on every surface, so the
/// menu bar, Overview and the traffic page print the same number. Disk sizes stay decimal like Finder's.
@MainActor var pocketBinaryUnits: Bool { MenuBarSettingsStore.shared.preferences.binaryUnits }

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
func pocketDiskBytes(_ value: UInt64) -> String {
    pocketDiskByteFormatter.string(fromByteCount: Int64(clamping: value))
}

@MainActor
func pocketDiskBytes(_ value: Int64) -> String {
    pocketDiskByteFormatter.string(fromByteCount: max(0, value))
}

@MainActor
func pocketBytes(_ value: UInt64) -> String {
    pocketByteFormatter.string(fromByteCount: Int64(clamping: value))
}

@MainActor
func pocketBytes(_ value: Int64) -> String {
    pocketByteFormatter.string(fromByteCount: max(0, value))
}

func pocketPercent(_ value: Double, decimals: Bool = false) -> String {
    MenuBarFormatter.percentValue(value, fractionDigits: decimals ? 1 : 0)
}

/// A process's per-core CPU sample in the scale chosen in Settings → Monitoring.
func pocketProcessCPU(_ perCorePercent: Double, scale: ProcessCPUScale = .load(from: .standard)) -> String {
    pocketPercent(scale.value(perCorePercent, logicalCPUCount: ProcessInfo.processInfo.activeProcessorCount), decimals: true)
}

/// Human description of `ProcessInfo.ThermalState` names produced by the core.
func pocketThermalTitle(_ state: String?) -> String {
    switch state {
    case "nominal": String(localized: "Normal")
    case "fair": String(localized: "Hafif yüksek")
    case "serious": String(localized: "Yüksek")
    case "critical": String(localized: "Kritik")
    case nil: "—"
    default: String(localized: "Bilinmiyor")
    }
}

func pocketThermalTone(_ state: String?) -> PocketTone {
    PocketTone(status: StatusScale.thermal(state))
}

extension PocketTone {
    /// A `StatusScale` level as a tone: normal reads as success, an unknown reading as neutral.
    init(status level: MenuBarLevel?, normal: PocketTone = .success) {
        switch level {
        case .critical: self = .critical
        case .warning: self = .warning
        case .normal: self = normal
        case nil: self = .neutral
        }
    }
}

/// What a disk's `StatusScale` level means in words, so colour is never the only signal; nil when normal.
func pocketDiskLevelNote(_ level: MenuBarLevel?) -> String? {
    switch level {
    case .warning: String(localized: "yer azalıyor")
    case .critical: String(localized: "yer çok az")
    case .normal, nil: nil
    }
}

/// A generic level in words for VoiceOver; nil when normal or unknown.
func pocketLevelNote(_ level: MenuBarLevel?) -> String? {
    switch level {
    case .warning: String(localized: "uyarı")
    case .critical: String(localized: "kritik")
    case .normal, nil: nil
    }
}

/// A bar or ring in its own colour until its reading reaches a `StatusScale` warning or critical level.
func pocketStatusColor(_ level: MenuBarLevel?, tint: Color) -> Color {
    PocketTone(status: level, normal: .neutral) == .neutral ? tint : PocketTone(status: level).color
}

/// The kind of link the Mac reaches the network over, as the menu bar and Overview name it.
func pocketLinkTitle(_ link: ConnectivitySnapshot.Link?) -> String {
    switch link ?? ConnectivitySnapshot.Link.none {
    case .wifi: "Wi-Fi"
    case .ethernet: "Ethernet"
    case .other: String(localized: "Diğer")
    case .none: String(localized: "Yok")
    }
}

func pocketPowerSourceTitle(_ source: String?) -> String {
    switch source {
    case "AC Power": String(localized: "Priz")
    case "Battery Power": String(localized: "Pil")
    case "UPS Power": "UPS"
    case nil, "unknown": String(localized: "Bilinmiyor")
    case let value?: value
    }
}

func pocketDuration(_ seconds: Double) -> String {
    let minutes = Int(max(0, seconds) / 60)
    let days = minutes / 1440, hours = (minutes % 1440) / 60, rest = minutes % 60
    if days > 0 { return hours > 0 ? String(localized: "\(days) gün \(hours) sa") : String(localized: "\(days) gün") }
    if hours > 0 { return rest > 0 ? String(localized: "\(hours) sa \(rest) dk") : String(localized: "\(hours) sa") }
    return String(localized: "\(rest) dk")
}

// Note: never apply `.clipShape` to a container holding a Table/List/NSScrollView. It forces the whole
// scrolled content into an offscreen mask (measured: +230 MB GPU memory on the Applications table).
// Use a stroked overlay for the rounded frame instead.

