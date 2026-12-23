import Foundation

/// Scrolling settings. The scroll direction of trackpads and mice is chosen apart from everything else and works
/// without `enabled` (ADR 0023). The rest is mouse-wheel behaviour behind `enabled`, applied only to notched
/// wheels: trackpads and Magic Mouse send continuous events and are never touched by it.
public struct MouseScrollSettings: Codable, Equatable, Sendable, AppProfileSettings {
    /// Scroll direction of trackpads; nil follows macOS's setting.
    public var trackpadDirection: ScrollDirection?
    /// Scroll direction of mice, Magic Mouse included; nil follows macOS's setting.
    public var mouseDirection: ScrollDirection?
    public var enabled = false
    /// Turns a wheel's horizontal scrolling around, on top of the mouse's direction.
    public var reverseHorizontal = false
    /// Every notch scrolls the same distance, however fast the wheel spins.
    public var linear = true
    public var linesPerNotch = 3
    /// Spread each notch over a short glide instead of a jump.
    public var smooth = false
    public var smoothDurationMilliseconds = 180
    /// Multiply the distance of each notch, per axis.
    public var verticalSpeed = 1.0
    public var horizontalSpeed = 1.0
    /// While ⌥ is held every notch goes this many times further; 1 turns it off.
    public var optionMultiplier = 1
    /// While ⇧ is held a vertical notch scrolls sideways.
    public var shiftScrollsHorizontally = false
    public var excludedBundleIDs: [String] = []
    /// What single apps change; everything else follows the settings above.
    public var profiles: [String: MouseScrollOverrides] = [:]

    public static let maximumProfiles = 128
    public static let maximumExcludedApplications = 256
    public static let emptyProfile = MouseScrollOverrides()
    public static let linesRange = 1...10
    public static let speedRange = 0.5...3.0
    public static let durationRange = 80...400
    public static let optionMultipliers = [1, 2, 3, 5]
    /// Points per line, as the system scrolls a line of text.
    public static let pointsPerLine = 10.0
    public static let storageKey = "MacPocket.mouseScroll.settings"

    public init() {}

    public func direction(for device: ScrollDevice) -> ScrollDirection? {
        switch device {
        case .trackpad: trackpadDirection
        case .mouse: mouseDirection
        }
    }

    /// Whether any device's direction differs from macOS's choice.
    public var choosesDirection: Bool { trackpadDirection != nil || mouseDirection != nil }

    /// Whether a direction is chosen for all apps or for one, so the event tap is needed for direction alone.
    public var choosesDirectionAnywhere: Bool {
        choosesDirection || profiles.values.contains { overrides in
            [overrides.trackpadDirection, overrides.mouseDirection].contains { $0?.direction != nil }
        }
    }

    public func overriddenCount(for application: String) -> Int { profiles[application]?.count ?? 0 }

    /// Makes `value` the app's own; false, changing nothing, when that needs a profile beyond the limit.
    public mutating func setOwn<Value>(_ value: Value, for own: WritableKeyPath<MouseScrollOverrides, Value?>, in application: String) -> Bool {
        guard addProfile(for: application) else { return false }
        profiles[application]?[keyPath: own] = value
        return true
    }

    /// The settings that act in `application`: its own where it has them, these everywhere else. Resolved once when
    /// the app comes forward, never per event, so the result carries no profiles.
    public func effective(in application: String?) -> MouseScrollSettings {
        var result = self
        result.profiles = [:]
        application.flatMap { profiles[$0] }?.apply(to: &result)
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case trackpadDirection, mouseDirection, enabled, reverseHorizontal, linear, linesPerNotch, smooth, smoothDurationMilliseconds
        case verticalSpeed, horizontalSpeed, optionMultiplier, shiftScrollsHorizontally, excludedBundleIDs, profiles
        /// One speed for both axes, saved before each axis had its own.
        case speed
    }

    /// Every field is optional so settings saved by an older version keep what they had.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        // An unknown direction (saved by a newer version) follows macOS rather than failing the whole decode.
        trackpadDirection = (try? container.decodeIfPresent(ScrollDirection.self, forKey: .trackpadDirection)) ?? nil
        mouseDirection = (try? container.decodeIfPresent(ScrollDirection.self, forKey: .mouseDirection)) ?? nil
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        reverseHorizontal = try container.decodeIfPresent(Bool.self, forKey: .reverseHorizontal) ?? defaults.reverseHorizontal
        linear = try container.decodeIfPresent(Bool.self, forKey: .linear) ?? defaults.linear
        linesPerNotch = try container.decodeIfPresent(Int.self, forKey: .linesPerNotch) ?? defaults.linesPerNotch
        smooth = try container.decodeIfPresent(Bool.self, forKey: .smooth) ?? defaults.smooth
        smoothDurationMilliseconds = try container.decodeIfPresent(Int.self, forKey: .smoothDurationMilliseconds) ?? defaults.smoothDurationMilliseconds
        let legacySpeed = try container.decodeIfPresent(Double.self, forKey: .speed)
        verticalSpeed = try container.decodeIfPresent(Double.self, forKey: .verticalSpeed) ?? legacySpeed ?? defaults.verticalSpeed
        horizontalSpeed = try container.decodeIfPresent(Double.self, forKey: .horizontalSpeed) ?? legacySpeed ?? defaults.horizontalSpeed
        optionMultiplier = try container.decodeIfPresent(Int.self, forKey: .optionMultiplier) ?? defaults.optionMultiplier
        shiftScrollsHorizontally = try container.decodeIfPresent(Bool.self, forKey: .shiftScrollsHorizontally) ?? defaults.shiftScrollsHorizontally
        excludedBundleIDs = try container.decodeIfPresent([String].self, forKey: .excludedBundleIDs) ?? defaults.excludedBundleIDs
        // Unreadable profiles must not take the settings for all apps with them.
        profiles = (try? container.decodeIfPresent([String: MouseScrollOverrides].self, forKey: .profiles)) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(trackpadDirection, forKey: .trackpadDirection)
        try container.encodeIfPresent(mouseDirection, forKey: .mouseDirection)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(reverseHorizontal, forKey: .reverseHorizontal)
        try container.encode(linear, forKey: .linear)
        try container.encode(linesPerNotch, forKey: .linesPerNotch)
        try container.encode(smooth, forKey: .smooth)
        try container.encode(smoothDurationMilliseconds, forKey: .smoothDurationMilliseconds)
        try container.encode(verticalSpeed, forKey: .verticalSpeed)
        try container.encode(horizontalSpeed, forKey: .horizontalSpeed)
        try container.encode(optionMultiplier, forKey: .optionMultiplier)
        try container.encode(shiftScrollsHorizontally, forKey: .shiftScrollsHorizontally)
        try container.encode(excludedBundleIDs, forKey: .excludedBundleIDs)
        if !profiles.isEmpty { try container.encode(profiles, forKey: .profiles) }
    }

    /// `systemNatural` is macOS's direction setting, read from `defaults` when not given; only settings saved
    /// before each device had its own direction need it, and they are saved back in the new form once.
    public static func load(from defaults: UserDefaults, systemNatural: Bool? = nil) -> MouseScrollSettings {
        guard let data = defaults.data(forKey: storageKey),
              var settings = try? JSONDecoder().decode(MouseScrollSettings.self, from: data) else { return MouseScrollSettings() }
        if let legacy = try? JSONDecoder().decode(LegacyDirection.self, from: data), let reverseVertical = legacy.reverseVertical {
            settings = settings.migratingLegacyDirection(reverseVertical: reverseVertical,
                                                         systemNatural: systemNatural ?? SystemScrollDirection.isNatural(in: defaults))
            settings.save(to: defaults)
        }
        settings.linesPerNotch = clampedLines(settings.linesPerNotch)
        settings.verticalSpeed = clampedSpeed(settings.verticalSpeed)
        settings.horizontalSpeed = clampedSpeed(settings.horizontalSpeed)
        settings.smoothDurationMilliseconds = clampedDuration(settings.smoothDurationMilliseconds)
        settings.optionMultiplier = validMultiplier(settings.optionMultiplier)
        settings.profiles = settings.profiles.filter { !$0.key.isEmpty && $0.key.utf8.count <= 512 }
            .sorted { $0.key < $1.key }.prefix(maximumProfiles).reduce(into: [:]) { $0[$1.key] = $1.value.clamped }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    /// The vertical reversal saved before each device had its own direction.
    private struct LegacyDirection: Decodable {
        var reverseVertical: Bool?
    }

    /// The old switch turned a wheel's vertical scrolling against macOS's direction, and only while the wheel
    /// settings were on. The mouse now gets the opposite of macOS's direction for good; since a direction turns both
    /// axes, the horizontal reversal is turned around too, so a wheel scrolls exactly as before on both axes.
    func migratingLegacyDirection(reverseVertical: Bool, systemNatural: Bool) -> MouseScrollSettings {
        guard reverseVertical, enabled, mouseDirection == nil else { return self }
        var migrated = self
        migrated.mouseDirection = ScrollDirection(natural: systemNatural).opposite
        migrated.reverseHorizontal.toggle()
        return migrated
    }

    static func clampedLines(_ lines: Int) -> Int { min(max(lines, linesRange.lowerBound), linesRange.upperBound) }
    static func clampedDuration(_ milliseconds: Int) -> Int { min(max(milliseconds, durationRange.lowerBound), durationRange.upperBound) }
    static func validMultiplier(_ multiplier: Int) -> Int { optionMultipliers.contains(multiplier) ? multiplier : 1 }
    static func clampedSpeed(_ speed: Double) -> Double {
        speed.isFinite ? min(max(speed, speedRange.lowerBound), speedRange.upperBound) : 1
    }
}

/// The modifier keys that change a notch while held.
public struct MouseScrollModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let option = Self(rawValue: 1)
    public static let shift = Self(rawValue: 2)
}

public enum MouseScrollTransform {
    /// What to do with one wheel event.
    public enum Plan: Equatable, Sendable {
        case pass
        /// Rewrite the event's line deltas (vertical, horizontal).
        case lines(vertical: Int32, horizontal: Int32)
        /// Drop the event and glide this many points instead.
        case glide(vertical: Double, horizontal: Double)
    }

    /// Upper bound of any distance in lines, also for malformed HID packets.
    static let maximumLines = 10_000.0

    /// `vertical` and `horizontal` are the event's line deltas (positive: up / left as the system reports
    /// them).
    public static func plan(vertical: Int32, horizontal: Int32, isContinuous: Bool, settings: MouseScrollSettings,
                            modifiers: MouseScrollModifiers = []) -> Plan {
        guard settings.enabled, !isContinuous, vertical != 0 || horizontal != 0 else { return .pass }
        // ⇧ only moves a purely vertical notch: an event the system already made horizontal stays as it is.
        let sideways = modifiers.contains(.shift) && settings.shiftScrollsHorizontally && vertical != 0 && horizontal == 0
        let (rawVertical, rawHorizontal) = sideways ? (Int32(0), vertical) : (vertical, horizontal)
        let boost = modifiers.contains(.option) && MouseScrollSettings.optionMultipliers.contains(settings.optionMultiplier)
            ? Double(settings.optionMultiplier) : 1
        func adjust(_ delta: Int32, reversed: Bool, speed: Double) -> Double {
            guard delta != 0 else { return 0 }
            let sign: Double = (delta > 0) != reversed ? 1 : -1
            let magnitude = settings.linear ? Double(min(10, max(1, settings.linesPerNotch))) : abs(Double(delta))
            return sign * min(maximumLines, magnitude * MouseScrollSettings.clampedSpeed(speed) * boost)
        }
        let lines = (adjust(rawVertical, reversed: false, speed: settings.verticalSpeed),
                     adjust(rawHorizontal, reversed: settings.reverseHorizontal, speed: settings.horizontalSpeed))
        if settings.smooth {
            return .glide(vertical: lines.0 * MouseScrollSettings.pointsPerLine, horizontal: lines.1 * MouseScrollSettings.pointsPerLine)
        }
        let rounded = (Int32(lines.0.rounded()), Int32(lines.1.rounded()))
        // A small speed must still move at least one line per notch.
        func atLeastOne(_ value: Int32, _ source: Double) -> Int32 { value == 0 && source != 0 ? (source > 0 ? 1 : -1) : value }
        return .lines(vertical: atLeastOne(rounded.0, lines.0), horizontal: atLeastOne(rounded.1, lines.1))
    }
}

/// Spreads queued scroll distance over frames with an ease-out curve. New notches add to what's left, so fast
/// spinning accelerates naturally instead of queueing slow glides.
public struct SmoothScroller: Sendable {
    public private(set) var remaining: (vertical: Double, horizontal: Double) = (0, 0)
    private var framesLeft = 0

    public init() {}

    public var isIdle: Bool { framesLeft == 0 }

    public mutating func add(vertical: Double, horizontal: Double, frames: Int) {
        guard vertical.isFinite, horizontal.isFinite else { return }
        remaining.vertical = min(1_000_000, max(-1_000_000, remaining.vertical + vertical))
        remaining.horizontal = min(1_000_000, max(-1_000_000, remaining.horizontal + horizontal))
        framesLeft = min(240, max(1, frames))
    }

    /// The distance for the next frame; ease-out: a third of what's left, everything on the last frame.
    public mutating func nextFrame() -> (vertical: Double, horizontal: Double) {
        guard framesLeft > 0 else { return (0, 0) }
        let share = framesLeft == 1 ? 1 : max(1.0 / Double(framesLeft), 1.0 / 3.0)
        let step = (remaining.vertical * share, remaining.horizontal * share)
        remaining.vertical -= step.0
        remaining.horizontal -= step.1
        framesLeft -= 1
        if framesLeft == 0 { remaining = (0, 0) }
        return step
    }
}
