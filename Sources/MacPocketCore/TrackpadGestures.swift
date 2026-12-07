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

/// What each trackpad tap does. Off by default; a three-finger tap is a middle click once turned on.
public struct TrackpadGestureSettings: DefaultedSettings, Equatable, Sendable {
    public var enabled = false
    public var bindings: [String: MouseButtonBinding] = [TrackpadTapGesture.threeFingerTap.rawValue: .init(.middleClick)]
    public static let storageKey = "MacPocket.trackpadGestures.settings"

    public init() {}

    public func binding(for gesture: TrackpadTapGesture) -> MouseButtonBinding { bindings[gesture.rawValue] ?? .init(.native) }
    public mutating func set(_ binding: MouseButtonBinding, for gesture: TrackpadTapGesture) { bindings[gesture.rawValue] = binding }

    public static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count <= 65_536,
              var settings = decodeKeepingStoredValues(from: data) else { return .init() }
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
