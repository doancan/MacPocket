import AppKit
import MacPocketCore

/// Holds back macOS's own response to a pinch or four-finger swipe that runs a MacPocket gesture (ADR 0013), on
/// the tap's own thread. It reads only a context the main actor publishes and the finger monitor's touches, so
/// every gesture event on the Mac is decided without waiting for anything.
final class TrackpadMotionHandler: TrackpadTapHandling, @unchecked Sendable {
    /// Session event types of the events read here (`TrackpadSystemMotionEvent`).
    static let events = TrackpadEventTap.mask([UInt32(TrackpadSystemMotionEvent.gestureEventType), UInt32(TrackpadSystemMotionEvent.dockControlEventType)])
    /// Undocumented session event fields; ADR 0013 cites their sources.
    private static let hidTypeField = CGEventField(rawValue: 110)
    private static let swipeMotionField = CGEventField(rawValue: 123)
    private static let phaseField = CGEventField(rawValue: 132)

    private let lock = NSLock()
    private var context = TrackpadSystemMotionPolicy.Context()
    private var gate = TrackpadSystemMotionGate()
    private var tap: CFMachPort?
    private let fingers: TrackpadFingerMonitor
    private let commandDown: @Sendable () -> Bool

    /// `commandDown` reads ⌘ from the session's modifier state, in case a gesture event's own flags lack it.
    init(fingers: TrackpadFingerMonitor,
         commandDown: @escaping @Sendable () -> Bool = { CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) }) {
        self.fingers = fingers
        self.commandDown = commandDown
    }

    func publish(_ context: TrackpadSystemMotionPolicy.Context) {
        lock.lock()
        self.context = context
        lock.unlock()
    }

    /// A new or removed tap starts with no sequence: events of one that began under an earlier tap pass.
    func attach(_ tap: CFMachPort?) {
        lock.lock()
        self.tap = tap
        gate.reset()
        lock.unlock()
    }

    /// Events that arrived while the tap was off went through; whatever follows passes too, so a sequence whose
    /// middle reached its receiver also gets its end.
    func reenable() {
        lock.lock()
        gate.reset()
        let tap = self.tap
        lock.unlock()
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Nil drops the event. Anything that is not a zoom or a dock swipe passes untouched.
    func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy? = nil) -> CGEvent? {
        guard let motion = Self.motionEvent(type, event) else { return event }
        lock.lock()
        defer { lock.unlock() }
        let drop = gate.shouldDrop(motion) {
            // ⌘ is read only for a start: the session state is a system call, the event's flags are not.
            let started = motion.command || commandDown() ? TrackpadSystemMotionEvent(motion: motion.motion, phase: motion.phase,
                                                                                    horizontal: motion.horizontal, command: true) : motion
            return TrackpadSystemMotionPolicy.blocks(started, context: context, touches: fingers.touches())
        }
        return drop ? nil : event
    }

    static func motionEvent(_ type: CGEventType, _ event: CGEvent) -> TrackpadSystemMotionEvent? {
        let eventType = Int64(type.rawValue)
        guard eventType == TrackpadSystemMotionEvent.gestureEventType || eventType == TrackpadSystemMotionEvent.dockControlEventType,
              let hidTypeField, let swipeMotionField, let phaseField else { return nil }
        return TrackpadSystemMotionEvent(eventType: eventType, hidType: event.getIntegerValueField(hidTypeField),
                                         phase: event.getIntegerValueField(phaseField),
                                         swipeMotion: event.getIntegerValueField(swipeMotionField),
                                         command: event.flags.contains(.maskCommand))
    }
}
