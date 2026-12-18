import Foundation

/// The one set of limits that turns a reading into normal, warning or critical. The health verdict, the
/// Overview, every page and the menu bar's default thresholds read from here, so the same disk or battery is
/// never orange on one screen and fine on another. A menu bar item's own limits, once the person sets them,
/// apply to that item only.
///
/// Limits are inclusive: a disk 90 % full is already a warning, a battery at 20 % too.
public enum StatusScale {
    public struct Limits: Sendable, Equatable {
        public let warning: Double
        public let critical: Double

        /// Battery charge and Wi-Fi signal get worse as they fall: their critical limit is below the warning one.
        public var lowerIsWorse: Bool { critical < warning }

        public func level(_ value: Double) -> MenuBarLevel {
            if lowerIsWorse { return value <= critical ? .critical : value <= warning ? .warning : .normal }
            return value >= critical ? .critical : value >= warning ? .warning : .normal
        }
    }

    /// Startup-disk fullness in percent, with purgeable space counted as free, as Finder shows it.
    public static let diskUsedPercent = Limits(warning: 90, critical: 95)
    /// Swap in use, in bytes: a little swap is normal, gigabytes mean the Mac is short of memory.
    public static let swapBytes = Limits(warning: Double(2 << 30), critical: Double(8 << 30))
    /// Memory written to swap, bytes per second over the last minute. Swap in use rarely shrinks until its owners
    /// quit, so the health verdict looks at swapping going on now: 1 MB/s for a minute means real paging.
    public static let swapOutBytesPerSecond = Limits(warning: Double(1 << 20), critical: Double(10 << 20))
    /// Hottest sensor, °C. Apple silicon runs warm under load; these mark heat worth a look, not normal work.
    public static let temperatureCelsius = Limits(warning: 80, critical: 95)
    /// Battery charge, percent.
    public static let batteryPercent = Limits(warning: 20, critical: 10)
    /// Wi-Fi signal, dBm.
    public static let wifiRSSI = Limits(warning: -70, critical: -80)

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical. Any other value is not one the
    /// kernel defines; nil, like no reading at all.
    public static func memoryPressure(_ level: Int?) -> MenuBarLevel? {
        switch level {
        case 1: .normal
        case 2: .warning
        case 4: .critical
        default: nil
        }
    }

    public static func memoryPressureTitle(_ level: Int?) -> String {
        switch memoryPressure(level) {
        case .normal: String(localized: "Normal")
        case .warning: String(localized: "Uyarı")
        case .critical: String(localized: "Kritik")
        case nil: String(localized: "Bilinmiyor")
        }
    }

    /// `ProcessInfo.ThermalState` names as the system monitor reports them; nil for anything else.
    public static func thermal(_ state: String?) -> MenuBarLevel? {
        switch state?.lowercased() {
        case "nominal": .normal
        case "fair": .warning
        case "serious", "critical": .critical
        default: nil
        }
    }
}
