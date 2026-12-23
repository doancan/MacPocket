import Foundation

/// Core Graphics button numbers. Primary/secondary clicks can never be assigned. 100/101 are side-wheel
/// directions; from `logitechBase` up, Logitech controls only HID++ reports.
public struct MouseButtonInput: RawRepresentable, Hashable, Identifiable, Sendable, CaseIterable {
    public let rawValue: Int
    public var id: Int { rawValue }
    public var key: String { String(rawValue) }
    public init?(rawValue: Int) {
        guard (2...31).contains(rawValue) || rawValue == 100 || rawValue == 101
                || (Self.logitechBase + 1...Self.logitechBase + 0xFFFF).contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }
    public static let allCases = ((2...31).map { $0 } + [100, 101]).compactMap(Self.init(rawValue:))
    public static let common = [2, 3, 4, 100, 101].compactMap(Self.init(rawValue:))
    public var isWheel: Bool { rawValue == 100 || rawValue == 101 }
    public var localizedTitle: String { String(localized: titleResource) }

    /// The title before it is resolved, so a search can also find it in the other language.
    public var titleResource: LocalizedStringResource {
        switch rawValue {
        case 2: "Orta tuş"
        case 3: "Yan tuş 1"
        case 4: "Yan tuş 2"
        case 100: "Yan teker sola"
        case 101: "Yan teker sağa"
        default: logitechControl.map(LogitechControlName.titleResource(for:)) ?? "Fare tuşu \(rawValue + 1)"
        }
    }

    /// Continuous trackpad/Magic Mouse gestures and diagonal/vertical packets are never side-wheel shortcuts.
    public static func wheel(vertical: Double, horizontal: Double, continuous: Bool) -> Self? {
        guard !continuous, vertical.isFinite, horizontal.isFinite, abs(horizontal) > abs(vertical) else { return nil }
        return Self(rawValue: horizontal > 0 ? 100 : 101)
    }
}

/// Raw values are persisted: never rename or renumber a case. An unknown stored value decodes as `.native`.
public enum MouseButtonAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case native, back, forward, copy, paste, shortcut, commandBar, clipboard, shelf
    case missionControl, appExpose, showDesktop, applications, spaceLeft, spaceRight
    case closeTab, newTab, reopenTab
    case playPause, volumeUp, volumeDown, mute
    case middleClick
    case previousTab, nextTab, leftSidebar, rightSidebar, optionClick
    case reopenOrNewTab

    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .native
    }

    public var id: String { rawValue }
    public var localizedTitle: String {
        switch self {
        case .native: String(localized: "Değiştirme")
        case .back: String(localized: "Geri git")
        case .forward: String(localized: "İleri git")
        case .copy: String(localized: "Kopyala")
        case .paste: String(localized: "Yapıştır")
        case .shortcut: String(localized: "Özel kısayol")
        case .commandBar: String(localized: "Komut Çubuğu")
        case .clipboard: String(localized: "Pano Geçmişi")
        case .shelf: String(localized: "Dosya Rafı")
        case .missionControl: String(localized: "Mission Control")
        case .appExpose: String(localized: "Uygulama Exposé")
        case .showDesktop: String(localized: "Masaüstünü göster")
        case .applications: String(localized: "Uygulamalar")
        case .spaceLeft: String(localized: "Sol masaüstü")
        case .spaceRight: String(localized: "Sağ masaüstü")
        case .closeTab: String(localized: "Sekmeyi kapat ⌘W")
        case .newTab: String(localized: "Yeni sekme ⌘T")
        case .reopenTab: String(localized: "Kapatılan sekmeyi aç ⇧⌘T")
        case .playPause: String(localized: "Oynat/Duraklat")
        case .volumeUp: String(localized: "Sesi yükselt")
        case .volumeDown: String(localized: "Sesi alçalt")
        case .mute: String(localized: "Sesi kapat")
        case .middleClick: String(localized: "Orta tıklama")
        case .previousTab: String(localized: "Önceki sekme")
        case .nextTab: String(localized: "Sonraki sekme")
        case .leftSidebar: String(localized: "Sol kenar çubuğu")
        case .rightSidebar: String(localized: "Sağ kenar çubuğu")
        case .optionClick: String(localized: "⌥ ile tıklama")
        case .reopenOrNewTab: String(localized: "Kapatılanı aç, yoksa yeni sekme")
        }
    }

    /// The action picker's groups, in menu order. "Uygulamalar" is listed only where the system has it.
    public struct MenuSection: Identifiable, Sendable {
        public let title: String?
        public let actions: [MouseButtonAction]
        public var id: String { actions.first?.rawValue ?? "" }
    }

    public static func menuSections(applicationsAvailable: Bool) -> [MenuSection] {
        [MenuSection(title: nil, actions: [.native]),
         MenuSection(title: String(localized: "Gezinme"), actions: [.back, .forward]),
         MenuSection(title: String(localized: "Masaüstü"), actions: [.missionControl, .appExpose, .showDesktop]
                        + (applicationsAvailable ? [.applications] : []) + [.spaceLeft, .spaceRight]),
         MenuSection(title: String(localized: "Sekmeler"), actions: [.previousTab, .nextTab, .closeTab, .newTab, .reopenTab, .reopenOrNewTab]),
         MenuSection(title: String(localized: "Kenar çubukları"), actions: [.leftSidebar, .rightSidebar]),
         MenuSection(title: String(localized: "Ortam"), actions: [.playPause, .volumeUp, .volumeDown, .mute]),
         MenuSection(title: String(localized: "Düzenleme"), actions: [.copy, .paste]),
         MenuSection(title: String(localized: "Tıklama"), actions: [.middleClick, .optionClick]),
         MenuSection(title: String(localized: "MacPocket"), actions: [.commandBar, .clipboard, .shelf]),
         MenuSection(title: nil, actions: [.shortcut])]
    }
}

/// NX_KEYTYPE_* codes of the media keys (IOKit `ev_keymap.h`), posted as system-defined events.
public enum MediaKey: Int32, Sendable {
    case volumeUp = 0, volumeDown = 1, mute = 7, playPause = 16
}

/// Dock features reached through the Dock's own notifications rather than keyboard shortcuts, which the person may
/// have changed or turned off.
public enum DockFeature: String, Sendable {
    case missionControl = "com.apple.expose.awake"
    case appExpose = "com.apple.expose.front.awake"
    case showDesktop = "com.apple.showdesktop.awake"
}

/// What performing an action does, independent of how the system is driven.
public enum InputActionEffect: Equatable, Sendable {
    case none
    case keys(KeyCombo)
    case media(MediaKey)
    case dock(DockFeature)
    case applications
    case middleClick
    /// A left click with ⌥ held, at the pointer.
    case optionClick
    /// Resolved against the frontmost app when performed (`AppCommandCatalog`).
    case appCommand(AppCommand)
    /// ⇧⌘T, or ⌘T when the frontmost app has nothing to reopen (`AppCommandCatalog.reopenOrNewTabAction`).
    case reopenOrNewTab
    case commandBar, clipboard, shelf
}

public struct MouseButtonBinding: Codable, Equatable, Sendable {
    public var action: MouseButtonAction
    public var shortcut: KeyCombo?
    public init(_ action: MouseButtonAction, shortcut: KeyCombo? = nil) { self.action = action; self.shortcut = shortcut }
    public var keyCombo: KeyCombo? {
        switch action {
        case .copy: .init(keyCode: 8, modifiers: .command)
        case .paste: .init(keyCode: 9, modifiers: .command)
        case .closeTab: .init(keyCode: 13, modifiers: .command)
        case .newTab: .init(keyCode: 17, modifiers: .command)
        case .reopenTab: .init(keyCode: 17, modifiers: [.command, .shift])
        case .spaceLeft: .init(keyCode: 123, modifiers: .control)
        case .spaceRight: .init(keyCode: 124, modifiers: .control)
        case .shortcut: shortcut
        default: nil
        }
    }

    public var effect: InputActionEffect {
        if let combo = keyCombo {
            return SwitcherKeys.isSupported(combo.keyCode) && combo.modifiers.rawValue & ~15 == 0 ? .keys(combo) : .none
        }
        switch action {
        case .native, .shortcut, .copy, .paste, .closeTab, .newTab, .reopenTab, .spaceLeft, .spaceRight: return .none
        case .commandBar: return .commandBar
        case .clipboard: return .clipboard
        case .shelf: return .shelf
        case .missionControl: return .dock(.missionControl)
        case .appExpose: return .dock(.appExpose)
        case .showDesktop: return .dock(.showDesktop)
        case .applications: return .applications
        case .playPause: return .media(.playPause)
        case .volumeUp: return .media(.volumeUp)
        case .volumeDown: return .media(.volumeDown)
        case .mute: return .media(.mute)
        case .middleClick: return .middleClick
        case .optionClick: return .optionClick
        case .back: return .appCommand(.back)
        case .forward: return .appCommand(.forward)
        case .previousTab: return .appCommand(.previousTab)
        case .nextTab: return .appCommand(.nextTab)
        case .leftSidebar: return .appCommand(.leftSidebar)
        case .rightSidebar: return .appCommand(.rightSidebar)
        case .reopenOrNewTab: return .reopenOrNewTab
        }
    }

    public var isExecutable: Bool { effect != .none }

    /// A middle click assigned to the middle button itself would only replace the button with a copy of itself.
    public func isExecutable(on input: MouseButtonInput) -> Bool {
        isExecutable && !(action == .middleClick && input.rawValue == 2)
    }
}

public struct MouseButtonSettings: Codable, Equatable, Sendable, AppProfileSettings {
    public var enabled = false
    /// Empty by default: every button keeps its own behaviour until the person picks an action. Settings saved by
    /// earlier versions keep the back and forward bindings they stored.
    public var bindings: [String: MouseButtonBinding] = [:]
    /// Missing key inherits the global binding; explicit .native opts out for that input.
    public var profiles: [String: [String: MouseButtonBinding]] = [:]
    public var excludedBundleIDs: [String] = []
    public static let storageKey = "MacPocket.mouseButtons.settings"
    public static let maximumProfiles = 128
    public static let maximumExcludedApplications = 256
    public init() {}

    /// How many buttons the app's profile sets for itself, an explicit "Değiştirme" included.
    public func overriddenCount(for application: String) -> Int { profiles[application]?.count ?? 0 }

    public func binding(for input: MouseButtonInput, application: String?) -> MouseButtonBinding {
        guard enabled, application.map({ !excludedBundleIDs.contains($0) }) ?? true else { return .init(.native) }
        return application.flatMap { profiles[$0]?[input.key] } ?? bindings[input.key] ?? .init(.native)
    }
    /// Whether any assignment needs a Logitech device's HID++ side: one of its own controls, or both directions of the
    /// side wheel (`LogitechDiverts.thumbWheel`).
    public var usesLogitechControls: Bool {
        ([bindings] + profiles.values).contains { assigned in
            let inputs = Set(assigned.filter { $0.value.isExecutable }.keys.compactMap { Int($0).flatMap(MouseButtonInput.init(rawValue:)) })
            return inputs.contains { $0.logitechControl != nil } || inputs.filter(\.isWheel).count == 2
        }
    }
    public func explicitBinding(for input: MouseButtonInput, application: String?) -> MouseButtonBinding? {
        if let application { return profiles[application]?[input.key] }
        return bindings[input.key]
    }
    public mutating func set(_ binding: MouseButtonBinding?, for input: MouseButtonInput, application: String?) {
        if let application { profiles[application, default: [:]][input.key] = binding }
        else { bindings[input.key] = binding }
    }
    public static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count <= 1_048_576,
              var result = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        func valid(_ dictionary: [String: MouseButtonBinding]) -> [String: MouseButtonBinding] {
            dictionary.filter { Int($0.key).flatMap(MouseButtonInput.init(rawValue:)) != nil }
        }
        result.bindings = valid(result.bindings)
        result.profiles = result.profiles.filter { !$0.key.isEmpty && $0.key.utf8.count <= 512 }
            .sorted { $0.key < $1.key }.prefix(maximumProfiles).reduce(into: [:]) { $0[$1.key] = valid($1.value) }
        result.excludedBundleIDs = Array(Set(result.excludedBundleIDs.filter { !$0.isEmpty && $0.utf8.count <= 512 })).sorted()
            .prefix(maximumExcludedApplications).map { $0 }
        return result
    }
    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// Pair ownership survives profile/settings changes. Drag/up packets for a consumed down never reach the app.
public struct MouseButtonRouter: Sendable {
    public enum Phase: Sendable { case down, drag, up }
    public enum Decision: Equatable, Sendable { case pass, consume, perform(MouseButtonBinding) }
    public private(set) var pressed: Set<Int> = []
    private var wheelInput: Int?
    private var wheelTime: Double = -.infinity
    public init() {}
    public mutating func button(_ number: Int, phase: Phase, proposed: MouseButtonBinding?) -> Decision {
        guard let input = MouseButtonInput(rawValue: number), !input.isWheel else { return .pass }
        switch phase {
        case .up: return pressed.remove(number) == nil ? .pass : .consume
        case .drag: return pressed.contains(number) ? .consume : .pass
        case .down:
            if pressed.contains(number) { return .consume }
            guard let proposed, proposed.isExecutable(on: input) else { return .pass }
            pressed.insert(number)
            return .perform(proposed)
        }
    }
    /// One shortcut per continuous burst; opposite direction and a quiet gap start a new burst.
    public mutating func wheel(_ input: MouseButtonInput, at time: Double, proposed: MouseButtonBinding?) -> Decision {
        guard input.isWheel, time.isFinite, let proposed, proposed.isExecutable else { return .pass }
        defer { wheelInput = input.rawValue; wheelTime = time }
        if wheelInput == input.rawValue, time >= wheelTime, time - wheelTime < 0.15 { return .consume }
        return .perform(proposed)
    }
    public mutating func reset() { self = .init() }
}
