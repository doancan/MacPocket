import AppKit
import MacPocketClipboard
import MacPocketCore

/// Performs a button or gesture action. Mouse buttons and trackpad gestures share one implementation; tests and runtime
/// audits inject a recorder instead of posting real input.
@MainActor protocol InputActionPerforming: AnyObject {
    func isAvailable(_ action: MouseButtonAction) -> Bool
    func perform(_ binding: MouseButtonBinding)
}

/// Drives the system for real: key and media events, the Dock's own notifications, apps and MacPocket panels.
/// Every posted event carries `marker`, so MacPocket's own event taps let it through instead of acting on it again.
@MainActor final class SystemInputActions: InputActionPerforming {
    static let shared = SystemInputActions()
    /// For trackpad gestures: no back button to stand in for, so Back and Forward fall back to ⌘[ and ⌘].
    static let trackpad = SystemInputActions(navigationFallback: .keys)
    nonisolated static let marker: Int64 = 0x4D50_4D42
    /// The Apps launcher that replaced Launchpad (macOS 26 and later).
    static let applicationsBundleID = "com.apple.apps.launcher"

    private typealias SendDockNotification = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    /// Private HIServices function, resolved at runtime; absent on a future macOS disables the Dock actions.
    private let sendDockNotification: SendDockNotification? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(symbol, to: SendDockNotification.self)
    }()
    private let defaults: UserDefaults

    let navigationFallback: NavigationFallback

    init(defaults: UserDefaults = .standard, navigationFallback: NavigationFallback = .mouseButton) {
        self.defaults = defaults
        self.navigationFallback = navigationFallback
    }

    static var applicationsAvailable: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: applicationsBundleID) != nil
    }

    func isAvailable(_ action: MouseButtonAction) -> Bool {
        switch action {
        case .commandBar: PocketModule.commandBar.isAvailable(in: defaults)
        case .clipboard: PocketModule.clipboard.isAvailable(in: defaults) && ClipboardSettings.load(from: defaults).enabled
        case .shelf: PocketModule.shelf.isAvailable(in: defaults)
        case .missionControl, .appExpose, .showDesktop: sendDockNotification != nil
        case .applications: Self.applicationsAvailable
        default: true
        }
    }

    func perform(_ binding: MouseButtonBinding) {
        switch binding.effect {
        case .none: break
        case .keys(let combo):
            // One serial queue for every key, so presses keep their order; the typing guard's Accessibility read
            // happens there, off main.
            AppCommandPerformer.shared.postKeys(KeyPost(combo: combo, character: Self.commandCharacter(for: binding.action)))
        case .media(let key): for event in Self.mediaKeyEvents(key) { event.post(tap: .cghidEventTap) }
        case .dock(let feature): sendDockNotification?(feature.rawValue as CFString, nil)
        case .applications:
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.applicationsBundleID) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        case .middleClick: for event in Self.middleClickEvents() { event.post(tap: .cgSessionEventTap) }
        case .optionClick: for event in Self.optionClickEvents() { event.post(tap: .cgSessionEventTap) }
        case .appCommand(let command): AppCommandPerformer.shared.perform(command, navigationFallback: navigationFallback)
        case .reopenOrNewTab: AppCommandPerformer.shared.reopenOrNewTab()
        case .commandBar: CommandBarService.shared.show()
        case .clipboard: ClipboardService.shared.togglePanel()
        case .shelf: ShelfService.shared.show()
        }
    }

    /// Built-in command characters must not turn into ğ/ü on a Turkish layout. Recorded shortcuts retain
    /// their physical key codes and current layout interpretation; only built-in menu commands override text.
    static func keyEvents(for binding: MouseButtonBinding) -> [CGEvent] {
        guard case .keys(let combo) = binding.effect else { return [] }
        return keyEvents(for: KeyPost(combo: combo, character: commandCharacter(for: binding.action)))
    }

    nonisolated static func commandCharacter(for action: MouseButtonAction) -> String? {
        switch action {
        case .copy: "c"
        case .paste: "v"
        case .closeTab: "w"
        case .newTab, .reopenTab: "t"
        default: nil
        }
    }

    nonisolated static func keyEvents(for post: KeyPost) -> [CGEvent] {
        let events = keyEvents(for: post.combo)
        if let character = post.character {
            let units = Array(character.utf16)
            units.withUnsafeBufferPointer { pointer in
                for event in events where event.type == .keyDown {
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: pointer.baseAddress)
                }
            }
        }
        return events
    }

    /// ←, →, ↓, ↑.
    nonisolated static let arrowKeyCodes: Set<UInt16> = [123, 124, 125, 126]

    nonisolated static func keyEvents(for combo: KeyCombo) -> [CGEvent] {
        guard SwitcherKeys.isSupported(combo.keyCode), combo.modifiers.rawValue & ~15 == 0,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: false) else { return [] }
        var flags: CGEventFlags = []
        if combo.modifiers.contains(.command) { flags.insert(.maskCommand) }
        if combo.modifiers.contains(.control) { flags.insert(.maskControl) }
        if combo.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if combo.modifiers.contains(.shift) { flags.insert(.maskShift) }
        // A real arrow key carries Fn and numeric-pad flags; the system's "Move left/right a space" shortcut
        // (stored with Fn in com.apple.symbolichotkeys) matches only an arrow event that has them.
        if Self.arrowKeyCodes.contains(combo.keyCode) { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        for event in [down, up] { event.flags = flags; event.setIntegerValueField(.eventSourceUserData, value: marker) }
        return [down, up]
    }

    /// NX system-defined events (subtype 8, `NX_SUBTYPE_AUX_CONTROL_BUTTONS`): key code in the high half of
    /// data1, key state 0xA (down) or 0xB (up) in the next byte.
    static func mediaKeyEvents(_ key: MediaKey) -> [CGEvent] {
        [0xA, 0xB].compactMap { state in
            let data1 = Int(key.rawValue) << 16 | state << 8
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state) << 8),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?.cgEvent
            event?.setIntegerValueField(.eventSourceUserData, value: marker)
            return event
        }
    }

    /// A paired middle-button down and up at the pointer.
    static func middleClickEvents() -> [CGEvent] { mouseButtonEvents(number: 2) }

    /// A paired down and up of an "other" mouse button (2 middle, 3 back, 4 forward) at the pointer.
    nonisolated static func mouseButtonEvents(number: Int) -> [CGEvent] {
        guard number >= 2, let button = CGMouseButton(rawValue: UInt32(number)),
              let source = CGEventSource(stateID: .privateState) else { return [] }
        let location = CGEvent(source: nil)?.location ?? .zero
        return [CGEventType.otherMouseDown, .otherMouseUp].compactMap { type in
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button)
            event?.setIntegerValueField(.mouseEventButtonNumber, value: Int64(number))
            event?.setIntegerValueField(.eventSourceUserData, value: marker)
            return event
        }
    }

    /// A paired left-button down and up at the pointer with ⌥ held, as a single click.
    static func optionClickEvents() -> [CGEvent] {
        guard let source = CGEventSource(stateID: .privateState) else { return [] }
        let location = CGEvent(source: nil)?.location ?? .zero
        return [CGEventType.leftMouseDown, .leftMouseUp].compactMap { type in
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: .left)
            event?.flags = .maskAlternate
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.setIntegerValueField(.eventSourceUserData, value: marker)
            return event
        }
    }
}

#if DEBUG
/// Records instead of acting; for runtime audits.
@MainActor final class RecordingInputActions: InputActionPerforming {
    private(set) var performed: [MouseButtonBinding] = []
    private let availability: SystemInputActions
    init(defaults: UserDefaults) { availability = SystemInputActions(defaults: defaults) }
    func isAvailable(_ action: MouseButtonAction) -> Bool { availability.isAvailable(action) }
    func perform(_ binding: MouseButtonBinding) { performed.append(binding) }
}
#endif
