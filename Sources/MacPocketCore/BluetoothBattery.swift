import Foundation

/// A connected Bluetooth accessory and its battery, merged from the I/O Registry (Magic keyboards, trackpads,
/// mice) and `system_profiler SPBluetoothDataType` (names, kinds, and AirPods' left/right/case levels).
public struct BluetoothBatteryDevice: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case keyboard, trackpad, mouse, headphones, other }

    public struct Levels: Equatable, Sendable {
        public var main: Int?
        public var left: Int?
        public var right: Int?
        public var batteryCase: Int?
        public init(main: Int? = nil, left: Int? = nil, right: Int? = nil, batteryCase: Int? = nil) {
            self.main = main
            self.left = left
            self.right = right
            self.batteryCase = batteryCase
        }
        public var isEmpty: Bool { main == nil && left == nil && right == nil && batteryCase == nil }
        /// The level that runs out first; the case only counts when nothing else is known.
        public var lowest: Int? { [main, left, right].compactMap { $0 }.min() ?? batteryCase }
    }

    /// Normalized "64:A5:C3:F1:7B:96".
    public let address: String
    public var name: String
    public var kind: Kind
    public var levels: Levels
    public var charging = false
    /// Connected by its cable (USB); `charging` is true only while the battery is not yet full.
    public var wired = false
    /// The level couldn't be read (e.g. a Logitech device before Input Monitoring is allowed).
    public var levelUnavailable: Bool { levels.isEmpty }

    public var id: String { address }

    public init(address: String, name: String, kind: Kind, levels: Levels, charging: Bool = false) {
        self.address = address
        self.name = name
        self.kind = kind
        self.levels = levels
        self.charging = charging
    }
}

/// A Logitech device's battery read over HID++, by product name.
public typealias LogitechReading = (name: String, kind: BluetoothBatteryDevice.Kind, reading: HIDPPBattery.Reading)
/// A Logitech device found in one pass; `reading` is nil when it did not answer in time.
public typealias LogitechProbe = (name: String, kind: BluetoothBatteryDevice.Kind, reading: HIDPPBattery.Reading?)

/// A paired accessory that is not connected now; it can be connected from MacPocket.
public struct BluetoothPairedDevice: Identifiable, Equatable, Sendable {
    /// Normalized (upper case, colons) like `BluetoothBatteryDevice.address`.
    public var address: String
    public var name: String
    public var kind: BluetoothBatteryDevice.Kind
    public var id: String { address }

    public init(address: String, name: String, kind: BluetoothBatteryDevice.Kind) {
        self.address = address
        self.name = name
        self.kind = kind
    }
}

public enum BluetoothBatteryParser {
    /// "64-a5-c3-f1-7b-96" and "64:A5:C3:F1:7B:96" → "64:A5:C3:F1:7B:96".
    public static func normalize(_ address: String) -> String {
        address.uppercased().replacingOccurrences(of: "-", with: ":")
    }

    public static func kind(minorType: String?) -> BluetoothBatteryDevice.Kind {
        let type = (minorType ?? "").lowercased()
        if type.contains("keyboard") { return .keyboard }
        if type.contains("trackpad") { return .trackpad }
        if type.contains("mouse") { return .mouse }
        if type.contains("headphone") || type.contains("headset") || type.contains("earbud") { return .headphones }
        return .other
    }

    /// "85%", "%85", "85 %" (with any space, as the user's number format writes it) or 85 → 85, clamped to 0…100.
    static func percent(_ value: Any?) -> Int? {
        let number: Int?
        if let text = value as? String {
            number = text.firstMatch(of: /-?\d+/).flatMap { Int($0.output) }
        } else {
            number = (value as? NSNumber)?.intValue
        }
        return number.map { min(100, max(0, $0)) }
    }

    /// Connected devices from `system_profiler -json SPBluetoothDataType`, with any battery levels it
    /// reports.
    public static func connectedDevices(fromSystemProfiler data: Data) -> [BluetoothBatteryDevice] {
        entries(in: data, list: "device_connected").map { name, address, info in
            let levels = BluetoothBatteryDevice.Levels(main: percent(info["device_batteryLevelMain"]),
                                                       left: percent(info["device_batteryLevelLeft"]),
                                                       right: percent(info["device_batteryLevelRight"]),
                                                       batteryCase: percent(info["device_batteryLevelCase"]))
            return BluetoothBatteryDevice(address: address, name: name, kind: kind(minorType: info["device_minorType"] as? String), levels: levels)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Paired devices that are not connected now, from the same `system_profiler` output.
    public static func pairedDevices(fromSystemProfiler data: Data) -> [BluetoothPairedDevice] {
        entries(in: data, list: "device_not_connected").map { name, address, info in
            BluetoothPairedDevice(address: address, name: name, kind: kind(minorType: info["device_minorType"] as? String))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The name, normalized address and details of each device in one of the profiler's device lists.
    private static func entries(in data: Data, list: String) -> [(name: String, address: String, info: [String: Any])] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return controllers.flatMap { controller in
            (controller[list] as? [[String: Any]] ?? []).flatMap { entry in
                entry.compactMap { name, value -> (name: String, address: String, info: [String: Any])? in
                    guard let info = value as? [String: Any], let address = info["device_address"] as? String else { return nil }
                    return (name, normalize(address), info)
                }
            }
        }
    }

    /// Whether `system_profiler` says Bluetooth is turned off (`controller_state` "attrib_off"); false when it does
    /// not say, so an unknown state never claims Bluetooth is off.
    public static func isTurnedOff(fromSystemProfiler data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]], !controllers.isEmpty else { return false }
        return controllers.allSatisfy {
            ($0["controller_properties"] as? [String: Any])?["controller_state"] as? String == "attrib_off"
        }
    }

    /// Paired devices the profiler lists as not connected, by normalized address: an accessory on its cable is
    /// a USB device, listed only here, under the name the user gave it.
    public static func pairedNames(fromSystemProfiler data: Data) -> [String: (name: String, kind: BluetoothBatteryDevice.Kind)] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        var names: [String: (name: String, kind: BluetoothBatteryDevice.Kind)] = [:]
        for controller in controllers {
            for entry in controller["device_not_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let info = value as? [String: Any], let address = info["device_address"] as? String else { continue }
                    names[normalize(address)] = (name, kind(minorType: info["device_minorType"] as? String))
                }
            }
        }
        return names
    }

    /// Fills in levels read over HID++ by product name ("MX Master"): Logitech's Bluetooth HID interface
    /// doesn't carry the Bluetooth address. Devices the profiler didn't list are added.
    public static func merge(_ devices: [BluetoothBatteryDevice], logitech: [LogitechReading]) -> [BluetoothBatteryDevice] {
        var result = devices
        for (entry, index) in zip(logitech, matches(of: logitech.map(\.name), in: devices)) {
            if let index {
                result[index].levels.main = entry.reading.percent
                result[index].charging = entry.reading.charging
            } else {
                // Two unlisted devices of the same model still need IDs of their own.
                let base = "logitech:" + entry.name
                var address = base, count = 1
                while result.contains(where: { $0.address == address }) { count += 1; address = base + "#\(count)" }
                result.append(BluetoothBatteryDevice(address: address, name: entry.name, kind: entry.kind,
                                                     levels: .init(main: entry.reading.percent), charging: entry.reading.charging))
            }
        }
        return result
    }

    /// The device each HID++ product name belongs to, one device per name: the same name, else one name containing
    /// the other. Two mice of the same model take the two listed devices in order.
    static func matches(of names: [String], in devices: [BluetoothBatteryDevice]) -> [Int?] {
        var claimed = Set<Int>()
        return names.map { name in
            let wanted = name.lowercased()
            let free = devices.indices.filter { !claimed.contains($0) }
            let index = free.first { devices[$0].name.lowercased() == wanted }
                ?? free.first { devices[$0].name.lowercased().contains(wanted) || wanted.contains(devices[$0].name.lowercased()) }
            if let index { claimed.insert(index) }
            return index
        }
    }

    /// HID++ names no profiled device matches; until the profiler lists them they get a "logitech:" ID.
    public static func unmatchedLogitechNames(in devices: [BluetoothBatteryDevice], logitech: [LogitechReading]) -> Set<String> {
        Set(zip(logitech, matches(of: logitech.map(\.name), in: devices)).filter { $0.1 == nil }.map(\.0.name))
    }

    /// This pass's readings, where a device that is still connected but missed its reply keeps its last reading
    /// instead of showing no level until the next read. Devices of the same name keep theirs in order.
    public static func keepingLastReadings(_ probes: [LogitechProbe], previous: [LogitechReading]) -> [LogitechReading] {
        var earlier = Dictionary(grouping: previous, by: \.name)
        return probes.compactMap { probe in
            let last = earlier[probe.name]?.first
            if last != nil { earlier[probe.name]?.removeFirst() }
            guard let reading = probe.reading ?? last?.reading else { return nil }
            return (probe.name, probe.kind, reading)
        }
    }

    /// The profiler's devices with the registry's levels filled in (the registry wins for the main level: it
    /// updates live, the profiler's snapshot may be minutes old). Registry devices the profiler doesn't list
    /// as connected (a Magic accessory on its cable shows up as a USB device) are added under the name the
    /// profiler lists for them among the paired devices, else their product's name. On the cable an accessory
    /// charges until it is full.
    public static func merge(_ devices: [BluetoothBatteryDevice], registry: [String: RegistryBattery],
                             pairedNames: [String: (name: String, kind: BluetoothBatteryDevice.Kind)] = [:]) -> [BluetoothBatteryDevice] {
        var result = devices.map { device in
            var device = device
            if let entry = registry[device.address] {
                device.levels.main = entry.level
                if entry.wired { device.wired = true; device.charging = entry.isCharging }
            }
            return device
        }
        let listed = Set(devices.map(\.address))
        for (address, entry) in registry.sorted(by: { $0.key < $1.key }) where !listed.contains(address) {
            let product = AppleAccessory.named(productID: entry.productID)
            let paired = pairedNames[address]
            var device = BluetoothBatteryDevice(address: address, name: paired?.name ?? product.name,
                                                kind: product.kind == .other ? paired?.kind ?? .other : product.kind,
                                                levels: .init(main: entry.level), charging: entry.isCharging)
            device.wired = entry.wired
            result.append(device)
        }
        return result
    }
}

/// One accessory's battery as the I/O Registry reports it.
public struct RegistryBattery: Equatable, Sendable {
    public var level: Int
    public var productID: Int
    /// Connected by cable (USB).
    public var wired: Bool
    public init(level: Int, productID: Int, wired: Bool) { self.level = level; self.productID = productID; self.wired = wired }
    /// On its cable it charges until full; at 100 % it only runs from the cable.
    public var isCharging: Bool { wired && level < 100 }
}

/// Names for Apple's Magic accessories by USB/Bluetooth product ID, for when nothing else names them.
public enum AppleAccessory {
    public static func named(productID: Int) -> (name: String, kind: BluetoothBatteryDevice.Kind) {
        switch productID {
        case 0x0265, 0x0314, 0x0324: ("Magic Trackpad", .trackpad)
        case 0x0269, 0x030D, 0x0323: ("Magic Mouse", .mouse)
        case 0x0267, 0x026C, 0x029A, 0x029C, 0x029F, 0x0320, 0x0321, 0x0322: ("Magic Keyboard", .keyboard)
        default: (String(localized: "Bluetooth aygıtı"), .other)
        }
    }
}

/// Low-battery notifications: once when a visible device that runs on its battery drops to the threshold, again
/// only after it was charged to the re-arm level. The threshold is read on every evaluation, so changing it keeps
/// what was already reported.
public struct LowBatteryAlerts: Equatable, Sendable {
    private var notified: Set<String> = []

    public init() {}

    /// The devices to notify about now.
    public mutating func evaluate(_ devices: [BluetoothBatteryDevice], settings: BluetoothBatterySettings) -> [BluetoothBatteryDevice] {
        var due: [BluetoothBatteryDevice] = []
        for device in devices {
            guard let level = device.levels.lowest else { continue }
            // Re-arming counts hidden devices too, so one charged while hidden is reported again once shown.
            if level >= settings.rearmLevel {
                notified.remove(device.id)
            } else if level <= settings.threshold, !device.charging, !settings.isHidden(device.id), !notified.contains(device.id) {
                notified.insert(device.id)
                due.append(device)
            }
        }
        return due
    }
}

// MARK: - Logitech HID++ 2.0

/// Logitech's HID++ 2.0 battery features, spoken over the device's vendor HID collection (usage page 0xFF43).
/// Bluetooth devices answer as device index 0xFF; every request is a 20-byte "long" report with ID 0x11.
public enum HIDPPBattery {
    public static let longReportID: UInt8 = 0x11
    public static let directDevice: UInt8 = 0xFF
    /// Our software ID in the low nibble of the function byte, so replies to us can be told from the device's
    /// own events.
    static let softwareID: UInt8 = 0x1

    /// Battery features, most informative first.
    public enum Feature: UInt16, CaseIterable, Sendable {
        case unifiedBattery = 0x1004
        case batteryStatus = 0x1000
        case batteryVoltage = 0x1001

        /// The function that reports the level: UnifiedBattery's get_status is function 1, the others
        /// function 0.
        var levelFunction: UInt8 { self == .unifiedBattery ? 1 : 0 }
    }

    public struct Reading: Equatable, Sendable {
        public var percent: Int
        public var charging: Bool
    }

    private static func packet(featureIndex: UInt8, function: UInt8, parameters: [UInt8] = []) -> [UInt8] {
        let head: [UInt8] = [longReportID, directDevice, featureIndex, (function << 4) | softwareID]
        return Array((head + parameters).prefix(20)) + [UInt8](repeating: 0, count: max(0, 20 - head.count - parameters.count))
    }

    /// Root (index 0) GetFeature: asks which index the device gives `feature`.
    public static func featureRequest(_ feature: Feature) -> [UInt8] {
        packet(featureIndex: 0, function: 0, parameters: [UInt8(feature.rawValue >> 8), UInt8(feature.rawValue & 0xFF)])
    }

    public static func levelRequest(_ feature: Feature, index: UInt8) -> [UInt8] {
        packet(featureIndex: index, function: feature.levelFunction)
    }

    /// Whether `reply` answers our request to `featureIndex`/`function` (and isn't the device's own
    /// notification).
    static func answers(_ reply: [UInt8], featureIndex: UInt8, function: UInt8) -> Bool {
        reply.count >= 7 && (reply[0] == longReportID || reply[0] == 0x10) && reply[1] == directDevice
            && reply[2] == featureIndex && reply[3] == (function << 4) | softwareID
    }

    /// What the device said to a request: a value, or that it can't give one (feature unsupported, error frame).
    public enum Answer<Value: Equatable & Sendable>: Equatable, Sendable {
        case value(Value)
        case refused
    }

    /// An HID++ 2.0 error frame for our request to `featureIndex`/`function`: [ID, device, 0xFF, index, function, code].
    static func isError(_ reply: [UInt8], featureIndex: UInt8, function: UInt8) -> Bool {
        reply.count >= 6 && (reply[0] == longReportID || reply[0] == 0x10) && reply[1] == directDevice && reply[2] == 0xFF
            && reply[3] == featureIndex && reply[4] == (function << 4) | softwareID
    }

    /// The answer to a GetFeature request; nil when `reply` answers something else.
    public static func featureAnswer(from reply: [UInt8]) -> Answer<UInt8>? {
        if isError(reply, featureIndex: 0, function: 0) { return .refused }
        guard answers(reply, featureIndex: 0, function: 0) else { return nil }
        return reply[4] == 0 ? .refused : .value(reply[4])
    }

    /// The answer to a level request of `feature` at `index`; nil when `reply` answers something else.
    public static func levelAnswer(from reply: [UInt8], feature: Feature, index: UInt8) -> Answer<Reading>? {
        if isError(reply, featureIndex: index, function: feature.levelFunction) { return .refused }
        guard answers(reply, featureIndex: index, function: feature.levelFunction) else { return nil }
        return reading(from: reply, feature: feature, index: index).map { .value($0) } ?? .refused
    }

    /// The feature's index from a GetFeature reply; nil when unsupported (index 0) or not our reply.
    public static func featureIndex(from reply: [UInt8]) -> UInt8? {
        guard answers(reply, featureIndex: 0, function: 0), reply[4] != 0 else { return nil }
        return reply[4]
    }

    /// The battery from a level reply of `feature` at `index`.
    public static func reading(from reply: [UInt8], feature: Feature, index: UInt8) -> Reading? {
        guard answers(reply, featureIndex: index, function: feature.levelFunction) else { return nil }
        switch feature {
        case .unifiedBattery:
            // [state of charge %, level flags, charging status (1 charging, 2 slow, 3 full, 4 error)]
            guard reply[4] <= 100 else { return nil }
            return Reading(percent: Int(reply[4]), charging: (1...3).contains(reply[6]))
        case .batteryStatus:
            // [discharge level %, next level %, status (0 discharging, 1–4 charging/full)]
            guard reply[4] <= 100 else { return nil }
            return Reading(percent: Int(reply[4]), charging: (1...4).contains(reply[6]))
        case .batteryVoltage:
            // [voltage mV hi, lo, flags (bit 7: external power)]
            let millivolts = Int(reply[4]) << 8 | Int(reply[5])
            guard millivolts > 0 else { return nil }
            return Reading(percent: percent(millivolts: millivolts), charging: reply[6] & 0x80 != 0)
        }
    }

    /// A single-cell Li-ion discharge curve, roughly as Logitech's own software maps it.
    public static func percent(millivolts: Int) -> Int {
        let curve: [(Int, Int)] = [(4186, 100), (4067, 90), (3989, 80), (3922, 70), (3859, 60), (3811, 50),
                                   (3778, 40), (3751, 30), (3717, 20), (3671, 10), (3500, 0)]
        if millivolts >= curve[0].0 { return 100 }
        for (upper, lower) in zip(curve, curve.dropFirst()) where millivolts >= lower.0 {
            let span = Double(upper.0 - lower.0)
            return lower.1 + Int((Double(millivolts - lower.0) / span * Double(upper.1 - lower.1)).rounded())
        }
        return 0
    }
}
