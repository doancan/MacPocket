import AppKit
@preconcurrency import Carbon
import MacPocketCore
import MacPocketShared

/// Owns the switcher's global key registrations: the Carbon hotkey handler and pairs (forward, ⇧ reverse), and
/// the ⌘Tab guardian lease that takes the system switcher's keys while a ⌘Tab shortcut is registered. Talks to
/// the OS only through `SwitcherHotkeyRegistration`, so rollback and guardian loss stay testable. The controller
/// decides when to register (module state, recorder, exceptions); this type decides how and reports the outcome.
@MainActor
final class SwitcherHotkeyRegistrar {
    private static let signature: OSType = 0x4D505357 // 'MPSW'

    private let registration: SwitcherHotkeyRegistration
    private let notify: @MainActor (_ message: String, _ symbol: String, _ duration: Duration) -> Void
    private let reportShortcuts: @MainActor ([SwitcherShortcutReport]) -> Void
    private var keyRefs: [EventHotKeyRef] = []
    /// Carbon hotkey id → (shortcut index, reverse).
    private var hotkeyMap: [UInt32: (index: Int, backwards: Bool)] = [:]
    private var handler: EventHandlerRef?
    private var onHotkey: (@MainActor (UInt32, TimeInterval) -> Void)?
    private var registeredSignature = ""
    /// The guardian holding ⌘Tab now. Starting and stopping guardians runs on `nativeWork`, never inside a main
    /// thread call, so a helper slow to start (after wake, under load) cannot freeze menus and other shortcuts.
    private var nativeKeyLease: (any SwitcherNativeKeyOwning)?
    /// A guardian whose stop was not confirmed; no new one starts until a later stop confirms it has exited.
    private var unreleasedNativeKeyLease: (any SwitcherNativeKeyOwning)?
    /// Changes whenever the wanted ⌘Tab state does, so a start that finishes late is stopped instead of applied.
    private var nativeGeneration = 0
    /// The last queued start or stop; each one waits for the one before, so two guardians never overlap.
    private var nativeWork: Task<Void, Never>?
    private var nativeKeyTimer: Timer?
    private var nativeFailureSignature: String?
    private var nativeFailureMessage: String?
    /// Takes ⌘Tab back by itself after a stall lost it, a few times an hour.
    private var nativeRecovery = SwitcherNativeKeyRecovery()

    init(registration: SwitcherHotkeyRegistration,
         notify: @escaping @MainActor (_ message: String, _ symbol: String, _ duration: Duration) -> Void,
         reportShortcuts: @escaping @MainActor ([SwitcherShortcutReport]) -> Void) {
        self.registration = registration
        self.notify = notify
        self.reportShortcuts = reportShortcuts
    }

    var hasHandler: Bool { handler != nil }
    var hasRegisteredKeys: Bool { !keyRefs.isEmpty }
    var nativeKeysActive: Bool { nativeKeyLease?.isActive == true }
    var canRetryNativeKeys: Bool { nativeFailureMessage != nil }

    func hotkey(_ id: UInt32) -> (index: Int, backwards: Bool)? { hotkeyMap[id] }
    func isRegistered(index: Int) -> Bool { hotkeyMap.values.contains(where: { $0.index == index }) }

    static func usesNativeCommandTab(_ shortcut: SwitcherShortcut) -> Bool {
        shortcut.keyCode == SwitcherKeys.tab && shortcut.modifiers == .command
    }

    // MARK: Carbon handler

    /// The handler's context is this registrar, unretained; its owner calls `stop` to remove the handler.
    func installHandler(onHotkey: @escaping @MainActor (UInt32, TimeInterval) -> Void) {
        self.onHotkey = onHotkey
        var specification = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == SwitcherHotkeyRegistrar.signature else { return OSStatus(eventNotHandledErr) }
            let registrar = Unmanaged<SwitcherHotkeyRegistrar>.fromOpaque(context).takeUnretainedValue()
            let hotkey = id.id
            let timestamp = GetEventTime(event)
            Task { @MainActor in registrar.onHotkey?(hotkey, timestamp) }
            return noErr
        }, 1, &specification, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    // MARK: Registration

    /// Whether `signature` differs from what is registered; when it does, records it as the new registration,
    /// forgets a ⌘Tab failure that belonged to another signature, and gives ⌘Tab back to macOS. The guardian stops
    /// on the queue, ahead of any new start, so a guardian still exiting cannot overlap a new owner.
    func beginUpdate(signature: String) -> Bool {
        guard signature != registeredSignature else { return false }
        registeredSignature = signature
        if nativeFailureSignature != signature { nativeFailureSignature = nil; nativeFailureMessage = nil }
        releaseNativeKeys()
        return true
    }

    func unregisterAll() {
        for ref in keyRefs { registration.unregister(ref) }
        keyRefs = []
        hotkeyMap = [:]
    }

    /// Registers each shortcut's forward and reverse pair, and queues the ⌘Tab guardian for a ⌘Tab shortcut; a
    /// shortcut whose pair fails keeps none of its keys. Returns the message for Settings. A guardian that fails to
    /// start is recorded for this signature and `nativeKeysFailed` runs, so the caller registers again without ⌘Tab.
    func register(_ shortcuts: [SwitcherShortcut], signature: String, nativeKeysFailed: @escaping @MainActor () -> Void) -> String {
        var failures: [String] = []
        var nativeErrors: [String] = []
        for (index, shortcut) in shortcuts.enumerated() where index < SwitcherShortcut.maximumCount {
            let commandTab = Self.usesNativeCommandTab(shortcut)
            if commandTab,nativeFailureSignature == signature,let message = nativeFailureMessage {
                nativeErrors.append(message)
                continue
            }
            var pair: [(id: UInt32, ref: EventHotKeyRef, backwards: Bool)] = []
            var failed = false
            for backwards in [false, true] {
                let id = UInt32(index * 2 + (backwards ? 2 : 1))
                let flags = shortcut.modifiers.carbonFlags | (backwards ? SwitcherModifiers.carbonShift : 0)
                let (status,ref) = registration.register(shortcut.keyCode,flags,EventHotKeyID(signature: Self.signature,id: id))
                if status == noErr, let ref {
                    pair.append((id, ref, backwards))
                } else {
                    failed = true
                    failures.append("\(backwards ? "⇧" : "")\(shortcut.displayName) (\(status))")
                }
            }
            if !failed,commandTab { takeNativeKeys(signature: signature, failed: nativeKeysFailed) }
            if failed { for entry in pair { registration.unregister(entry.ref) } }
            else { for entry in pair { keyRefs.append(entry.ref); hotkeyMap[entry.id] = (index, entry.backwards) } }
        }
        var message: String
        if !failures.isEmpty {
            let list = failures.joined(separator: ", ")
            message = String(localized: "Kaydedilemedi: \(list). Başka bir uygulama aynı kısayolu kullanıyor olabilir.")
        } else {
            let list = shortcuts.map(\.displayName).joined(separator: ", ")
            message = String(localized: "\(list) etkin. Shift ile ters yönde gezin.")
        }
        if !nativeErrors.isEmpty {
            let ordinaryFailure = failures.isEmpty ? "" : message + " "
            message = ordinaryFailure + nativeErrors.joined(separator: " ")
        }
        return message
    }

    /// Tells Settings › Kısayollar which switcher shortcuts are registered: none unless registration ran, each one
    /// as registered or refused after it did.
    func reportShortcuts(_ shortcuts: [SwitcherShortcut], attempted: Bool) {
        let registeredIndexes = Set(hotkeyMap.values.map { $0.index })
        let entries = attempted ? shortcuts.prefix(SwitcherShortcut.maximumCount).enumerated().map { index, shortcut in
            SwitcherShortcutReport(index: index,
                                   combo: KeyCombo(keyCode: shortcut.keyCode, modifiers: .init(rawValue: shortcut.modifiers.rawValue)),
                                   registered: registeredIndexes.contains(index))
        } : []
        reportShortcuts(entries)
    }

    /// Releases every key and the guardian, clears the Settings entries, and removes the Carbon handler. On quit
    /// (`waitingForCommandTab`) the guardian is stopped here with its bounded wait, so ⌘Tab is back with macOS
    /// before MacPocket exits; otherwise it stops on the queue. A start still on the queue is stopped when it lands;
    /// one cut off by the exit restores ⌘Tab itself when its pipe closes.
    func stop(waitingForCommandTab: Bool) {
        nativeKeyTimer?.invalidate()
        nativeKeyTimer = nil
        if waitingForCommandTab {
            nativeGeneration += 1
            if nativeKeyLease?.stop() == true { nativeKeyLease = nil }
            if unreleasedNativeKeyLease?.stop() == true { unreleasedNativeKeyLease = nil }
        } else {
            releaseNativeKeys()
        }
        nativeFailureSignature = nil
        nativeFailureMessage = nil
        unregisterAll()
        registeredSignature = ""
        reportShortcuts([], attempted: false)
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        onHotkey = nil
    }

    // MARK: ⌘Tab guardian

    /// Gives ⌘Tab back without waiting: the guardian stops on the queue, and a start still running is stopped
    /// when it lands.
    private func releaseNativeKeys() {
        nativeGeneration += 1
        guard let lease = nativeKeyLease else { return }
        nativeKeyLease = nil
        enqueueNativeWork { [self] in await retire(lease) }
    }

    private func takeNativeKeys(signature: String, failed: @escaping @MainActor () -> Void) {
        let generation = nativeGeneration
        enqueueNativeWork { [self] in
            guard generation == nativeGeneration else { return }
            let lease: any SwitcherNativeKeyOwning
            do {
                if let old = unreleasedNativeKeyLease {
                    guard await old.stopInBackground() else { throw SwitcherNativeKeyError.unavailable }
                    unreleasedNativeKeyLease = nil
                }
                lease = try await registration.acquireNative()
            } catch {
                // A failure that belongs to a state no longer wanted is not the person's to retry.
                guard generation == nativeGeneration else { return }
                nativeFailureSignature = signature
                nativeFailureMessage = error.localizedDescription
                registeredSignature = ""
                failed()
                return
            }
            guard generation == nativeGeneration else { await retire(lease); return }
            nativeKeyLease = lease
        }
    }

    private func retire(_ lease: any SwitcherNativeKeyOwning) async {
        if !(await lease.stopInBackground()) { unreleasedNativeKeyLease = lease }
    }

    private func enqueueNativeWork(_ operation: @escaping @MainActor () async -> Void) {
        let previous = nativeWork
        nativeWork = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }


    /// Forces the next update to register again, also after a ⌘Tab failure (Yeniden Dene).
    func resetNativeFailure() {
        nativeRecovery.reset()
        nativeFailureSignature = nil
        nativeFailureMessage = nil
        registeredSignature = ""
    }

    /// Checks the guardian's heartbeat once a second while a ⌘Tab shortcut is wanted.
    func watchNativeKeys(enabled: Bool, check: @escaping @MainActor () -> Void) {
        guard enabled else { nativeKeyTimer?.invalidate();nativeKeyTimer = nil;return }
        guard nativeKeyTimer == nil else { return }
        let timer = Timer(timeInterval: 1,repeats: true) { _ in
            MainActor.assumeIsolated { check() }
        }
        timer.tolerance = 0.2
        nativeKeyTimer = timer
        RunLoop.main.add(timer,forMode: .common)
    }

    /// Whether the guardian gave ⌘Tab back to macOS because its heartbeat stopped.
    func nativeKeysLost() -> Bool {
        guard let lease = nativeKeyLease else { return false }
        return !lease.pulse()
    }

    /// After a loss the stall that caused it (a hang, a debugger pause) is over, so the next update takes ⌘Tab again,
    /// but only a few times an hour: a guardian that keeps dying is not restarted in a loop. A preference transition or
    /// Yeniden Dene permits another acquisition; ordinary Option shortcuts remain registered.
    func recoverLostNativeKeys() {
        if !nativeRecovery.retryAfterLoss(at: ProcessInfo.processInfo.systemUptime) {
            nativeFailureSignature = registeredSignature
            nativeFailureMessage = SwitcherNativeKeyError.unavailable.localizedDescription
            notify(String(localized: "⌘Tab yeniden macOS’un uygulama değiştiricisini açıyor. Pencere Geçişi ayarlarında Yeniden Dene ile geri alabilirsin."),
                   "command", .seconds(6))
        }
        registeredSignature = ""
    }

#if DEBUG
    /// Returns once every queued guardian start and stop has finished, including any they queued in turn.
    func nativeKeysSettled() async {
        while let work = nativeWork {
            await work.value
            if nativeWork == work { nativeWork = nil }
        }
    }

    var diagnosticResources: [String: Int] {
        ["nativeKeyLease": nativeKeyLease?.isRunning == true || unreleasedNativeKeyLease?.isRunning == true ? 1 : 0, "nativeKeyTimer": nativeKeyTimer == nil ? 0 : 1,
         "hotKeys": keyRefs.count, "handler": handler == nil ? 0 : 1]
    }
#endif
}
