import Foundation

/// Which way content follows the fingers or the wheel, as macOS names it.
public enum ScrollDirection: String, Codable, CaseIterable, Sendable {
    /// Content moves with the fingers (macOS's "natural scrolling").
    case natural
    /// Content moves against the fingers, as a classic scroll bar does.
    case standard

    public init(natural: Bool) { self = natural ? .natural : .standard }
    public var opposite: ScrollDirection { self == .natural ? .standard : .natural }
}

/// The kind of device a scroll event is applied for. Magic Mouse counts as a mouse.
public enum ScrollDevice: Sendable, Equatable {
    case trackpad, mouse
}

/// Where a pointer event (scroll or click) came from, read from the HID service that sent it (ADR 0023).
public enum PointerEventOrigin: Sendable, Equatable {
    /// A HID service MacPocket knows as a trackpad.
    case trackpad
    /// A HID service MacPocket knows as a mouse, Magic Mouse included.
    case mouse
    /// A HID service that is in neither list (a device that appeared a moment ago, a tablet, a virtual device).
    case unknownDevice
    /// No HID event behind it: posted by an app.
    case posted
    /// The origin could not be read on this system.
    case unreadable
}

/// macOS's own scroll direction setting, `com.apple.swipescrolldirection` in the global domain. It applies to every
/// device at once and is natural when it was never changed.
public enum SystemScrollDirection {
    public static let defaultsKey = "com.apple.swipescrolldirection"
    /// Posted by System Settings when the setting changes.
    public static let changeNotification = Notification.Name("SwipeScrollDirectionDidChangeNotification")

    public static func isNatural(storedValue: Any?) -> Bool {
        switch storedValue {
        case let value as Bool: value
        case let value as NSNumber: value.boolValue
        default: true
        }
    }

    public static func isNatural(in defaults: UserDefaults) -> Bool {
        isNatural(storedValue: defaults.object(forKey: defaultsKey))
    }
}

public enum ScrollDirectionPolicy {
    /// The device a scroll event's direction is chosen for, or nil to leave the event as macOS made it. A notched
    /// wheel is always a mouse, also when software that shares or forwards a mouse posts it, as the old wheel
    /// reversal treated it. A continuous event is classified only by the HID service that sent it, since a trackpad
    /// and a Magic Mouse send the same kind of event; one posted by an app is never changed.
    public static func device(isContinuous: Bool, origin: PointerEventOrigin) -> ScrollDevice? {
        guard isContinuous else { return .mouse }
        return switch origin {
        case .trackpad: .trackpad
        case .mouse: .mouse
        case .posted, .unknownDevice, .unreadable: nil
        }
    }

    /// Whether the event's deltas must be negated. `eventIsNatural` is the event's own inverted-from-device flag:
    /// the direction macOS already gave it.
    public static func shouldFlip(device: ScrollDevice?, eventIsNatural: Bool, settings: MouseScrollSettings) -> Bool {
        guard let device, let wanted = settings.direction(for: device) else { return false }
        return wanted != ScrollDirection(natural: eventIsNatural)
    }
}

/// The phases of one scroll event, as the session event fields report them.
public struct ScrollEventPhases: Sendable, Equatable {
    /// `kCGScrollWheelEventScrollPhase`: 1 began, 2 changed, 4 ended, 8 cancelled, 128 may begin; 0 for none.
    public var scroll: Int64
    /// `kCGScrollWheelEventMomentumPhase`: 1 begin, 2 continue, 3 end; 0 for none.
    public var momentum: Int64

    public init(scroll: Int64, momentum: Int64) {
        self.scroll = scroll
        self.momentum = momentum
    }

    static let scrollBegan: Int64 = 1, scrollMayBegin: Int64 = 128, momentumEnd: Int64 = 3

    /// The first event of a touch on the surface.
    var startsGesture: Bool { momentum == 0 && (scroll == Self.scrollBegan || scroll == Self.scrollMayBegin) }
    /// Part of a touch or of the glide after it.
    var belongsToGesture: Bool { scroll != 0 || momentum != 0 }
}

/// Keeps one decision for a whole gesture: the touch from its first event to the end of the glide after the
/// fingers lift. Every event of the gesture is then flipped the same way, so rubber-banding and momentum, which
/// apps compute from the whole sequence, never see a direction change in the middle, even when a setting, the
/// frontmost app or macOS's own setting changes meanwhile.
public struct ScrollGestureLatch: Sendable {
    private var current: Bool?

    public init() {}

    /// The decision for one event; `decide` is asked only when the event starts a gesture, or when none is known
    /// (the tap started in the middle of one). Events without phases, such as a notched wheel, are decided one by
    /// one and leave the gesture alone.
    public mutating func decision(for phases: ScrollEventPhases, decide: () -> Bool) -> Bool {
        guard phases.belongsToGesture else { return decide() }
        let decision = phases.startsGesture ? decide() : (current ?? decide())
        current = phases.momentum == ScrollEventPhases.momentumEnd ? nil : decision
        return decision
    }

    public mutating func reset() { current = nil }
}
