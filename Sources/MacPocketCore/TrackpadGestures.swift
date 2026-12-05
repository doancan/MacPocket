import Foundation

/// Raw values are persisted.
public enum TrackpadTapGesture: String, CaseIterable, Codable, Identifiable, Sendable {
    case threeFingerTap, fourFingerTap
    public var id: String { rawValue }
    public var fingers: Int {
        switch self {
        case .threeFingerTap: 3
        case .fourFingerTap: 4
        }
    }
    public var localizedTitle: String {
        switch self {
        case .threeFingerTap: String(localized: "Üç parmakla dokun")
        case .fourFingerTap: String(localized: "Dört parmakla dokun")
        }
    }
}

/// Pure tap recognizer over trackpad contact frames. A tap is fingers landing and lifting again quickly without
/// moving: moving fingers are a swipe or a scroll and never a tap. Each device must first report all fingers up,
/// so a gesture that began before listening started never fires.
public struct TrackpadTapRecognizer: Sendable {
    /// Longest touch that still counts as a tap, in seconds.
    public static let maximumDuration = 0.25
    /// Largest distance any finger may travel, in normalized trackpad units (0...1 per side).
    public static let movementThreshold = 0.04

    private struct Session: Sendable {
        let start: Double
        var origins: [Int32: (x: Double, y: Double)] = [:]
        var mostFingers = 0
        var cancelled = false
    }

    private struct Device: Sendable {
        var armed = false
        var lastTimestamp = -Double.infinity
        var session: Session?
    }

    private var devices: [UInt64: Device] = [:]

    public init() {}

    /// `contacts` nil means an undecodable frame, [] a genuine all-fingers-up frame. Returns the tap completed
    /// by this frame, if any.
    public mutating func process(device key: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) -> TrackpadTapGesture? {
        var device = devices[key] ?? Device()
        defer { devices[key] = device }
        guard let contacts, Self.isValid(contacts), timestamp.isFinite, timestamp >= device.lastTimestamp else {
            device = Device()
            return nil
        }
        device.lastTimestamp = timestamp
        guard device.armed else {
            device.armed = contacts.isEmpty
            return nil
        }
        if contacts.isEmpty {
            defer { device.session = nil }
            guard let session = device.session, !session.cancelled, timestamp - session.start <= Self.maximumDuration else { return nil }
            return TrackpadTapGesture.allCases.first { $0.fingers == session.mostFingers }
        }
        var session = device.session ?? Session(start: timestamp)
        session.mostFingers = max(session.mostFingers, contacts.count)
        for contact in contacts {
            guard let origin = session.origins[contact.id] else {
                session.origins[contact.id] = (contact.x, contact.y)
                continue
            }
            if hypot(contact.x - origin.x, contact.y - origin.y) > Self.movementThreshold { session.cancelled = true }
        }
        if session.mostFingers > 4 || timestamp - session.start > Self.maximumDuration { session.cancelled = true }
        device.session = session
        return nil
    }

    private static func isValid(_ contacts: [SwitcherGestureContact]) -> Bool {
        contacts.count <= 10 && Set(contacts.map(\.id)).count == contacts.count
            && contacts.allSatisfy { $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) }
    }
}

/// What each trackpad tap does. Off by default; a three-finger tap is a middle click once turned on.
public struct TrackpadGestureSettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var bindings: [String: MouseButtonBinding] = [TrackpadTapGesture.threeFingerTap.rawValue: .init(.middleClick)]
    public static let storageKey = "MacPocket.trackpadGestures.settings"

    public init() {}

    public func binding(for gesture: TrackpadTapGesture) -> MouseButtonBinding { bindings[gesture.rawValue] ?? .init(.native) }
    public mutating func set(_ binding: MouseButtonBinding, for gesture: TrackpadTapGesture) { bindings[gesture.rawValue] = binding }

    public static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count <= 65_536,
              var settings = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        settings.bindings = settings.bindings.filter { TrackpadTapGesture(rawValue: $0.key) != nil }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// The system's own uses of the same gestures, read from the trackpad preference domains
/// (`com.apple.AppleMultitouchTrackpad`, `com.apple.driver.AppleBluetoothMultitouch.trackpad`).
public enum TrackpadSystemGestures {
    public static let preferenceDomains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
    /// Non-zero when "Look up & data detectors: tap with three fingers" is on.
    public static let threeFingerTapKey = "TrackpadThreeFingerTapGesture"

    /// The gestures that also trigger a system action. A warning, not an error: both happen.
    public static func conflicts(with settings: TrackpadGestureSettings, preferences: [[String: Any]]) -> Set<TrackpadTapGesture> {
        let systemLookUp = preferences.contains { ($0[threeFingerTapKey] as? Int).map { $0 != 0 } ?? false }
        return systemLookUp && settings.binding(for: .threeFingerTap).isExecutable ? [.threeFingerTap] : []
    }
}
