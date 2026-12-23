import AppKit
import MacPocketCore

/// The scroll tap's decisions, on the tap's own thread, so no scrolling waits for the main thread. Every event is
/// decided here from a snapshot the main actor publishes: a continuous event's direction, and a notched wheel's
/// direction and line rewrite. Only a smooth glide, which posts its own events frame by frame, runs on the main
/// actor (`glide`).
final class MouseScrollTapHandler: TrackpadTapHandling, @unchecked Sendable {
    // Safe to share: `snapshot`, `latch` and `tap` are only touched under `lock`; the closures are Sendable.

    /// What the main actor knows, copied for the tap thread.
    struct Snapshot: Equatable, Sendable {
        /// The settings that act in the frontmost app, its own ones applied.
        let settings: MouseScrollSettings
        /// The frontmost app is switched off: its scrolling is left alone.
        let excluded: Bool

        /// Resolved here, when an app comes forward or a setting changes, so an event costs no lookup.
        init(settings: MouseScrollSettings = .init(), frontmost: String? = nil) {
            self.settings = settings.effective(in: frontmost)
            excluded = frontmost.map { !settings.appEnabled(in: $0) } ?? false
        }
    }

    static let events = TrackpadEventTap.mask([CGEventType.scrollWheel.rawValue])

    private let lock = NSLock()
    private var snapshot = Snapshot()
    private var latch = ScrollGestureLatch()
    private var tap: CFMachPort?
    /// What a notched wheel event asks of the main actor's glide.
    enum GlideRequest: Equatable, Sendable {
        /// A mouse-button binding took the event, or the app is excluded: a glide under way ends.
        case stop
        /// Glide this many points.
        case add(vertical: Double, horizontal: Double)
    }

    private let origin: @Sendable (CGEvent) -> PointerEventOrigin
    private let claimed: @Sendable (CGEvent) -> Bool
    private let negateHIDScroll: @Sendable (CGEvent, Bool, Bool) -> Void
    private let glide: @Sendable (GlideRequest) -> Void

    /// `claimed` says whether a mouse-button binding takes a notched event; `glide` is called on the tap thread,
    /// outside the lock, and must hop to the main actor itself.
    init(origin: @escaping @Sendable (CGEvent) -> PointerEventOrigin = { PointerSenderDirectory.shared.origin(of: $0) },
         claimed: @escaping @Sendable (CGEvent) -> Bool = { MouseInputClaims.claims($0) },
         negateHIDScroll: @escaping @Sendable (CGEvent, Bool, Bool) -> Void = { HIDEventAccess.shared.negateScroll(of: $0, vertical: $1, horizontal: $2) },
         glide: @escaping @Sendable (GlideRequest) -> Void) {
        self.origin = origin
        self.claimed = claimed
        self.negateHIDScroll = negateHIDScroll
        self.glide = glide
    }

    func publish(_ snapshot: Snapshot) {
        lock.lock()
        self.snapshot = snapshot
        lock.unlock()
    }

    func attach(_ tap: CFMachPort?) {
        lock.lock()
        self.tap = tap
        latch.reset()
        lock.unlock()
    }

    /// Events went by untouched while the tap was off: the next gesture decides afresh.
    func reenable() {
        lock.lock()
        latch.reset()
        let tap = self.tap
        lock.unlock()
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy?) -> CGEvent? {
        guard type == .scrollWheel, event.getIntegerValueField(.eventSourceUserData) != MouseScrollService.marker else { return event }
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return wheel(event) }
        let phases = ScrollEventPhases(scroll: event.getIntegerValueField(.scrollWheelEventScrollPhase),
                                       momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase))
        lock.lock()
        let current = snapshot
        let flip = latch.decision(for: phases) {
            !current.excluded && MouseScrollService.shouldReverse(event, settings: current.settings, origin: origin)
        }
        lock.unlock()
        if flip { MouseScrollService.reverse(event) }
        return event
    }

    /// A notched wheel event: its direction, then its line rewrite or a glide in its place. Nil drops it.
    private func wheel(_ event: CGEvent) -> CGEvent? {
        if claimed(event) {
            glide(.stop)
            return event
        }
        lock.lock()
        let current = snapshot
        lock.unlock()
        guard !current.excluded else { return event }
        // A notch has no phases: each is decided on its own.
        if MouseScrollService.shouldReverse(event, settings: current.settings, origin: origin) { MouseScrollService.reverse(event) }
        let plan = MouseScrollTransform.plan(vertical: Int32(clamping: event.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                                             horizontal: Int32(clamping: event.getIntegerValueField(.scrollWheelEventDeltaAxis2)),
                                             isContinuous: false, settings: current.settings,
                                             modifiers: MouseScrollService.modifiers(event.flags))
        switch plan {
        case .pass:
            return event
        case let .lines(vertical, horizontal):
            // The HID event's own values follow the new signs, as `reverse` keeps them for the direction.
            let turned = (MouseScrollService.opposite(Int64(vertical), event.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                          MouseScrollService.opposite(Int64(horizontal), event.getIntegerValueField(.scrollWheelEventDeltaAxis2)))
            if turned.0 || turned.1 { negateHIDScroll(event, turned.0, turned.1) }
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(vertical))
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(horizontal))
            // Apps that read point or fixed-point deltas must see the same distance.
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(vertical))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(horizontal))
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(Double(vertical) * MouseScrollSettings.pointsPerLine))
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(Double(horizontal) * MouseScrollSettings.pointsPerLine))
            return event
        case let .glide(vertical, horizontal):
            glide(.add(vertical: vertical, horizontal: horizontal))
            return nil
        }
    }
}
