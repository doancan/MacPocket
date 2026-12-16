import AppKit
import MacPocketCore

/// The fingers on each trackpad and the arbiter's reading of their touch, written by the contact stream's callback
/// thread and read by the click and motion taps' threads. Every reading is stamped with `now` on arrival, the same
/// clock the taps read.
final class TrackpadFingerMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var board = TrackpadFingerBoard()
    /// The clock every reading is stamped with; the motion handler reads the same one.
    let now: @Sendable () -> Double

    init(now: @escaping @Sendable () -> Double = TrackpadFingerMonitor.uptime) { self.now = now }

    /// Seconds on a monotonic clock that does not run during sleep.
    static func uptime() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000 }

    func record(device: UInt64, contacts: [SwitcherGestureContact]?, claim: TrackpadSessionClaim? = nil) {
        let time = now()
        lock.lock()
        board.record(device: device, fingers: contacts?.count, claim: claim, at: time)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        board.reset()
        lock.unlock()
    }

    /// The most fingers on a trackpad that reported within `TrackpadFingerBoard.maximumAge`; nil when none did.
    func current() -> Int? {
        let time = now()
        lock.lock()
        defer { lock.unlock() }
        return board.fingers(at: time)
    }

    /// The touches on trackpads that reported within `TrackpadFingerBoard.maximumAge`.
    func touches() -> [TrackpadTouchReading] {
        let time = now()
        lock.lock()
        defer { lock.unlock() }
        return board.touches(at: time)
    }
}

/// The click tap's decisions, on the tap's own thread. It reads only a snapshot the main actor publishes and the
/// finger monitor: no Accessibility, no app lookups, nothing slow, because every left click on the Mac waits for it.
final class TrackpadClickHandler: TrackpadTapHandling, @unchecked Sendable {
    /// What the main actor knows, copied for the tap thread.
    struct Snapshot: Equatable, Sendable {
        var settings = TrackpadGestureSettings()
        /// The system's three-finger drag is on: nothing is converted.
        var systemThreeFingerDrag = false
        /// Bundle identifier of the frontmost app, as for the other gestures (not the window under the pointer).
        var application: String?
        /// Actions of the click slot that can run now.
        var availableActions: Set<MouseButtonAction> = []
        /// Module running, Accessibility trusted and the page's trial mode off.
        var accepting = false
    }

    private let lock = NSLock()
    private var snapshot = Snapshot()
    private var pairing = TrackpadClickPairing()
    private var lastConversion = -Double.infinity
    private var tap: CFMachPort?
    private let fingers: TrackpadFingerMonitor
    private let now: @Sendable () -> Double
    private let secureInput: @Sendable () -> Bool
    private let perform: @Sendable (MouseButtonBinding) -> Void
    private let becameIdle: @Sendable () -> Void
    private let leftButtonIsDown: @Sendable () -> Bool
    private let releaseMiddleButton: @Sendable (CGEventTapProxy?) -> Void

    /// `perform` and `becameIdle` are called on the tap thread and must hop to the main actor themselves.
    /// `leftButtonIsDown` reads the physical button; `releaseMiddleButton` posts the middle-button up a lost release
    /// owed the system (tests inject recorders for both).
    init(fingers: TrackpadFingerMonitor, now: @escaping @Sendable () -> Double = TrackpadFingerMonitor.uptime,
         secureInput: @escaping @Sendable () -> Bool, perform: @escaping @Sendable (MouseButtonBinding) -> Void,
         becameIdle: @escaping @Sendable () -> Void,
         leftButtonIsDown: @escaping @Sendable () -> Bool = { CGEventSource.buttonState(.hidSystemState, button: .left) },
         releaseMiddleButton: @escaping @Sendable (CGEventTapProxy?) -> Void = TrackpadClickHandler.postMiddleButtonUp) {
        self.fingers = fingers
        self.now = now
        self.secureInput = secureInput
        self.perform = perform
        self.becameIdle = becameIdle
        self.leftButtonIsDown = leftButtonIsDown
        self.releaseMiddleButton = releaseMiddleButton
    }

    /// A marked middle-button up at the pointer, inserted where the tap sits when there is a proxy.
    static func postMiddleButtonUp(_ proxy: CGEventTapProxy?) {
        let location = CGEvent(source: nil)?.location ?? .zero
        guard let up = CGEvent(mouseEventSource: nil, mouseType: .otherMouseUp, mouseCursorPosition: location, mouseButton: .center) else { return }
        up.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        up.setIntegerValueField(.eventSourceUserData, value: SystemInputActions.marker)
        if let proxy { up.tapPostEvent(proxy) } else { up.post(tap: .cgSessionEventTap) }
    }

    func publish(_ snapshot: Snapshot) {
        lock.lock()
        self.snapshot = snapshot
        lock.unlock()
    }

    func attach(_ tap: CFMachPort?) {
        lock.lock()
        self.tap = tap
        lock.unlock()
    }

    /// No converted press is waiting for its release, so the tap can be removed without leaving a button down.
    var isIdle: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pairing.isIdle
    }

    /// The left button's events, for `TrackpadEventTap`.
    static let events = TrackpadEventTap.mask([CGEventType.leftMouseDown, .leftMouseUp, .leftMouseDragged].map(\.rawValue))

    /// Seconds since a press was last converted: such a press is also a three-finger tap, which must not act again.
    var secondsSinceConversion: Double {
        let time = now()
        lock.lock()
        defer { lock.unlock() }
        return time - lastConversion
    }

    /// The system turns a tap off after a slow callback or on user input; turn it straight back on. The pairing
    /// is kept while the trackpad is still pressed, so its release still becomes the matching middle-button up. If
    /// the release slipped through while the tap was off, the system still holds the middle button: lift it now.
    func reenable() {
        lock.lock()
        let tap = self.tap
        let releasedWhileOff = !pairing.isIdle && !leftButtonIsDown()
        let owesMiddleUp = releasedWhileOff && pairing.holdsMiddleButton
        if releasedWhileOff { pairing.reset() }
        lock.unlock()
        if owesMiddleUp { releaseMiddleButton(nil) }
        if releasedWhileOff { becameIdle() }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// The event to deliver, or nil to swallow it. Converted events carry `SystemInputActions.marker`, so
    /// MacPocket's other taps let them through: the mouse-button tap only acts on unmarked middle and side buttons.
    func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy? = nil) -> CGEvent? {
        let phase: TrackpadClickPairing.Phase
        switch type {
        case .leftMouseDown: phase = .down
        case .leftMouseDragged: phase = .drag
        case .leftMouseUp: phase = .up
        default: return event
        }
        let synthetic = event.getIntegerValueField(.eventSourceUserData) == SystemInputActions.marker
        lock.lock()
        let wasHeld = !pairing.isIdle
        // A new physical press while the middle button is still down means its release was lost: lift it first.
        let lost = phase == .down && !synthetic && pairing.holdsMiddleButton
        if lost { releaseMiddleButton(proxy) }
        let output = pairing.handle(phase, synthetic: synthetic) { decide() }
        if phase == .down, output != .pass { lastConversion = now() }
        let releasedLast = wasHeld && pairing.isIdle
        lock.unlock()
        if releasedLast { becameIdle() }
        return apply(output, phase: phase, to: event)
    }

    /// Runs under `lock`. Cheapest checks first: most clicks stop at the finger count.
    private func decide() -> TrackpadClickConversion? {
        guard snapshot.accepting, let count = fingers.current(), count == TrackpadClickPolicy.fingers,
              snapshot.settings.convertsClicks(systemThreeFingerDrag: snapshot.systemThreeFingerDrag) else { return nil }
        let binding = snapshot.settings.binding(for: .threeFingerClick, application: snapshot.application)
        return TrackpadClickPolicy.conversion(fingers: count, secureInput: secureInput(), binding: binding,
                                              available: snapshot.availableActions.contains(binding.action))
    }

    private func apply(_ output: TrackpadClickPairing.Output, phase: TrackpadClickPairing.Phase, to event: CGEvent) -> CGEvent? {
        switch output {
        case .pass:
            return event
        case .middleButton:
            event.type = switch phase {
            case .down: .otherMouseDown
            case .drag: .otherMouseDragged
            case .up: .otherMouseUp
            }
            event.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            event.setIntegerValueField(.eventSourceUserData, value: SystemInputActions.marker)
            return event
        case .option:
            event.flags.insert(.maskAlternate)
            event.setIntegerValueField(.eventSourceUserData, value: SystemInputActions.marker)
            return event
        case .swallow:
            return nil
        case .perform(let binding):
            perform(binding)
            return nil
        }
    }
}

/// What a trackpad event tap calls on its own thread.
protocol TrackpadTapHandling: AnyObject, Sendable {
    /// The tap to turn back on when the system disables it; nil once it is removed.
    func attach(_ tap: CFMachPort?)
    /// The system turned the tap off (a slow callback, user input); turn it back on.
    func reenable()
    /// The event to deliver, or nil to swallow it.
    func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy?) -> CGEvent?
}

/// A running trackpad tap: `TrackpadEventTap`, or a stand-in in tests.
protocol TrackpadEventTapping: AnyObject {
    func stop()
}

/// A session event tap on a thread of its own: a busy main thread must never hold up input in other apps.
/// Removing it stops the thread.
final class TrackpadEventTap: TrackpadEventTapping, @unchecked Sendable {
    /// The callback's context. The tap thread holds this object until its run loop returns, so a callback in
    /// flight during `stop` still finds its handler.
    private final class Context {
        let handler: any TrackpadTapHandling
        init(_ handler: any TrackpadTapHandling) { self.handler = handler }
    }

    private let tap: CFMachPort
    private let source: CFRunLoopSource
    private let context: Context
    private let lock = NSLock()
    private var runLoop: CFRunLoop?
    private var stopped = false

    private init(tap: CFMachPort, source: CFRunLoopSource, context: Context) {
        self.tap = tap
        self.source = source
        self.context = context
    }

    static func mask(_ types: [UInt32]) -> CGEventMask { types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << CGEventMask($1) } }

    /// Nil when the system refuses the tap (Accessibility not granted, or revoked meanwhile).
    /// `location` is the session by default; the HID level runs ahead of every session tap.
    static func start(handler: any TrackpadTapHandling, events: CGEventMask, name: String,
                      location: CGEventTapLocation = .cgSessionEventTap) -> TrackpadEventTap? {
        let callback: CGEventTapCallBack = { proxy, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let handler = Unmanaged<Context>.fromOpaque(context).takeUnretainedValue().handler
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                handler.reenable()
                return Unmanaged.passUnretained(event)
            }
            return handler.handle(type, event, proxy: proxy).map { Unmanaged.passUnretained($0) }
        }
        let context = Context(handler)
        guard let created = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: events,
                                              callback: callback, userInfo: Unmanaged.passUnretained(context).toOpaque()) else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(nil, created, 0) else {
            CFMachPortInvalidate(created)
            return nil
        }
        let eventTap = TrackpadEventTap(tap: created, source: source, context: context)
        handler.attach(created)
        let thread = Thread { eventTap.run() }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
        return eventTap
    }

    private func run() {
        let current = CFRunLoopGetCurrent()
        lock.lock()
        let cancelled = stopped
        if !cancelled { runLoop = current }
        lock.unlock()
        guard !cancelled else { return }
        CFRunLoopAddSource(current, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        // Returns once the source is invalidated or the loop is stopped.
        CFRunLoopRun()
    }

    func stop() {
        lock.lock()
        stopped = true
        let runLoop = self.runLoop
        lock.unlock()
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopSourceInvalidate(source)
        CFMachPortInvalidate(tap)
        if let runLoop { CFRunLoopStop(runLoop) }
    }
}
