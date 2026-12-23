import Foundation

/// Pointer speed and acceleration of one kind of device. Off by default; a nil speed keeps the system's speed.
public struct PointerSettings: DefaultedSettings, Equatable, Sendable {
    public var enabled = false
    /// The pointing service's acceleration value, on System Settings' 0...3 scale. Values above 3 change nothing:
    /// the system's acceleration curves end at 3 and a higher index uses the last curve.
    public var speed: Double?
    /// Linear movement: the pointer moves by the same factor however fast the device moves.
    public var accelerationOff = false

    public static let speedRange = 0.0...3.0

    public init() {}

    public static func load(from defaults: UserDefaults, key: String) -> Self {
        guard let data = defaults.data(forKey: key), data.count <= 4_096,
              var settings = decodeKeepingStoredValues(from: data) else { return .init() }
        settings.speed = settings.speed.flatMap { $0.isFinite ? min(max($0, speedRange.lowerBound), speedRange.upperBound) : nil }
        return settings
    }

    public func save(to defaults: UserDefaults, key: String) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: key) }
    }

    /// IOHID numbers are 16.16 fixed point.
    public static func fixed(_ value: Double) -> Int? {
        guard value.isFinite, abs(value) < 32_768 else { return nil }
        return Int((value * 65_536).rounded())
    }

    public static func speed(fromFixed value: Int) -> Double { Double(value) / 65_536 }
}

/// One pointing service of the HID event system, already filtered to the kind of device being adjusted.
public struct PointerService: Equatable, Sendable {
    public let id: UInt64
    public let name: String
    /// The property that holds this service's speed (`HIDPointerAccelerationType`, `HIDMouseAcceleration` when
    /// the service names none).
    public let accelerationKey: String

    public init(id: UInt64, name: String, accelerationKey: String) {
        self.id = id
        self.name = name
        self.accelerationKey = accelerationKey
    }
}

/// The system edge: per-service HID properties. Tests use an in-memory fake; the app reads and writes through
/// `IOHIDServiceClient`.
@MainActor public protocol PointerPropertyAccess: AnyObject {
    func pointerServices() -> [PointerService]
    func value(forKey key: String, service: UInt64) -> Int?
    func setValue(_ value: Int, forKey key: String, service: UInt64) -> Bool
    /// The event system's own value, used to restore a property the service did not have.
    func systemValue(forKey key: String) -> Int?
}

/// Applies pointer settings to every matching service and puts the system's values back.
///
/// Every value written is remembered with the value it replaced, and that record is saved before the first
/// write, so a crash never strands a changed pointer: `recover` at the next launch restores it. A write only
/// counts once it reads back. A value the person changed meanwhile (in System Settings) is never overwritten.
@MainActor public final class PointerController {
    public enum Outcome: Equatable, Sendable {
        case idle
        case noDevice
        case applied(devices: Int)
        case failed(devices: [String])
    }

    /// `kIOHIDUseLinearScalingMouseAccelerationKey`: with it the speed becomes a plain multiplier.
    public static let linearScalingKey = "HIDUseLinearScalingMouseAcceleration"

    struct Entry: Codable, Equatable {
        var service: UInt64
        var key: String
        var original: Int?
        var applied: Int
        /// The value written before `applied`, until `applied` reads back: a change that fails or is cut short by
        /// a crash leaves that earlier value on the device, and it is still ours to restore.
        var previous: Int?

        func isOurs(_ current: Int?) -> Bool { current == applied || (previous != nil && current == previous) }
    }

    private let access: any PointerPropertyAccess
    private let defaults: UserDefaults
    private let markerKey: String
    private var entries: [Entry]

    public init(access: any PointerPropertyAccess, defaults: UserDefaults, markerKey: String) {
        self.access = access
        self.defaults = defaults
        self.markerKey = markerKey
        entries = Self.loadEntries(defaults, markerKey)
    }

    @discardableResult
    public func apply(_ settings: PointerSettings) -> Outcome {
        guard settings.enabled else {
            restore()
            return .idle
        }
        let services = access.pointerServices()
        let present = Set(services.map(\.id))
        // A device that went away took its values with it; there is nothing left to restore there.
        entries.removeAll { !present.contains($0.service) }
        var failed: [String] = []
        for service in services {
            if !apply(settings, to: service) { failed.append(service.name) }
        }
        save()
        if !failed.isEmpty { return .failed(devices: failed) }
        return services.isEmpty ? .noDevice : .applied(devices: services.count)
    }

    /// Puts back every value this controller changed.
    public func restore() {
        entries.removeAll { restore($0) }
        save()
    }

    /// Restores what a previous run left changed (it crashed or was killed), before anything else applies.
    public static func recover(access: any PointerPropertyAccess, defaults: UserDefaults, markerKey: String) {
        PointerController(access: access, defaults: defaults, markerKey: markerKey).restoreRecovered()
    }

    private func restoreRecovered() {
        let present = Set(access.pointerServices().map(\.id))
        // A device that is not connected took its values with it; one that refuses the restore is tried again next
        // launch.
        entries.removeAll { !present.contains($0.service) || restore($0) }
        save()
    }

    private func targets(_ settings: PointerSettings, for service: PointerService) -> [String: Int] {
        var targets: [String: Int] = [:]
        if let speed = settings.speed, let value = PointerSettings.fixed(speed) { targets[service.accelerationKey] = value }
        if settings.accelerationOff { targets[Self.linearScalingKey] = 1 }
        return targets
    }

    /// False when a value was refused or did not read back; the service is then left as it was.
    private func apply(_ settings: PointerSettings, to service: PointerService) -> Bool {
        let targets = targets(settings, for: service)
        entries.removeAll { $0.service == service.id && targets[$0.key] == nil && restore($0) }
        for (key, target) in targets.sorted(by: { $0.key < $1.key }) {
            let current = access.value(forKey: key, service: service.id)
            if let index = entries.firstIndex(where: { $0.service == service.id && $0.key == key }) {
                if entries[index].isOurs(current) {
                    if target != entries[index].applied { entries[index].previous = current }
                } else {
                    // Someone else changed the value since we wrote it: theirs is what to restore later.
                    entries[index].original = current
                    entries[index].previous = nil
                }
                entries[index].applied = target
            } else {
                entries.append(Entry(service: service.id, key: key, original: current, applied: target))
            }
        }
        save()
        for (key, target) in targets.sorted(by: { $0.key < $1.key }) {
            guard access.setValue(target, forKey: key, service: service.id),
                  access.value(forKey: key, service: service.id) == target else {
                entries.removeAll { $0.service == service.id && restore($0) }
                return false
            }
        }
        for index in entries.indices where entries[index].service == service.id { entries[index].previous = nil }
        return true
    }

    /// True when the entry is settled: the value is no longer ours (someone changed it) or the original is back.
    /// False keeps the record so a later restore or the next launch tries again.
    private func restore(_ entry: Entry) -> Bool {
        guard entry.isOurs(access.value(forKey: entry.key, service: entry.service)) else { return true }
        let fallback = entry.key == Self.linearScalingKey ? 0 : nil
        guard let value = entry.original ?? access.systemValue(forKey: entry.key) ?? fallback else { return true }
        return access.setValue(value, forKey: entry.key, service: entry.service)
            && access.value(forKey: entry.key, service: entry.service) == value
    }

    private func save() {
        if entries.isEmpty {
            defaults.removeObject(forKey: markerKey)
        } else if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: markerKey)
        }
    }

    private static func loadEntries(_ defaults: UserDefaults, _ key: String) -> [Entry] {
        guard let data = defaults.data(forKey: key), data.count <= 65_536,
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return Array(entries.prefix(256))
    }
}

/// What the Mouse page shows when it finds no mouse. A Bluetooth mouse may stay out of the list until MacPocket
/// has Bluetooth permission, so the page asks for it instead of saying no mouse is connected.
public enum MouseAbsenceNotice: Equatable, Sendable {
    case none, noMouse, bluetoothPermission

    public static func notice(miceFound: Bool, bluetoothAllowed: Bool) -> Self {
        guard !miceFound else { return .none }
        return bluetoothAllowed ? .noMouse : .bluetoothPermission
    }
}
