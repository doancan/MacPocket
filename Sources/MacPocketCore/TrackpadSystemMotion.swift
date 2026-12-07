import Foundation

/// A response of macOS to a trackpad motion that MacPocket can hold back while the same motion runs one of its own
/// gestures (ADR 0013).
public enum TrackpadSystemMotion: String, CaseIterable, Sendable {
    /// The app's pinch-to-zoom: magnify gesture events.
    case zoom
    /// The four-finger horizontal swipe between Spaces and full-screen apps: the Dock's swipe events.
    case spacesSwipe

    /// The slots that make the same motion.
    public var slots: [TrackpadGesture] {
        switch self {
        case .zoom: [.pinchClose, .pinchOpen]
        case .spacesSwipe: [.swipeLeft, .swipeRight]
        }
    }

    /// Fingers on the trackpad while macOS makes this response.
    public var fingers: Int {
        switch self {
        case .zoom: 2
        case .spacesSwipe: 4
        }
    }

    /// The arbiter's reading of the same touch once it is MacPocket's.
    public var claim: TrackpadSessionClaim {
        switch self {
        case .zoom: .pinch
        case .spacesSwipe: .swipe
        }
    }
}

/// A system gesture event, read from the raw values of a session event. The values are undocumented; ADR 0013
/// cites where each comes from. Anything else is not a system motion and is never held back.
public struct TrackpadSystemMotionEvent: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case mayBegin, began, changed
        /// Ended or cancelled: the sequence is over.
        case ended
        /// No phase, or one not known: follows the sequence it belongs to.
        case other
    }

    /// Event type of trackpad gesture events (magnify, rotate, swipe phases in their fields).
    public static let gestureEventType: Int64 = 29
    /// Event type of the gesture events the Dock consumes (Spaces, Mission Control, Launchpad).
    public static let dockControlEventType: Int64 = 30
    /// HID event types: a zoom is what apps receive as magnify; a dock swipe drives the Dock.
    public static let zoomHIDType: Int64 = 8
    public static let dockSwipeHIDType: Int64 = 23
    /// Gesture motion of a dock swipe moving left or right.
    public static let horizontalMotion: Int64 = 1

    public let motion: TrackpadSystemMotion
    public let phase: Phase
    /// Dock swipes: left or right, not up, down or a pinch. Always true for zoom.
    public let horizontal: Bool
    /// ⌘ was held: the person asked for macOS's own response.
    public let command: Bool

    public init(motion: TrackpadSystemMotion, phase: Phase, horizontal: Bool = true, command: Bool = false) {
        self.motion = motion
        self.phase = phase
        self.horizontal = horizontal
        self.command = command
    }

    /// Nil for anything but a zoom or a dock swipe.
    public init?(eventType: Int64, hidType: Int64, phase: Int64, swipeMotion: Int64, command: Bool) {
        switch (eventType, hidType) {
        case (Self.gestureEventType, Self.zoomHIDType): motion = .zoom; horizontal = true
        case (Self.dockControlEventType, Self.dockSwipeHIDType): motion = .spacesSwipe; horizontal = swipeMotion == Self.horizontalMotion
        default: return nil
        }
        self.phase = switch phase {
        case 128: .mayBegin
        case 1: .began
        case 2: .changed
        case 4, 8: .ended
        default: .other
        }
        self.command = command
    }
}

/// One decision per system gesture sequence, from its first event (may-begin or began) to its end. The receiver
/// (the app, the Dock) either gets the whole sequence or none of it, never a start without its end: whatever
/// changes in between (fingers, settings, the frontmost app) the sequence keeps its first verdict. An event that
/// belongs to no started sequence passes.
public struct TrackpadSystemMotionGate: Equatable, Sendable {
    /// A began this soon after a may-begin continues it; later, it is a new sequence and decides again.
    public static let mayBeginLifetime = TrackpadFingerBoard.maximumAge

    private struct Latch: Equatable, Sendable {
        let drop: Bool
        /// Only a may-begin so far, at this time: a began that follows soon keeps this verdict.
        var mayBeganAt: Double?
    }
    private var latches: [TrackpadSystemMotion: Latch] = [:]

    public init() {}

    /// No sequence is under way.
    public var isIdle: Bool { latches.isEmpty }

    /// Whether to drop the event at `time` (seconds on the caller's monotonic clock). `decide` runs only at the
    /// start of a sequence.
    public mutating func shouldDrop(_ event: TrackpadSystemMotionEvent, at time: Double, decide: () -> Bool) -> Bool {
        let motion = event.motion
        switch event.phase {
        case .mayBegin:
            let drop = decide()
            latches[motion] = Latch(drop: drop, mayBeganAt: time)
            return drop
        case .began:
            // A began right after its may-begin continues that sequence; any other began starts a new one, so a
            // sequence whose end never arrived, or a may-begin that led nowhere, cannot outlive the next.
            if let latch = latches[motion], let mayBeganAt = latch.mayBeganAt,
               time >= mayBeganAt, time - mayBeganAt <= Self.mayBeginLifetime {
                latches[motion]?.mayBeganAt = nil
                return latch.drop
            }
            let drop = decide()
            latches[motion] = Latch(drop: drop, mayBeganAt: nil)
            return drop
        case .changed, .other:
            return latches[motion]?.drop ?? false
        case .ended:
            defer { latches[motion] = nil }
            return latches[motion]?.drop ?? false
        }
    }

    public mutating func reset() { latches = [:] }
}

/// Whether a system gesture sequence that starts now is held back.
public enum TrackpadSystemMotionPolicy {
    /// What the main actor knows, copied for the tap thread.
    public struct Context: Equatable, Sendable {
        public var settings: TrackpadGestureSettings
        /// Bundle identifier of the frontmost app, as for the gestures themselves.
        public var application: String?
        /// Actions of the pinch and swipe slots that can run now.
        public var availableActions: Set<MouseButtonAction>
        /// Module running, Accessibility trusted and the page's trial mode off.
        public var accepting: Bool

        public init(settings: TrackpadGestureSettings = .init(), application: String? = nil,
                    availableActions: Set<MouseButtonAction> = [], accepting: Bool = false) {
            self.settings = settings
            self.application = application
            self.availableActions = availableActions
            self.accepting = accepting
        }
    }

    public enum Verdict: Equatable, Sendable {
        /// Not MacPocket's motion: macOS responds, MacPocket's gesture (if any) runs.
        case pass
        /// MacPocket's motion: macOS's response is held back.
        case holdBack
        /// MacPocket's motion, but ⌘ was held at the start: macOS responds, and MacPocket's gesture in these
        /// trackpads' current touches stays silent, so the motion does one thing.
        case yield(devices: [UInt64])
    }

    /// MacPocket's motion when everything says so: the option is on, the frontmost app runs an action for both
    /// directions of the motion, and a fresh touch with the motion's fingers is pending or claimed as that gesture. No fresh touch,
    /// another reading of it, or a vertical dock swipe passes. ⌘ then decides between holding back and yielding.
    public static func verdict(_ event: TrackpadSystemMotionEvent, context: Context, touches: [TrackpadTouchReading]) -> Verdict {
        let motion = event.motion
        guard context.accepting, event.horizontal, context.settings.blockedSystemMotions.contains(motion) else { return .pass }
        // Both directions, or holding back would cost the person one direction of macOS's motion for nothing.
        let assigned = motion.slots.allSatisfy { slot in
            let binding = context.settings.binding(for: slot, application: context.application)
            return binding.isExecutable && context.availableActions.contains(binding.action)
        }
        guard assigned else { return .pass }
        let devices = touches.filter { $0.fingers == motion.fingers && ($0.claim == .pending || $0.claim == motion.claim) }.map(\.device)
        guard !devices.isEmpty else { return .pass }
        return event.command ? .yield(devices: devices.sorted()) : .holdBack
    }

    public static func blocks(_ event: TrackpadSystemMotionEvent, context: Context, touches: [TrackpadTouchReading]) -> Bool {
        verdict(event, context: context, touches: touches) == .holdBack
    }
}
