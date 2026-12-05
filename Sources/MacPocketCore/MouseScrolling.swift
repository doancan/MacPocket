import Foundation

/// Mouse-wheel behaviour, applied only to notched wheels: trackpads and Magic Mouse send continuous events
/// and are never touched, so the system's natural scrolling keeps working for them.
public struct MouseScrollSettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var reverseVertical = false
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

    public static let linesRange = 1...10
    public static let speedRange = 0.5...3.0
    public static let durationRange = 80...400
    public static let optionMultipliers = [1, 2, 3, 5]
    /// Points per line, as the system scrolls a line of text.
    public static let pointsPerLine = 10.0
    public static let storageKey = "MacPocket.mouseScroll.settings"

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, reverseVertical, reverseHorizontal, linear, linesPerNotch, smooth, smoothDurationMilliseconds
        case verticalSpeed, horizontalSpeed, optionMultiplier, shiftScrollsHorizontally, excludedBundleIDs
        /// One speed for both axes, saved before each axis had its own.
        case speed
    }

    /// Every field is optional so settings saved by an older version keep what they had.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        reverseVertical = try container.decodeIfPresent(Bool.self, forKey: .reverseVertical) ?? defaults.reverseVertical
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
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(reverseVertical, forKey: .reverseVertical)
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
    }

    public static func load(from defaults: UserDefaults) -> MouseScrollSettings {
        guard let data = defaults.data(forKey: storageKey),
              var settings = try? JSONDecoder().decode(MouseScrollSettings.self, from: data) else { return MouseScrollSettings() }
        settings.linesPerNotch = min(max(settings.linesPerNotch, linesRange.lowerBound), linesRange.upperBound)
        settings.verticalSpeed = clampedSpeed(settings.verticalSpeed)
        settings.horizontalSpeed = clampedSpeed(settings.horizontalSpeed)
        settings.smoothDurationMilliseconds = min(max(settings.smoothDurationMilliseconds, durationRange.lowerBound), durationRange.upperBound)
        if !optionMultipliers.contains(settings.optionMultiplier) { settings.optionMultiplier = 1 }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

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
        let lines = (adjust(rawVertical, reversed: settings.reverseVertical, speed: settings.verticalSpeed),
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
