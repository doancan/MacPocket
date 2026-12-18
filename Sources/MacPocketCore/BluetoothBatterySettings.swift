import Foundation

/// An accessory remembered while it is away: its stable ID (the normalized Bluetooth address, or
/// "logitech:<name>" for a Logitech device the Bluetooth list doesn't show), and what to call it.
public struct BluetoothDeviceReference: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var kind: BluetoothBatteryDevice.Kind

    public init(id: String, name: String, kind: BluetoothBatteryDevice.Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    public init(_ device: BluetoothBatteryDevice) {
        self.init(id: device.id, name: device.name, kind: device.kind)
    }

    private enum CodingKeys: String, CodingKey { case id, name, kind }

    /// An unknown kind (written by a later version) becomes `.other` instead of dropping the entry.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try container.decode(String.self, forKey: .id),
                  name: (try? container.decodeIfPresent(String.self, forKey: .name)) ?? "",
                  kind: (try? container.decodeIfPresent(BluetoothBatteryDevice.Kind.self, forKey: .kind)) ?? .other)
    }
}

/// The Bluetooth battery module's own settings: the low-battery alert, its threshold (which also colors the
/// menu bar item and the lists) and the accessories the user hid. The single stored copy lives in the app's
/// `BluetoothBatteryService`.
public struct BluetoothBatterySettings: Codable, Equatable, Sendable {
    public static let storageKey = "MacPocket.bluetoothBattery.settings"
    public static let thresholdChoices = [10, 15, 20, 30]
    public static let defaultThreshold = 20
    /// A reported device is reported again only after it was charged this many points above the threshold.
    public static let rearmMargin = 10
    /// Up to this many points above the threshold a level reads as a warning (orange).
    public static let warningMargin = 15
    /// Bounds a hand-edited or corrupt list.
    public static let maximumHiddenDevices = 64

    public var lowBatteryAlerts: Bool
    /// Always one of `thresholdChoices`.
    public var threshold: Int {
        didSet { threshold = Self.validThreshold(threshold) }
    }
    public private(set) var hiddenDevices: [BluetoothDeviceReference]

    public init(lowBatteryAlerts: Bool = true, threshold: Int = defaultThreshold, hiddenDevices: [BluetoothDeviceReference] = []) {
        self.lowBatteryAlerts = lowBatteryAlerts
        self.threshold = Self.validThreshold(threshold)
        self.hiddenDevices = Self.validHidden(hiddenDevices)
    }

    public var rearmLevel: Int { threshold + Self.rearmMargin }

    public func isHidden(_ id: String) -> Bool { hiddenDevices.contains { $0.id == id } }

    public mutating func setHidden(_ hidden: Bool, _ device: BluetoothDeviceReference) {
        hiddenDevices.removeAll { $0.id == device.id }
        if hidden { hiddenDevices = Self.validHidden(hiddenDevices + [device]) }
    }

    /// How a level reads against the threshold: red at or below it, orange up to `warningMargin` above.
    public func level(for percent: Int) -> MenuBarLevel {
        if percent <= threshold { return .critical }
        return percent <= threshold + Self.warningMargin ? .warning : .normal
    }

    /// The nearest offered choice (the lower one on a tie).
    static func validThreshold(_ value: Int) -> Int {
        thresholdChoices.min { abs($0 - value) < abs($1 - value) } ?? defaultThreshold
    }

    static func validHidden(_ devices: [BluetoothDeviceReference]) -> [BluetoothDeviceReference] {
        var seen: Set<String> = []
        let unique = devices.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        // The newest entries win, so hiding one more device past the limit still takes effect.
        return Array(unique.suffix(maximumHiddenDevices))
    }

    private enum CodingKeys: String, CodingKey { case lowBatteryAlerts, threshold, hiddenDevices }

    /// Missing, malformed or out-of-range fields fall back to defaults, so settings written by earlier versions
    /// (which also carried `showInMenuBar`) keep their alert and threshold.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hidden = (try? container.decodeIfPresent([LenientReference].self, forKey: .hiddenDevices))?.compactMap(\.reference) ?? []
        self.init(lowBatteryAlerts: (try? container.decodeIfPresent(Bool.self, forKey: .lowBatteryAlerts)) ?? true,
                  threshold: (try? container.decodeIfPresent(Int.self, forKey: .threshold)) ?? Self.defaultThreshold,
                  hiddenDevices: hidden)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(lowBatteryAlerts, forKey: .lowBatteryAlerts)
        try container.encode(threshold, forKey: .threshold)
        try container.encode(hiddenDevices, forKey: .hiddenDevices)
    }

    /// One unreadable entry drops only itself, not the whole list.
    private struct LenientReference: Decodable {
        let reference: BluetoothDeviceReference?
        init(from decoder: Decoder) throws { reference = try? BluetoothDeviceReference(from: decoder) }
    }
}

/// The accessories that count: hidden ones are listed in the settings but left out of the menu bar value,
/// the lowest-battery pick and the notifications.
public enum BluetoothBatterySelection {
    public static func visible(_ devices: [BluetoothBatteryDevice], settings: BluetoothBatterySettings) -> [BluetoothBatteryDevice] {
        devices.filter { !settings.isHidden($0.id) }
    }

    /// The pinned accessory while it is connected and visible, otherwise the visible one that runs out first.
    static func shown(_ devices: [BluetoothBatteryDevice], settings: BluetoothBatterySettings, pinnedID: String)
        -> (device: BluetoothBatteryDevice, pinned: Bool)? {
        let visible = visible(devices, settings: settings)
        if !pinnedID.isEmpty, let pinned = visible.first(where: { $0.id == pinnedID }) { return (pinned, true) }
        let lowest = visible.compactMap { device in device.levels.lowest.map { (device, $0) } }.min { $0.1 < $1.1 }
        return lowest.map { ($0.0, false) }
    }
}

/// When the slower sources are read again.
public enum BluetoothRefreshSchedule {
    /// The registry levels and the menu bar item.
    public static let interval: TimeInterval = 60
    public static let profilerMaxAge: TimeInterval = 600
    /// While an accessory only the profiler reports (AirPods, a Logitech device) is listed.
    public static let unregisteredMaxAge: TimeInterval = 180
    /// When someone opens the list (the panel or the Stats Bar).
    public static let onDemandMaxAge: TimeInterval = 60
    public static let logitechMaxAge: TimeInterval = 300

    /// The registry gives Magic accessories live, but nothing else: AirPods coming and going or a Logitech device
    /// being named show up only in the slower profiler, which is read sooner while such a device is listed and
    /// when someone looks.
    public static func profilerDue(lastProfile: Date?, now: Date, addressesChanged: Bool, forced: Bool,
                                   hasUnregisteredDevices: Bool, onDemand: Bool) -> Bool {
        guard !forced, !addressesChanged, let lastProfile else { return true }
        let maxAge = onDemand ? onDemandMaxAge : hasUnregisteredDevices ? unregisteredMaxAge : profilerMaxAge
        return now.timeIntervalSince(lastProfile) > maxAge
    }

    /// HID++ talks to the device itself, so a reading is kept five minutes. While Input Monitoring is missing the
    /// reader stops before opening anything, so it asks every time and picks up a newly granted permission.
    public static func logitechDue(lastRead: Date?, needsPermission: Bool, forced: Bool, now: Date) -> Bool {
        guard !forced, !needsPermission, let lastRead else { return true }
        return now.timeIntervalSince(lastRead) > logitechMaxAge
    }
}

/// What a refresh asked for while another one was running wants from the read that follows it: a forced profiler
/// read (a permission was granted) or an on-demand one (someone opened the list).
public struct BluetoothPendingRefresh: Equatable, Sendable {
    public var forceProfile = false
    public var onDemand = false

    public init(forceProfile: Bool = false, onDemand: Bool = false) {
        self.forceProfile = forceProfile
        self.onDemand = onDemand
    }

    public mutating func add(forceProfile: Bool, onDemand: Bool) {
        self.forceProfile = self.forceProfile || forceProfile
        self.onDemand = self.onDemand || onDemand
    }

    /// The read to run next, if any, and clears it.
    public mutating func take() -> Self? {
        guard forceProfile || onDemand else { return nil }
        defer { self = Self() }
        return self
    }
}

// MARK: - Presentation

extension BluetoothBatteryDevice.Levels {
    public enum Part: Sendable { case main, left, right, batteryCase }

    /// What a list shows: AirPods' sides and case, or the single level (with a case when one reports it).
    public var parts: [(part: Part, level: Int)] {
        let sides: [(Part, Int?)] = left != nil || right != nil ? [(.left, left), (.right, right)] : [(.main, main)]
        return (sides + [(.batteryCase, batteryCase)]).compactMap { part, level in level.map { (part, $0) } }
    }
}

extension BluetoothBatteryDevice.Levels.Part {
    /// The short title a list puts before the level; empty for the single main level.
    public var title: String {
        switch self {
        case .main: ""
        case .left: String(localized: "Sol")
        case .right: String(localized: "Sağ")
        case .batteryCase: String(localized: "Kutu")
        }
    }

    /// "Sol %80"; the single main level is just "%80".
    public func spoken(_ percent: String) -> String {
        switch self {
        case .main: percent
        case .left: String(localized: "Sol \(percent)")
        case .right: String(localized: "Sağ \(percent)")
        case .batteryCase: String(localized: "Kutu \(percent)")
        }
    }
}

extension BluetoothBatteryDevice {
    /// "%42, şarj oluyor, düşük" for VoiceOver: every level, then the states the colors and symbols show.
    public func spokenValue(settings: BluetoothBatterySettings) -> String {
        let levels = levels.parts.map { part, level in part.spoken(MenuBarFormatter.percent(Double(level), decimals: false)) }
        var words = levels.isEmpty ? [String(localized: "Pil bilgisi alınamıyor")] : levels
        if charging { words.append(String(localized: "şarj oluyor")) } else if wired { words.append(String(localized: "kabloyla bağlı")) }
        if let lowest = self.levels.lowest, settings.level(for: lowest) == .critical { words.append(String(localized: "düşük")) }
        if settings.isHidden(id) { words.append(String(localized: "gizli")) }
        return words.joined(separator: ", ")
    }
}
