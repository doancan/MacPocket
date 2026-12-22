import Foundation

/// How a guarded shortcut must be pressed before it reaches the app.
public enum QuitGuardMode: String, Codable, CaseIterable, Sendable {
    case off
    /// Keep the shortcut held for `holdDuration`.
    case hold
    /// Press it twice within `doublePressInterval`.
    case doublePress
}

public enum GuardedShortcut: String, Codable, CaseIterable, Sendable {
    case quit, closeWindow

    /// The character the key types, pressed with ⌘ alone.
    public var character: Character { self == .quit ? "q" : "w" }
    public var symbol: String { self == .quit ? "⌘Q" : "⌘W" }
}

/// A keyboard layout, asked which physical key types a character while ⌘ is held.
public protocol KeyboardLayout {
    func keyCode(typing character: Character) -> UInt16?
}

/// A layout that looks a character up in `fallback` when `primary` cannot type it. macOS matches shortcuts the
/// same way: while a non-Latin layout (Russian, Greek) is selected, ⌘Q comes from the last ASCII-capable layout.
public struct LayeredKeyboardLayout<Primary: KeyboardLayout, Fallback: KeyboardLayout>: KeyboardLayout {
    public let primary: Primary
    public let fallback: Fallback

    public init(primary: Primary, fallback: Fallback) {
        self.primary = primary
        self.fallback = fallback
    }

    public func keyCode(typing character: Character) -> UInt16? {
        primary.keyCode(typing: character) ?? fallback.keyCode(typing: character)
    }
}

/// The virtual key codes that type ⌘Q and ⌘W on the current keyboard layout. Matching the character, not the
/// physical key, guards ⌘Q on Turkish-F or AZERTY, where Q is not at key 12.
public struct GuardedShortcutKeys: Equatable, Sendable {
    /// kVK_ANSI_Q and kVK_ANSI_W: the keys of a layout with no Q or W character (a non-Latin layout).
    public static let ansi = GuardedShortcutKeys(quit: 12, closeWindow: 13)

    public let quit: UInt16
    public let closeWindow: UInt16

    public init(quit: UInt16, closeWindow: UInt16) {
        self.quit = quit
        self.closeWindow = closeWindow
    }

    /// Each shortcut falls back to its ANSI key when the layout has no key for its character.
    public init(layout: some KeyboardLayout) {
        self.init(quit: layout.keyCode(typing: GuardedShortcut.quit.character) ?? Self.ansi.quit,
                  closeWindow: layout.keyCode(typing: GuardedShortcut.closeWindow.character) ?? Self.ansi.closeWindow)
    }

    public func keyCode(for shortcut: GuardedShortcut) -> UInt16 { shortcut == .quit ? quit : closeWindow }

    public func shortcut(forKeyCode keyCode: UInt16) -> GuardedShortcut? {
        GuardedShortcut.allCases.first { self.keyCode(for: $0) == keyCode }
    }
}

public struct QuitGuardSettings: DefaultedSettings, Equatable, Sendable {
    public enum Scope: String, Codable, CaseIterable, Sendable {
        /// Every app except `apps`.
        case allExcept
        /// Only `apps`.
        case only
    }

    /// Off until the user picks a mode: changing what ⌘Q does must be a choice, not an update side effect.
    public var quitMode: QuitGuardMode = .off
    public var closeMode: QuitGuardMode = .off
    public var holdDuration: Double = 0.6
    public var doublePressInterval: Double = 0.5
    public var scope: Scope = .allExcept
    public var apps: [String] = ["com.apple.finder"]

    public static let holdRange: ClosedRange<Double> = 0.3...2
    public static let doublePressRange: ClosedRange<Double> = 0.25...1.2
    public static let storageKey = "MacPocket.quitGuard.settings"

    public init() {}

    public func mode(for shortcut: GuardedShortcut) -> QuitGuardMode { shortcut == .quit ? quitMode : closeMode }

    public var isActive: Bool { quitMode != .off || closeMode != .off }

    /// Adds apps in the order given, skipping ones already listed, also repeats inside `bundleIDs` itself.
    public mutating func addApps(_ bundleIDs: [String]) {
        for bundleID in bundleIDs where !apps.contains(bundleID) { apps.append(bundleID) }
    }

    public func protects(_ bundleID: String?) -> Bool {
        guard let bundleID else { return scope == .allExcept }
        return scope == .allExcept ? !apps.contains(bundleID) : apps.contains(bundleID)
    }

    public static func load(from defaults: UserDefaults) -> QuitGuardSettings {
        guard let data = defaults.data(forKey: storageKey),
              var settings = decodeKeepingStoredValues(from: data) else { return QuitGuardSettings() }
        settings.holdDuration = min(max(settings.holdDuration, holdRange.lowerBound), holdRange.upperBound)
        settings.doublePressInterval = min(max(settings.doublePressInterval, doublePressRange.lowerBound), doublePressRange.upperBound)
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// What the Close Protection page reports, from facts the service can observe.
public enum QuitGuardStatus: Equatable, Sendable {
    /// The module is switched off in MacPocket.
    case moduleOff
    /// No shortcut has a mode, so there is nothing to intercept.
    case off
    /// A mode is chosen but Accessibility access is missing (never granted, or revoked).
    case needsPermission
    /// Access is granted but macOS refused to create the event tap.
    case tapFailed
    case active

    /// Trust decides before the tap does: a tap object that outlives a revoked permission is not protection.
    public init(moduleRunning: Bool, isActive: Bool, trusted: Bool, tapInstalled: Bool) {
        if !moduleRunning { self = .moduleOff }
        else if !isActive { self = .off }
        else if !trusted { self = .needsPermission }
        else if tapInstalled { self = .active }
        else { self = .tapFailed }
    }

    /// The page's badge, which also covers Kapatma davranışı: with the shortcuts off and the close behavior on, the
    /// page is active (or waits for Accessibility, which both use).
    public func including(closeBehaviorActive: Bool, trusted: Bool) -> QuitGuardStatus {
        guard self == .off, closeBehaviorActive else { return self }
        return trusted ? .active : .needsPermission
    }
}

/// Decides what happens to each press of a guarded shortcut. Pure: the event tap feeds it key events and
/// timer ticks and carries out the returned effects.
public struct QuitGuard: Sendable {
    public enum Event: Equatable, Sendable {
        /// `app`: the frontmost app's bundle identifier. A double press counts only within one app, so ⌘Q in one
        /// app, ⌘Tab and ⌘Q in another does not quit the second.
        case keyDown(GuardedShortcut, isRepeat: Bool, at: TimeInterval, app: String?)
        /// The key or ⌘ was released.
        case released(at: TimeInterval)
        /// `stillHeld`: the guarded key and ⌘ are down right now. A release the tap never saw (it was off, or the
        /// main thread was busy) must cancel the hold, not let it run out and quit.
        case tick(at: TimeInterval, stillHeld: Bool)
    }

    public enum Effect: Equatable, Sendable {
        /// Let the original event through.
        case pass
        /// Drop the original event.
        case swallow
        /// Send the shortcut to the app now (the guard is satisfied).
        case fire(GuardedShortcut)
        /// Show the hint; `progress` is 0…1 while holding, nil for "press again".
        case hint(GuardedShortcut, mode: QuitGuardMode, progress: Double?)
        case hideHint
    }

    private var holding: (shortcut: GuardedShortcut, since: TimeInterval)?
    private var lastPress: (shortcut: GuardedShortcut, app: String?, at: TimeInterval)?

    public init() {}

    public var isHolding: Bool { holding != nil }
    /// A hold runs, or a first press waits for its second: the hint is on screen until the guard ends it.
    public var isShowingHint: Bool { holding != nil || lastPress != nil }
    /// The shortcut being held, while a hold runs.
    public var heldShortcut: GuardedShortcut? { holding?.shortcut }

    public mutating func handle(_ event: Event, mode: (GuardedShortcut) -> QuitGuardMode,
                                holdDuration: Double, doublePressInterval: Double) -> [Effect] {
        switch event {
        case let .keyDown(shortcut, isRepeat, time, app):
            switch mode(shortcut) {
            case .off:
                return [.pass]
            case .hold:
                // Auto-repeat while held is swallowed; only the first press starts the clock.
                if isRepeat || holding?.shortcut == shortcut { return [.swallow] }
                holding = (shortcut, time)
                return [.swallow, .hint(shortcut, mode: .hold, progress: 0)]
            case .doublePress:
                if isRepeat { return [.swallow] }
                if let last = lastPress, last.shortcut == shortcut, last.app == app, time - last.at <= doublePressInterval {
                    lastPress = nil
                    return [.hideHint, .pass]
                }
                lastPress = (shortcut, app, time)
                return [.swallow, .hint(shortcut, mode: .doublePress, progress: nil)]
            }
        case .released:
            guard holding != nil else { return [] }
            holding = nil
            return [.hideHint]
        case let .tick(time, stillHeld):
            if let current = holding {
                guard stillHeld else {
                    holding = nil
                    return [.hideHint]
                }
                let progress = (time - current.since) / holdDuration
                if progress >= 1 {
                    holding = nil
                    return [.hideHint, .fire(current.shortcut)]
                }
                return [.hint(current.shortcut, mode: .hold, progress: progress)]
            }
            if let last = lastPress, time - last.at > doublePressInterval {
                lastPress = nil
                return [.hideHint]
            }
            return []
        }
    }
}
