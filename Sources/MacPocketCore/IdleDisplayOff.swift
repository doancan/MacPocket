import Foundation

/// "Turn the display off when idle, but keep the Mac awake." Applies only while a MacPocket keep-awake
/// session (manual or automatic) holds the system and does not also hold the display.
public struct IdleDisplayOffSettings: DefaultedSettings, Equatable, Sendable {
    public static let allowedMinutes = [1, 2, 5, 10, 15, 30]
    public static let defaultMinutes = 5
    public static let key = "MacPocket.power.idleDisplayOff"

    public var enabled = false
    public var minutes = IdleDisplayOffSettings.defaultMinutes
    public init() {}

    public static func load(from defaults: UserDefaults) -> Self {
        stored(in: defaults, key: key)
    }
    public func save(to defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    public var thresholdSeconds: TimeInterval {
        Double(Self.allowedMinutes.contains(minutes) ? minutes : Self.defaultMinutes) * 60
    }
}

/// Pure decision: fires once per idle period and re-arms as soon as the user touches the keyboard or mouse
/// again.
public struct IdleDisplayOffPolicy: Sendable {
    private var firedThisIdlePeriod = false
    public init() {}

    /// - Parameter idleSeconds: time since the last keyboard/mouse event, nil when it cannot be read.
    public mutating func shouldSleepDisplay(_ settings: IdleDisplayOffSettings, idleSeconds: TimeInterval?,
                                            session: AwakeSession?) -> Bool {
        guard settings.enabled, let session, session.active, !session.keepDisplayAwake,
              let idleSeconds, idleSeconds.isFinite, idleSeconds >= 0 else {
            firedThisIdlePeriod = false
            return false
        }
        guard idleSeconds >= settings.thresholdSeconds else { firedThisIdlePeriod = false; return false }
        guard !firedThisIdlePeriod else { return false }
        firedThisIdlePeriod = true
        return true
    }
}

/// What the display does while a keep-awake session runs. One choice in place of the two switches it is stored as
/// ("keep the display on too" and "turn the display off when idle"), so the two can no longer contradict each other.
public enum AwakeDisplayChoice: Hashable, Sendable {
    case staysOn
    case turnsOffWhenIdle(minutes: Int)
    case followsSystem

    /// Every choice, in menu order.
    public static var all: [AwakeDisplayChoice] {
        [.staysOn] + IdleDisplayOffSettings.allowedMinutes.map { .turnsOffWhenIdle(minutes: $0) } + [.followsSystem]
    }

    /// The choice the stored pair stands for. The display hold wins over idle display-off, so a pair with both on
    /// (possible before the two became one choice) reads as what the Mac actually does: the display stays on.
    public init(keepsDisplayOn: Bool, idleOff: IdleDisplayOffSettings) {
        if keepsDisplayOn {
            self = .staysOn
        } else if idleOff.enabled {
            self = .turnsOffWhenIdle(minutes: Int(idleOff.thresholdSeconds / 60))
        } else {
            self = .followsSystem
        }
    }

    /// Whether the session holds the display.
    public var keepsDisplayOn: Bool { self == .staysOn }

    /// `current` with idle display-off switched on for this choice only; the last chosen minutes are kept otherwise.
    public func idleOff(updating current: IdleDisplayOffSettings) -> IdleDisplayOffSettings {
        var settings = current
        if case .turnsOffWhenIdle(let minutes) = self {
            settings.enabled = true
            settings.minutes = IdleDisplayOffSettings.allowedMinutes.contains(minutes) ? minutes : IdleDisplayOffSettings.defaultMinutes
        } else {
            settings.enabled = false
        }
        return settings
    }
}
