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
        /// The person is asked to press a button: a Logitech control is reported instead of acting.
        var capturing = false
        /// macOS's scroll direction, which turns the side wheel's ordinary events around.
        var naturalScrolling = true
        /// Bumped by the main actor whenever a pending action must no longer run.
        var generation: UInt64 = 0
    }

    /// What the main actor should run, with what the tap saw when it decided.
    struct Request: Sendable {
        let binding: MouseButtonBinding
        let frontmostPID: pid_t?
        let frontmostLaunch: Date?
        let generation: UInt64

        init(_ binding: MouseButtonBinding, in snapshot: Snapshot) {
            self.binding = binding
            frontmostPID = snapshot.frontmostPID
            frontmostLaunch = snapshot.frontmostLaunch
            generation = snapshot.generation
        }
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
    private let detected: @Sendable (MouseButtonInput) -> Void

    /// The closures are called on the tap thread or the Logitech queue, outside the lock, and must hop to the main
    /// actor themselves.
    init(now: @escaping @Sendable () -> TimeInterval, secureInput: @escaping @Sendable () -> Bool = { IsSecureEventInputEnabled() },
         perform: @escaping @Sendable (Request) -> Void, tapWasReset: @escaping @Sendable () -> Void,
         detected: @escaping @Sendable (MouseButtonInput) -> Void = { _ in }) {
        self.now = now
        self.secureInput = secureInput
        self.perform = perform
        self.tapWasReset = tapWasReset
        self.detected = detected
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
            perform(Request(binding, in: current))
            return nil
        }
    }

    /// Acts on a diverted Logitech control, which reaches macOS as no event at all. Called on the Logitech queue.
    func handle(_ event: LogitechDeviceEngine.Event) {
        let live = liveSecureInput()
        let time = now()
        lock.lock()
        let current = snapshot
        let input: MouseButtonInput? = switch event {
        case .pressed(let cid): MouseButtonInput(logitechControl: cid)
        case .thumbWheel(let left): .thumbWheel(left: left, naturalScrolling: current.naturalScrolling)
        }
        guard let input, !current.capturing else {
            lock.unlock()
            if let input { detected(input) }
            return
        }
        let proposed = Self.resolve(input, in: current, secureInput: live)
        // A held button is reported once; only the wheel needs its burst folded into one action.
        let decision = input.isWheel ? router.wheel(input, at: time, proposed: proposed) : proposed.map { .perform($0) } ?? .pass
        lock.unlock()
        if case .perform(let binding) = decision { perform(Request(binding, in: current)) }
    }

    /// What the Logitech devices should hand over now: controls whose action would run in the app in front, and the
    /// thumb wheel only when both directions have one, since a diverted wheel no longer scrolls. While a button is
    /// being detected, everything. During secure input no action runs, so nothing is taken: a diverted wheel would neither
    /// scroll nor act.
    static func logitechRequest(for snapshot: Snapshot, secureInput: Bool) -> LogitechDivertRequest {
        guard !snapshot.capturing else { return .everything }
        guard !secureInput else { return .only(.init()) }
        let settings = snapshot.settings
        let profile = snapshot.frontmost.flatMap { settings.profiles[$0] } ?? [:]
        let controls = Set(settings.bindings.keys).union(profile.keys)
            .compactMap { Int($0).flatMap(MouseButtonInput.init(rawValue:)) }
            .filter { $0.logitechControl != nil && resolve($0, in: snapshot, secureInput: false) != nil }
        let wheel = MouseButtonInput.common.filter(\.isWheel).allSatisfy { resolve($0, in: snapshot, secureInput: false) != nil }
        return .only(LogitechDiverts(controls: Set(controls.compactMap(\.logitechControl)), thumbWheel: wheel))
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
