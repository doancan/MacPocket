import AppKit
import MacPocketCore

/// Close Protection's decisions, on the tap's own thread: every key press on the Mac passes through this tap while
/// a guard is on, so it must never wait for MacPocket's main thread. It decides from a snapshot the main actor
/// publishes and hands the visible effects (the hint, the timer, the re-sent shortcut) to the main actor.
final class QuitGuardTapHandler: TrackpadTapHandling, @unchecked Sendable {
    // Safe to share: `snapshot`, `machine` and `tap` are only touched under `lock`; `perform` and `now` are Sendable.

    /// What the main actor knows, copied for the tap thread.
    struct Snapshot: Equatable, Sendable {
        var settings = QuitGuardSettings()
        /// Key codes of ⌘Q and ⌘W on the current layout.
        var keys = GuardedShortcutKeys.ansi
        /// Bundle identifier of the frontmost app.
        var frontmost: String?
    }

    static let events = TrackpadEventTap.mask([CGEventType.keyDown.rawValue, CGEventType.keyUp.rawValue,
                                               CGEventType.flagsChanged.rawValue])

    private let lock = NSLock()
    private var snapshot = Snapshot()
    private var machine = QuitGuard()
    private var tap: CFMachPort?
    private let now: @Sendable () -> TimeInterval
    private let perform: @Sendable ([QuitGuard.Effect]) -> Void

    /// `perform` receives the effects of a decision, on the tap thread, outside the lock; the event's own fate
    /// (pass or swallow) is already decided by then.
    init(now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         perform: @escaping @Sendable ([QuitGuard.Effect]) -> Void) {
        self.now = now
        self.perform = perform
    }

    func publish(_ snapshot: Snapshot) {
        lock.lock()
        self.snapshot = snapshot
        lock.unlock()
    }

    var isHolding: Bool {
        lock.lock()
        defer { lock.unlock() }
        return machine.isHolding
    }

    func attach(_ tap: CFMachPort?) {
        lock.lock()
        self.tap = tap
        machine = QuitGuard()
        lock.unlock()
    }

    /// Key events went by unseen while the tap was off, a release among them: the hold in progress is dropped,
    /// so it can never run out and quit the app. A first press waiting for its second is dropped with its hint.
    func reenable() {
        lock.lock()
        let hadHint = machine.isShowingHint
        machine = QuitGuard()
        let tap = self.tap
        lock.unlock()
        if hadHint { perform([.hideHint]) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// The timer's step, on the main actor. `isPressed` says whether a key and ⌘ are down right now. It is asked
    /// under the lock, so the tap thread cannot end the hold and start another between the question and the
    /// decision. It must be quick and must not call back into this handler.
    func tick(isPressed: (CGKeyCode) -> Bool) -> [QuitGuard.Effect] {
        lock.lock()
        defer { lock.unlock() }
        let heldKey = machine.heldShortcut.map { CGKeyCode(snapshot.keys.keyCode(for: $0)) }
        let settings = snapshot.settings
        return machine.handle(.tick(at: now(), stillHeld: heldKey.map(isPressed) ?? false), mode: settings.mode(for:),
                              holdDuration: settings.holdDuration, doublePressInterval: settings.doublePressInterval)
    }

    func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy?) -> CGEvent? {
        let effects: [QuitGuard.Effect]
        switch type {
        case .keyDown:
            // Most keys stop here, before the lock: only ⌘ alone with an unmarked key can be a guarded shortcut.
            guard Self.commandAlone(event.flags),
                  !QuitGuardService.passesUntouched(source: event.getIntegerValueField(.eventSourceUserData)) else { return event }
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            lock.lock()
            guard let shortcut = snapshot.keys.shortcut(forKeyCode: code), snapshot.settings.protects(snapshot.frontmost) else {
                lock.unlock()
                return event
            }
            let settings = snapshot.settings
            effects = machine.handle(.keyDown(shortcut, isRepeat: isRepeat, at: now(), app: snapshot.frontmost), mode: settings.mode(for:),
                                     holdDuration: settings.holdDuration, doublePressInterval: settings.doublePressInterval)
            lock.unlock()
        case .keyUp, .flagsChanged:
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            lock.lock()
            let released = type == .keyUp ? snapshot.keys.shortcut(forKeyCode: code) != nil : !event.flags.contains(.maskCommand)
            guard machine.isHolding, released else {
                lock.unlock()
                return event
            }
            let settings = snapshot.settings
            effects = machine.handle(.released(at: now()), mode: settings.mode(for:), holdDuration: settings.holdDuration,
                                     doublePressInterval: settings.doublePressInterval)
            lock.unlock()
        default:
            return event
        }
        if !effects.isEmpty { perform(effects) }
        return Self.keeps(effects) ? event : nil
    }

    /// Whether the original event goes through: the last pass or swallow decides, and none means it passes.
    static func keeps(_ effects: [QuitGuard.Effect]) -> Bool {
        effects.last { $0 == .pass || $0 == .swallow } != .swallow
    }

    /// ⌘ without ⇧, ⌥ or ⌃.
    static func commandAlone(_ flags: CGEventFlags) -> Bool {
        flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]) == .maskCommand
    }
}
