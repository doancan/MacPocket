import Foundation

/// A device's scroll direction as the person picks it. An app that follows macOS while the others do not is a choice
/// of its own, so "follow macOS" needs a value apart from "nothing chosen".
public enum ScrollDirectionChoice: String, Codable, CaseIterable, Sendable {
    case system, natural, standard

    public init(_ direction: ScrollDirection?) {
        self = switch direction {
        case nil: .system
        case .natural: .natural
        case .standard: .standard
        }
    }

    /// nil follows macOS.
    public var direction: ScrollDirection? {
        switch self {
        case .system: nil
        case .natural: .natural
        case .standard: .standard
        }
    }
}

public extension MouseScrollSettings {
    /// The directions as the person picks them.
    var trackpadChoice: ScrollDirectionChoice {
        get { .init(trackpadDirection) }
        set { trackpadDirection = newValue.direction }
    }
    var mouseChoice: ScrollDirectionChoice {
        get { .init(mouseDirection) }
        set { mouseDirection = newValue.direction }
    }
}

/// What one app changes about scrolling; nil follows the setting for all apps. The main switch is not among them:
/// switching an app off is its place on the excluded list.
public struct MouseScrollOverrides: Codable, Equatable, Sendable {
    public var trackpadDirection: ScrollDirectionChoice?
    public var mouseDirection: ScrollDirectionChoice?
    public var verticalSpeed: Double?
    public var horizontalSpeed: Double?
    public var reverseHorizontal: Bool?
    public var linear: Bool?
    public var linesPerNotch: Int?
    public var smooth: Bool?
    public var smoothDurationMilliseconds: Int?
    public var optionMultiplier: Int?
    public var shiftScrollsHorizontally: Bool?

    public init() {}

    /// A value this version does not know (saved by a newer one) follows the setting for all apps.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<Value: Decodable>(_ key: CodingKeys) -> Value? { try? container.decode(Value.self, forKey: key) }
        trackpadDirection = value(.trackpadDirection)
        mouseDirection = value(.mouseDirection)
        verticalSpeed = value(.verticalSpeed)
        horizontalSpeed = value(.horizontalSpeed)
        reverseHorizontal = value(.reverseHorizontal)
        linear = value(.linear)
        linesPerNotch = value(.linesPerNotch)
        smooth = value(.smooth)
        smoothDurationMilliseconds = value(.smoothDurationMilliseconds)
        optionMultiplier = value(.optionMultiplier)
        shiftScrollsHorizontally = value(.shiftScrollsHorizontally)
    }

    /// How many settings the app has of its own.
    public var count: Int {
        [trackpadDirection != nil, mouseDirection != nil, verticalSpeed != nil, horizontalSpeed != nil, reverseHorizontal != nil,
         linear != nil, linesPerNotch != nil, smooth != nil, smoothDurationMilliseconds != nil, optionMultiplier != nil,
         shiftScrollsHorizontally != nil].filter { $0 }.count
    }

    func apply(to settings: inout MouseScrollSettings) {
        if let trackpadDirection { settings.trackpadDirection = trackpadDirection.direction }
        if let mouseDirection { settings.mouseDirection = mouseDirection.direction }
        if let verticalSpeed { settings.verticalSpeed = verticalSpeed }
        if let horizontalSpeed { settings.horizontalSpeed = horizontalSpeed }
        if let reverseHorizontal { settings.reverseHorizontal = reverseHorizontal }
        if let linear { settings.linear = linear }
        if let linesPerNotch { settings.linesPerNotch = linesPerNotch }
        if let smooth { settings.smooth = smooth }
        if let smoothDurationMilliseconds { settings.smoothDurationMilliseconds = smoothDurationMilliseconds }
        if let optionMultiplier { settings.optionMultiplier = optionMultiplier }
        if let shiftScrollsHorizontally { settings.shiftScrollsHorizontally = shiftScrollsHorizontally }
    }

    /// Every value within the range its control offers.
    var clamped: MouseScrollOverrides {
        var result = self
        result.verticalSpeed = verticalSpeed.map(MouseScrollSettings.clampedSpeed)
        result.horizontalSpeed = horizontalSpeed.map(MouseScrollSettings.clampedSpeed)
        result.linesPerNotch = linesPerNotch.map(MouseScrollSettings.clampedLines)
        result.smoothDurationMilliseconds = smoothDurationMilliseconds.map(MouseScrollSettings.clampedDuration)
        result.optionMultiplier = optionMultiplier.map(MouseScrollSettings.validMultiplier)
        return result
    }
}
