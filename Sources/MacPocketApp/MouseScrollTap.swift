import AppKit
import MacPocketCore

/// The scroll tap's decisions, on the tap's own thread, so trackpad and Magic Mouse scrolling never waits for the
/// main thread. Continuous events get their direction here from a snapshot the main actor publishes. Notched wheel
/// events go to the main actor as before (`wheel`), since button assignments may claim them and the wheel settings
/// glide from there.
final class MouseScrollTapHandler: TrackpadTapHandling, @unchecked Sendable {
    // Safe to share: `snapshot`, `latch` and `tap` are only touched under `lock`; the closures are Sendable.

    /// What the main actor knows, copied for the tap thread.
    struct Snapshot: Equatable, Sendable {
        var settings = MouseScrollSettings()
        /// Bundle identifier of the frontmost app.
        var frontmost: String?

        var excluded: Bool { frontmost.map(settings.excludedBundleIDs.contains) ?? false }
    }

    static let events = TrackpadEventTap.mask([CGEventType.scrollWheel.rawValue])

    private let lock = NSLock()
    private var snapshot = Snapshot()
    private var latch = ScrollGestureLatch()
    private var tap: CFMachPort?
    private let origin: @Sendable (CGEvent) -> PointerEventOrigin
    private let wheel: @Sendable (CGEvent) -> Bool

    /// `wheel` handles a notched wheel event and returns false to drop it; it is called on the tap thread.
    init(origin: @escaping @Sendable (CGEvent) -> PointerEventOrigin = { PointerSenderDirectory.shared.origin(of: $0) },
         wheel: @escaping @Sendable (CGEvent) -> Bool) {
        self.origin = origin
        self.wheel = wheel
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
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return wheel(event) ? event : nil }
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
}
