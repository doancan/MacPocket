import Foundation

/// A mouse button the double-click filter can watch. Buttons beyond the middle one share one choice.
public enum MouseFilteredButton: String, Codable, CaseIterable, Sendable {
    case left, right, middle, other

    /// `buttonNumber` as session events report it: 0 left, 1 right, 2 middle, 3 and up the side buttons.
    public init(buttonNumber: Int) {
        switch buttonNumber {
        case 0: self = .left
        case 1: self = .right
        case 2: self = .middle
        default: self = .other
        }
    }
}

/// The double-click filter for worn mouse buttons: a switch that bounces sends a second press a few milliseconds
/// after the release, which apps read as a double click. Off by default.
public struct MouseClickFilterSettings: Codable, Equatable, Sendable {
    public var enabled = false
    /// A press of the same button this soon after its release is ignored.
    public var windowMilliseconds = 70
    public var buttons: Set<MouseFilteredButton> = [.left]

    public static let windowRange = 30...200
    public static let storageKey = "MacPocket.mouseClickFilter.settings"

    public init() {}

    private enum CodingKeys: String, CodingKey { case enabled, windowMilliseconds, buttons }

    /// Every field is optional and an unknown button is skipped, so one unreadable value never turns the filter off.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? defaults.enabled
        windowMilliseconds = (try? container.decodeIfPresent(Int.self, forKey: .windowMilliseconds)) ?? defaults.windowMilliseconds
        if let names = try? container.decodeIfPresent([String].self, forKey: .buttons) {
            buttons = Set(names.compactMap(MouseFilteredButton.init(rawValue:)))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(windowMilliseconds, forKey: .windowMilliseconds)
        try container.encode(MouseFilteredButton.allCases.filter(buttons.contains).map(\.rawValue), forKey: .buttons)
    }

    public static func load(from defaults: UserDefaults) -> MouseClickFilterSettings {
        guard let data = defaults.data(forKey: storageKey),
              var settings = try? JSONDecoder().decode(MouseClickFilterSettings.self, from: data) else { return MouseClickFilterSettings() }
        settings.windowMilliseconds = min(max(settings.windowMilliseconds, windowRange.lowerBound), windowRange.upperBound)
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    /// Whether a press of `buttonNumber` is watched.
    public func watches(_ buttonNumber: Int) -> Bool { enabled && buttons.contains(MouseFilteredButton(buttonNumber: buttonNumber)) }
}

/// Decides each physical mouse button event. A press that follows the same button's release within the window is
/// dropped with its release, so apps never see half a click; drags made while such a press is held arrive as plain
/// pointer movement, so the pointer keeps moving. The click count of the presses that pass is lowered by the
/// presses dropped in the same series, when macOS counted them before the filter saw them.
public struct MouseClickFilter: Sendable {
    public enum Phase: Sendable { case down, up, drag }

    public enum Decision: Equatable, Sendable {
        /// Deliver the event; a click state, when given, replaces the event's.
        case pass(clickState: Int64?)
        /// Swallow the event.
        case drop
        /// Deliver it as pointer movement without the button.
        case passAsMove
    }

    private var lastRelease: [Int: Double] = [:]
    private var swallowing: Set<Int> = []
    private var droppedInSeries: [Int: Int64] = [:]
    /// The click count of each button's last press, as macOS gave it.
    private var lastPressCount: [Int: Int64] = [:]
    public private(set) var filteredCount = 0
    /// Milliseconds: event timestamps are whole nanoseconds, and their difference in seconds is not exact.
    private static let timingTolerance = 0.000_001

    public init() {}

    /// `time` is the event's own timestamp in seconds; `clickState` the click count macOS gave it.
    public mutating func decide(button: Int, phase: Phase, at time: Double, clickState: Int64,
                                settings: MouseClickFilterSettings) -> Decision {
        switch phase {
        case .drag:
            return swallowing.contains(button) ? .passAsMove : .pass(clickState: corrected(clickState, button))
        case .up:
            // The release of a dropped press is dropped whatever the settings say now: no half clicks.
            if swallowing.remove(button) != nil {
                lastRelease[button] = time
                return .drop
            }
            lastRelease[button] = time
            return .pass(clickState: corrected(clickState, button))
        case .down:
            // A press while its button is still being swallowed means the release went by unseen: a new press.
            swallowing.remove(button)
            if settings.watches(button), let released = lastRelease[button], time >= released,
               (time - released) * 1000 <= Double(settings.windowMilliseconds) + Self.timingTolerance {
                swallowing.insert(button)
                // Lower later counts only by presses macOS really counted: one that moved the count on.
                if clickState > (lastPressCount[button] ?? 0) { droppedInSeries[button, default: 0] += 1 }
                lastPressCount[button] = clickState
                filteredCount += 1
                return .drop
            }
            if clickState <= 1 { droppedInSeries[button] = nil }
            lastPressCount[button] = clickState
            return .pass(clickState: corrected(clickState, button))
        }
    }

    private func corrected(_ clickState: Int64, _ button: Int) -> Int64? {
        guard let dropped = droppedInSeries[button], dropped > 0 else { return nil }
        let count = max(1, clickState - dropped)
        return count == clickState ? nil : count
    }

    /// Forgets the buttons' history after events went by unseen; the count stays. A release whose press was
    /// dropped is no longer recognised and passes, which apps ignore without a press.
    public mutating func reset() {
        lastRelease = [:]
        swallowing = []
        droppedInSeries = [:]
        lastPressCount = [:]
    }
}
