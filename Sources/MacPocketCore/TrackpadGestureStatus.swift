import Foundation

/// What trackpad gestures are doing, as shown outside the Trackpad page (the Tools hub, the menu bar panel).
public enum TrackpadGestureStatus: Equatable, Sendable {
    /// The module or the main switch is off: nothing to report.
    case off
    case active
    /// Paused until `end`; nil until the person resumes.
    case paused(end: Date?)
    /// Gestures are on but MacPocket may not post input yet.
    case waitingForAccessibility
    /// Gestures are on and allowed, but no trackpad is connected.
    case noTrackpad

    /// One state, in this order: off, paused (the person chose it, and nothing else matters while it lasts),
    /// the missing permission (the one thing to fix in System Settings), no trackpad, active. A pause whose end
    /// has passed, or that a clock change made unbelievable, no longer counts.
    public static func resolve(moduleAvailable: Bool, enabled: Bool, pause: TrackpadGesturePause?, now: Date,
                               trusted: Bool, trackpadConnected: Bool) -> Self {
        guard moduleAvailable, enabled else { return .off }
        if let pause, pause.isActive(at: now) { return .paused(end: pause.end) }
        if !trusted { return .waitingForAccessibility }
        if !trackpadConnected { return .noTrackpad }
        return .active
    }

    /// Whether the person should look: a pause or a missing permission. "No trackpad" is not: a desktop Mac with
    /// its trackpad put away is a normal state, said where the tool is, not in every panel.
    public var needsAttention: Bool {
        switch self {
        case .paused, .waitingForAccessibility: true
        case .off, .active, .noTrackpad: false
        }
    }
}

public extension TrackpadGesturePause {
    /// Whole minutes left until `end`, rounded up and never below one while the pause lasts, so "1 dk" shows until
    /// the very end rather than "0 dk".
    static func remainingMinutes(until end: Date, now: Date) -> Int {
        max(1, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
    }

    /// The time left as the page, the hub and the menu bar say it: "45 dk", then whole hours as hours ("1 sa",
    /// not "60 dk"), "1 sa 5 dk" past them.
    static func remainingText(until end: Date, now: Date) -> String {
        let minutes = remainingMinutes(until: end, now: now)
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return String(localized: "\(minutes) dk") }
        if rest == 0 { return String(localized: "\(hours) sa") }
        return String(localized: "\(hours) sa \(rest) dk")
    }
}

// MARK: - Full-screen tip

/// "Masaüstünü değiştirmek için ⌘ basılı tutarak kaydır": shown when holding back macOS's Spaces swipe (ADR 0013)
/// drops a swipe while the frontmost app is full screen, where the swipe is how people leave it. At most
/// `maximumShows` times in total, counted when shown and stored apart from the settings, like the pause.
public enum TrackpadFullScreenTip {
    public static let storageKey = "MacPocket.trackpadGestures.fullScreenTipShown"
    public static let maximumShows = 3

    public static func shownCount(in defaults: UserDefaults) -> Int { max(0, defaults.integer(forKey: storageKey)) }

    /// More tips may be shown.
    public static func isAvailable(in defaults: UserDefaults) -> Bool { shownCount(in: defaults) < maximumShows }

    /// Counts one shown tip; never past the maximum.
    public static func recordShown(in defaults: UserDefaults) {
        defaults.set(min(maximumShows, shownCount(in: defaults) + 1), forKey: storageKey)
    }
}

/// Decides on the motion tap's thread whether a held-back event is worth asking the main actor about: only the
/// began of a horizontal Spaces swipe that was dropped (a may-begin can lead nowhere), only while armed, and at most
/// once per `minimumInterval` seconds of the caller's monotonic clock, so a burst of swipes makes one hop.
public struct TrackpadFullScreenTipTrigger: Equatable, Sendable {
    public static let minimumInterval = 10.0

    /// Set by the main actor: false once every tip was shown, or while holding back the swipe is off.
    public var armed = false
    private var lastOffered: Double?

    public init(armed: Bool = false) { self.armed = armed }

    public mutating func offer(_ event: TrackpadSystemMotionEvent, dropped: Bool, at time: Double) -> Bool {
        guard armed, dropped, event.motion == .spacesSwipe, event.phase == .began, event.horizontal else { return false }
        if let lastOffered, time >= lastOffered, time - lastOffered < Self.minimumInterval { return false }
        lastOffered = time
        return true
    }
}
