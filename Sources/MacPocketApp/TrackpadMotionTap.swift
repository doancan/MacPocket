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
    private let now: @Sendable () -> Double
    private let secureInput: @Sendable () -> Bool
    private let commandDown: @Sendable () -> Bool
    private let silence: @Sendable (UInt64, TrackpadSystemMotion) -> Void
    private var tipTrigger = TrackpadFullScreenTipTrigger()
    /// Called on the tap's thread, outside the lock, when a held-back Spaces swipe may deserve the full-screen tip.
    private let offerTip: @Sendable () -> Void

    /// `now` is the finger monitor's clock. `commandDown` reads ⌘ from the session's modifier state, in case a
    /// gesture event's own flags lack it. `silence` keeps MacPocket's gesture in a trackpad's current touch from
    /// running, once macOS got the motion.
    init(fingers: TrackpadFingerMonitor, now: @escaping @Sendable () -> Double = TrackpadFingerMonitor.uptime,
         secureInput: @escaping @Sendable () -> Bool,
         commandDown: @escaping @Sendable () -> Bool = { CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) },
         silence: @escaping @Sendable (UInt64, TrackpadSystemMotion) -> Void,
         offerTip: @escaping @Sendable () -> Void = {}) {
        self.fingers = fingers
        self.offerTip = offerTip
        self.now = now
        self.secureInput = secureInput
        self.commandDown = commandDown
        self.silence = silence
    }

    func publish(_ context: TrackpadSystemMotionPolicy.Context) {
        lock.lock()
        self.context = context
        lock.unlock()
    }

    /// Whether a dropped Spaces swipe may still offer the full-screen tip (`TrackpadFullScreenTipTrigger`).
    func armTip(_ armed: Bool) {
        lock.lock()
        tipTrigger.armed = armed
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
        let time = now()
        let drop = gate.shouldDrop(motion, at: time) { decide(motion) }
        let offer = tipTrigger.offer(motion, dropped: drop, at: time)
        lock.unlock()
        if offer { offerTip() }
        return drop ? nil : event
    }

    /// Runs under `lock`, at the start of a sequence only. The system calls (secure input, the session's ⌘) are
    /// made only when the motion is MacPocket's.
    private func decide(_ motion: TrackpadSystemMotionEvent) -> Bool {
        let touches = fingers.touches()
        var verdict = TrackpadSystemMotionPolicy.verdict(motion, context: context, touches: touches)
        // A password field anywhere: leave every gesture as it is, as the click does.
        if verdict != .pass, secureInput() { return false }
        if verdict == .holdBack, commandDown() {
            let withCommand = TrackpadSystemMotionEvent(motion: motion.motion, phase: motion.phase, horizontal: motion.horizontal, command: true)
            verdict = TrackpadSystemMotionPolicy.verdict(withCommand, context: context, touches: touches)
        }
        switch verdict {
        case .pass:
            return false
        case .holdBack:
            return true
        case .yield(let devices):
            for device in devices { silence(device, motion.motion) }
            return false
        }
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
