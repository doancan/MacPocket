import AppKit
import Carbon
import MacPocketCore

/// The mouse-button tap's decisions, on the tap's own thread. The tap also sees every scroll event, trackpad
/// included, so it must never wait for the main thread: it decides from a snapshot the main actor publishes and
/// hands an action to run to the main actor.
final class MouseButtonTapHandler: TrackpadTapHandling, @unchecked Sendable {
    // Safe to share: `snapshot`, `router` and `tap` are only touched under `lock`; the closures are Sendable.

    /// What the main actor knows, copied for the tap thread.
    struct Snapshot: Equatable, Sendable {
        var settings = MouseButtonSettings()
        /// The frontmost app: its bundle identifier for the bindings, its process and launch for the action's check.
        var frontmost: String?
        var frontmostPID: pid_t?
        var frontmostLaunch: Date?
        /// Module running and enabled, session active and awake, not recording a shortcut or capturing a button,
        /// and Accessibility trusted (when real input is used). Secure input is read live on the tap thread.
        var accepting = false
        /// Whether secure input stops the bindings (false only for the stand-in service of tests and checks).
        var honoursSecureInput = true
        /// Actions that can run now.
        var availableActions: Set<MouseButtonAction> = []
        /// Bumped by the main actor whenever a pending action must no longer run.
        var generation: UInt64 = 0
    }

    /// What the main actor should run, with what the tap saw when it decided.
    struct Request: Sendable {
        let binding: MouseButtonBinding
        let frontmostPID: pid_t?
        let frontmostLaunch: Date?
        let generation: UInt64
    }

    static let events = TrackpadEventTap.mask([CGEventType.otherMouseDown.rawValue, CGEventType.otherMouseUp.rawValue,
                                               CGEventType.otherMouseDragged.rawValue, CGEventType.scrollWheel.rawValue])

    private let lock = NSLock()
    private var snapshot = Snapshot()
    private var router = MouseButtonRouter()
    private var tap: CFMachPort?
    private let now: @Sendable () -> TimeInterval
    private let secureInput: @Sendable () -> Bool
    private let perform: @Sendable (Request) -> Void
    private let tapWasReset: @Sendable () -> Void

    /// `perform` and `tapWasReset` are called on the tap thread, outside the lock, and must hop to the main actor
    /// themselves.
    init(now: @escaping @Sendable () -> TimeInterval, secureInput: @escaping @Sendable () -> Bool = { IsSecureEventInputEnabled() },
         perform: @escaping @Sendable (Request) -> Void, tapWasReset: @escaping @Sendable () -> Void) {
        self.now = now
        self.secureInput = secureInput
        self.perform = perform
        self.tapWasReset = tapWasReset
    }

    func publish(_ snapshot: Snapshot) {
        lock.lock()
        self.snapshot = snapshot
        lock.unlock()
    }

    func resetRouter() {
        lock.lock()
        router.reset()
        lock.unlock()
    }

    var pressedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return router.pressed.count
    }

    func attach(_ tap: CFMachPort?) {
        lock.lock()
        self.tap = tap
        lock.unlock()
    }

    /// Always turned back on: a tap left off while capturing or recording a shortcut would stay off for good.
    /// Pairs in flight are forgotten and pending actions dropped, as releases went by unseen.
    func reenable() {
        lock.lock()
        router.reset()
        let tap = self.tap
        lock.unlock()
        tapWasReset()
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Whether the bindings would act on this notched side-wheel event; the scroll tap leaves such an event alone.
    func claims(_ event: CGEvent) -> Bool {
        guard !Self.isSynthetic(event), let input = Self.wheelInput(event) else { return false }
        let live = liveSecureInput()
        lock.lock()
        defer { lock.unlock() }
        return Self.resolve(input, in: snapshot, secureInput: live) != nil
    }

    func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy?) -> CGEvent? {
        // MacPocket's own events (posted actions, the trackpad's three-finger click turned middle button) pass.
        guard !Self.isSynthetic(event) else { return event }
        let input: MouseButtonInput?
        let phase: MouseButtonRouter.Phase?
        switch type {
        case .scrollWheel:
            // Trackpad and Magic Mouse scrolling is continuous and never a side-wheel binding: it stops here.
            guard let wheel = Self.wheelInput(event) else { return event }
            input = wheel
            phase = nil
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            input = MouseButtonInput(rawValue: Int(event.getIntegerValueField(.mouseEventButtonNumber)))
            phase = type == .otherMouseDown ? .down : type == .otherMouseUp ? .up : .drag
        default:
            return event
        }
        let live = liveSecureInput()
        let time = now()
        lock.lock()
        let current = snapshot
        let proposed = input.flatMap { Self.resolve($0, in: current, secureInput: live) }
        let decision: MouseButtonRouter.Decision
        if let phase {
            decision = router.button(Int(event.getIntegerValueField(.mouseEventButtonNumber)), phase: phase, proposed: proposed)
        } else if let input {
            // Timed when handled, not from `event.timestamp`, whose unit cannot be relied on.
            decision = router.wheel(input, at: time, proposed: proposed)
        } else {
            decision = .pass
        }
        lock.unlock()
        switch decision {
        case .pass:
            return event
        case .consume:
            return nil
        case .perform(let binding):
            perform(Request(binding: binding, frontmostPID: current.frontmostPID, frontmostLaunch: current.frontmostLaunch,
                            generation: current.generation))
            return nil
        }
    }

    private func liveSecureInput() -> Bool {
        lock.lock()
        let honours = snapshot.honoursSecureInput
        lock.unlock()
        return honours && secureInput()
    }

    static func resolve(_ input: MouseButtonInput, in snapshot: Snapshot, secureInput: Bool) -> MouseButtonBinding? {
        guard snapshot.accepting, !secureInput else { return nil }
        let binding = snapshot.settings.binding(for: input, application: snapshot.frontmost)
        guard binding.isExecutable(on: input), snapshot.availableActions.contains(binding.action) else { return nil }
        return binding
    }

    static func isSynthetic(_ event: CGEvent) -> Bool {
        let value = event.getIntegerValueField(.eventSourceUserData)
        return value == MouseButtonService.marker || value == MouseScrollService.marker
    }

    static func wheelInput(_ event: CGEvent) -> MouseButtonInput? {
        let points = (event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1), event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2))
        let fixed = (event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2))
        let lines = (Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)), Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)))
        let delta = points.0 != 0 || points.1 != 0 ? points : (fixed.0 != 0 || fixed.1 != 0 ? fixed : lines)
        return .wheel(vertical: delta.0, horizontal: delta.1, continuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0)
    }
}
