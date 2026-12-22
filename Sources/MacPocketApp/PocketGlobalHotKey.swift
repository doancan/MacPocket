import Carbon.HIToolbox
import MacPocketCore

/// One system-wide shortcut. All instances share a single Carbon handler under their own signature, so they
/// coexist with the window switcher's hotkeys (which use another signature and pass ours through).
@MainActor
final class PocketGlobalHotKey {
    /// The Carbon calls that take and give back keys; tests pass fakes so they never hold a real key.
    struct Registration {
        var register: @MainActor (_ combo: KeyCombo, _ id: EventHotKeyID) -> EventHotKeyRef?
        var unregister: @MainActor (EventHotKeyRef) -> Void

        static let system = Registration(register: { combo, id in
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(combo.keyCode), combo.carbonFlags, id, GetEventDispatcherTarget(), 0, &reference)
            return status == noErr ? reference : nil
        }, unregister: { _ = UnregisterEventHotKey($0) })
    }

    private static let signature: OSType = 0x4D50_484B // 'MPHK'
    private static var actions: [UInt32: () -> Void] = [:]
    private static var handler: EventHandlerRef?
    private static var nextID: UInt32 = 1
    /// Every shortcut that wants its keys, so a suspension can give them all back and take them again.
    private static var wanting: [UInt32: WeakHotKey] = [:]
    /// While a shortcut is being recorded, no instance holds its keys: the recorder must see every press.
    private(set) static var isSuspended = false

    private let id: UInt32
    /// Reported to `PocketShortcutRegistry` while registered, for Settings › Kısayollar.
    private let owner: PocketShortcutOwner
    private let action: () -> Void
    private let registration: Registration
    private var reference: EventHotKeyRef?
    /// The keys this shortcut has: held while not suspended. Kept through a suspension, even if macOS refuses
    /// them when it ends, so registering the same keys again tries once more.
    private(set) var registered: KeyCombo?

    init(owner: PocketShortcutOwner, registration: Registration = .system, action: @escaping () -> Void) {
        id = Self.nextID
        Self.nextID += 1
        self.owner = owner
        self.registration = registration
        self.action = action
    }

    isolated deinit { unregister() }

    /// Registers `combo`, replacing any previous one. Returns false when macOS refuses it (another app owns
    /// it). While suspended the keys are tried and given straight back, so the answer is macOS's own, and taken
    /// for good when the suspension ends.
    @discardableResult
    func register(_ combo: KeyCombo) -> Bool {
        if registered == combo, reference != nil || Self.isSuspended { return true }
        unregister()
        Self.installHandler()
        guard combo.isValidGlobalShortcut, Self.handler != nil else { Self.removeUnusedHandler(); return false }
        registered = combo
        Self.actions[id] = action
        Self.wanting[id] = WeakHotKey(self)
        guard takeKeys() else {
            registered = nil
            Self.actions[id] = nil
            Self.wanting[id] = nil
            Self.removeUnusedHandler()
            return false
        }
        // Held only to hear macOS's answer: the recorder must still see this press.
        if Self.isSuspended { releaseKeys() }
        return true
    }

    func unregister() {
        releaseKeys()
        registered = nil
        Self.actions[id] = nil
        Self.wanting[id] = nil
        Self.removeUnusedHandler()
        PocketShortcutRegistry.shared.remove(owner.id)
    }

    /// Gives every shortcut's keys back to macOS while a shortcut is recorded. Each keeps its keys, its action and its
    /// Settings entry, so `resumeAll` restores exactly what was there.
    static func suspendAll() {
        guard !isSuspended else { return }
        isSuspended = true
        for hotKey in wanting.values.compactMap(\.value) { hotKey.releaseKeys() }
    }

    /// Takes the keys back after a recording. A key that macOS now refuses is listed in Settings as not working.
    static func resumeAll() {
        guard isSuspended else { return }
        isSuspended = false
        for hotKey in wanting.values.compactMap(\.value) where hotKey.reference == nil { hotKey.takeKeys() }
    }

    @discardableResult
    private func takeKeys() -> Bool {
        guard let combo = registered else { return false }
        guard let newReference = registration.register(combo, EventHotKeyID(signature: Self.signature, id: id)) else {
            PocketShortcutRegistry.shared.record(owner, combo: combo, registered: false)
            return false
        }
        reference = newReference
        PocketShortcutRegistry.shared.record(owner, combo: combo, registered: true)
        return true
    }

    private func releaseKeys() {
        if let reference { registration.unregister(reference) }
        reference = nil
    }

    private static func removeUnusedHandler() {
        guard actions.isEmpty, let handler else { return }
        RemoveEventHandler(handler)
        Self.handler = nil
    }

    #if DEBUG
    static var diagnosticResources: [String: Int] {
        ["actions": actions.count, "handler": handler == nil ? 0 : 1]
    }
    #endif

    private static func installHandler() {
        guard handler == nil else { return }
        var specification = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            guard result == noErr, hotKey.signature == PocketGlobalHotKey.signature else { return OSStatus(eventNotHandledErr) }
            let id = hotKey.id
            Task { @MainActor in PocketGlobalHotKey.actions[id]?() }
            return noErr
        }, 1, &specification, nil, &handler)
    }
}

/// An entry of `PocketGlobalHotKey.wanting` that does not keep its shortcut alive.
@MainActor
private struct WeakHotKey {
    weak var value: PocketGlobalHotKey?
    init(_ value: PocketGlobalHotKey) { self.value = value }
}
