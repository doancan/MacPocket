import Foundation

/// What a recognized gesture does in an app, for the Trackpad page's trial panel. Resolved through the same
/// `gesture(for:)` and `command(for:application:)` the service runs, so the panel never states a rule of its own.
public struct TrackpadGesturePreview: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The binding the gesture runs there (before checking that its tool or module is on).
        case runs(MouseButtonBinding)
        /// No executable action for the gesture in that app: "Değiştirme", an empty shortcut or nothing assigned.
        case nothing
        /// The app is on the excluded list.
        case excludedApp
        /// The main switch is off.
        case switchedOff
    }

    /// The motion as the fingers made it; a reversed swipe still reads as the direction the fingers went.
    public let event: TrackpadGestureEvent
    public let gesture: TrackpadGesture
    /// Rotation steps, summed over the touch while the panel shows it; 1 otherwise.
    public let repeats: Int
    public let outcome: Outcome

    public init(event: TrackpadGestureEvent, gesture: TrackpadGesture, repeats: Int, outcome: Outcome) {
        self.event = event
        self.gesture = gesture
        self.repeats = repeats
        self.outcome = outcome
    }

    /// Longest pause between rotation steps that still counts as the same turn.
    public static let rotationContinuation = 0.6

    /// `next`, with the steps of this preview added when both are steps of one turn: same direction, same outcome,
    /// at most `rotationContinuation` seconds apart. Continuous rotation reports one step per event.
    public func accumulating(_ next: TrackpadGesturePreview, after elapsed: Double) -> TrackpadGesturePreview {
        guard case .rotation = next.event, next.gesture == gesture, next.outcome == outcome,
              elapsed >= 0, elapsed <= Self.rotationContinuation else { return next }
        return TrackpadGesturePreview(event: next.event, gesture: next.gesture, repeats: repeats + next.repeats, outcome: next.outcome)
    }
}

extension TrackpadGestureSettings {
    /// What `event` would do in `application` now.
    public func preview(for event: TrackpadGestureEvent, application: String?) -> TrackpadGesturePreview {
        let (gesture, repeats) = gesture(for: event)
        let outcome: TrackpadGesturePreview.Outcome
        if !enabled {
            outcome = .switchedOff
        } else if let application, excludedBundleIDs.contains(application) {
            outcome = .excludedApp
        } else if let command = command(for: event, application: application) {
            outcome = .runs(command.binding)
        } else {
            outcome = .nothing
        }
        return TrackpadGesturePreview(event: event, gesture: gesture, repeats: repeats, outcome: outcome)
    }
}

/// Thins a device's contact frames to at most one per `interval` of frame time, for a view that draws them. The
/// frame where the last finger lifts (or an unreadable one) always passes, so the drawing never keeps fingers
/// that are gone; repeated empty frames do not.
public struct TrackpadContactThrottle: Sendable {
    /// About 30 frames a second: smooth enough to follow a finger, a quarter of what the driver sends.
    public static let defaultInterval = 1.0 / 30
    /// Frame times jitter by a fraction of a millisecond; without slack a 120 Hz device would pass only every
    /// fifth frame instead of every fourth.
    static let slack = 0.001

    public let interval: Double
    private var lastAdmitted: Double?
    private var showsFingers = false

    public init(interval: Double = defaultInterval) {
        self.interval = interval.isFinite && interval > 0 ? interval : Self.defaultInterval
    }

    /// Whether to pass this frame on. `contacts` nil is an unreadable frame, shown as no fingers.
    public mutating func admit(contacts: [SwitcherGestureContact]?, timestamp: Double) -> Bool {
        let fingers = !(contacts?.isEmpty ?? true)
        guard fingers else {
            // Lifting clears the drawing at once, whatever the time; nothing more until fingers return.
            defer { showsFingers = false }
            return showsFingers
        }
        // A clock that went backwards (a new device, a wake) restarts the spacing.
        if let lastAdmitted, timestamp.isFinite, timestamp >= lastAdmitted, timestamp - lastAdmitted < interval - Self.slack { return false }
        lastAdmitted = timestamp.isFinite ? timestamp : nil
        showsFingers = true
        return true
    }

    /// Forget the spacing and the fingers: the next frame with fingers passes.
    public mutating func reset() {
        lastAdmitted = nil
        showsFingers = false
    }
}
