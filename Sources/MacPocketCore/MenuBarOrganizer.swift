import Foundation

/// The three groups of the menu bar organizer. macOS can hide status items only per application, so a group
/// always holds bundle identifiers, never single items.
public enum MenuBarItemGroup: String, Codable, CaseIterable, Sendable {
    /// Always on the menu bar.
    case visible
    /// Shown while the organizer is expanded.
    case hidden
    /// Never shown, except briefly when opened from MacPocket's list.
    case alwaysHidden
}

/// What the visibility restriction lets through.
public enum MenuBarVisibilityMode: Equatable, Sendable {
    /// Only the visible group.
    case collapsed
    /// Visible and hidden groups; the always-hidden group stays hidden.
    case expanded
    /// No restriction at all ("Tümünü Geçici Göster", opening an always-hidden item, moving a hidden item).
    case revealAll
}

/// The control status item's symbol pair.
public enum MenuBarControlSymbol: String, Codable, CaseIterable, Sendable {
    case eye, ellipsis, chevron, dot

    public func symbolName(collapsed: Bool) -> String {
        switch self {
        case .eye: collapsed ? "eye.slash" : "eye"
        case .ellipsis: collapsed ? "ellipsis.circle" : "ellipsis.circle.fill"
        case .chevron: collapsed ? "chevron.left" : "chevron.right"
        case .dot: collapsed ? "circle.fill" : "circle"
        }
    }
}

/// How long the hidden icons stay revealed before they hide again.
public enum MenuBarRehideDelay: Int, Codable, CaseIterable, Sendable {
    case never = 0, five = 5, ten = 10, thirty = 30, minute = 60

    /// nil: stay revealed until the person hides them again.
    public var seconds: TimeInterval? { self == .never ? nil : TimeInterval(rawValue) }
}

public struct MenuBarOrganizerSettings: Equatable, Sendable {
    public static let storageKey = "MacPocket.menuBarOrganizer.settings"
    /// Before the three groups there was one hidden list; it is read once and retired by the first save.
    public static let legacyHiddenKey = "MacPocket.menuBarOrganizer.hiddenApplications"
    /// Every key `load(from:ownBundleID:)` reads.
    public static let storageKeys = [storageKey, legacyHiddenKey]
    public static let maximumApplications = 500
    public static let maximumBundleIDLength = 1_024

    /// Sorted, unique, disjoint from `alwaysHidden`.
    public private(set) var hidden: [String] = []
    /// Sorted, unique.
    public private(set) var alwaysHidden: [String] = []
    public var showsControl = true
    public var controlSymbol = MenuBarControlSymbol.eye
    public var showsHiddenCount = true
    public var rehideDelay = MenuBarRehideDelay.thirty
    public var shortcut: KeyCombo?
    /// The person's last choice, restored on launch. A timed reveal does not change it.
    public var collapsed = false

    public init() {}

    /// Apple's own items and MacPocket's control must stay reachable; macOS matches bundle identifiers exactly
    /// and case-sensitively, so the check does too.
    public static func canHide(_ bundleID: String, ownBundleID: String?) -> Bool {
        !bundleID.isEmpty && bundleID.utf8.count <= maximumBundleIDLength && !bundleID.hasPrefix("com.apple.") && bundleID != ownBundleID
    }

    public func group(of bundleID: String) -> MenuBarItemGroup {
        if alwaysHidden.contains(bundleID) { return .alwaysHidden }
        if hidden.contains(bundleID) { return .hidden }
        return .visible
    }

    /// - Returns: whether anything changed. Protected identifiers are refused.
    @discardableResult
    public mutating func setGroup(_ group: MenuBarItemGroup, for bundleID: String, ownBundleID: String?) -> Bool {
        guard Self.canHide(bundleID, ownBundleID: ownBundleID), self.group(of: bundleID) != group else { return false }
        // A full group refuses rather than silently making the app visible.
        if group == .hidden, hidden.count >= Self.maximumApplications { return false }
        if group == .alwaysHidden, alwaysHidden.count >= Self.maximumApplications { return false }
        hidden.removeAll { $0 == bundleID }
        alwaysHidden.removeAll { $0 == bundleID }
        switch group {
        case .visible: break
        case .hidden: hidden = (hidden + [bundleID]).sorted()
        case .alwaysHidden: alwaysHidden = (alwaysHidden + [bundleID]).sorted()
        }
        return true
    }

    /// Drops protected, empty, oversized and duplicate identifiers; an identifier in both lists stays always
    /// hidden, the more private choice.
    public func sanitized(ownBundleID: String?) -> Self {
        var copy = self
        let always = Self.clean(alwaysHidden, ownBundleID: ownBundleID)
        copy.alwaysHidden = always
        copy.hidden = Self.clean(hidden.filter { !always.contains($0) }, ownBundleID: ownBundleID)
        return copy
    }

    private static func clean(_ ids: [String], ownBundleID: String?) -> [String] {
        Array(Set(ids.prefix(maximumApplications * 4)).filter { canHide($0, ownBundleID: ownBundleID) }).sorted().prefix(maximumApplications).map { $0 }
    }

    public static func load(from defaults: UserDefaults, ownBundleID: String?) -> Self {
        if let data = defaults.data(forKey: storageKey) {
            return ((try? JSONDecoder().decode(Self.self, from: data)) ?? Self()).sanitized(ownBundleID: ownBundleID)
        }
        if defaults.object(forKey: storageKey) != nil { return Self() }
        var migrated = Self()
        migrated.hidden = (defaults.array(forKey: legacyHiddenKey) ?? []).compactMap { $0 as? String }
        return migrated.sanitized(ownBundleID: ownBundleID)
    }

    public func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.legacyHiddenKey)
    }
}

extension MenuBarOrganizerSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case hidden, alwaysHidden, showsControl, controlSymbol, showsHiddenCount, rehideDelay, shortcut, collapsed
    }

    /// Field by field: a corrupt or unknown value falls back to its default without discarding its neighbours.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? container.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        hidden = value(.hidden, [String]())
        alwaysHidden = value(.alwaysHidden, [String]())
        showsControl = value(.showsControl, true)
        controlSymbol = value(.controlSymbol, MenuBarControlSymbol.eye)
        showsHiddenCount = value(.showsHiddenCount, true)
        rehideDelay = value(.rehideDelay, MenuBarRehideDelay.thirty)
        shortcut = value(.shortcut, KeyCombo?.none)
        collapsed = value(.collapsed, false)
    }
}

/// The bundle identifiers the visibility restriction lets through. It is an allowlist: every app not on it,
/// including one launched later, loses its menu bar items, so the caller re-applies it when apps launch.
public enum MenuBarAllowlist {
    /// Items macOS itself draws; hiding them would take away the clock, Control Center and input menus.
    public static let systemBundleIDs: Set<String> = [
        "com.apple.MenuBarAgent", "com.apple.systemuiserver", "com.apple.controlcenter", "com.apple.TextInputMenuAgent",
        "com.apple.Siri", "com.apple.Spotlight", "com.apple.wifi.WiFiAgent", "com.apple.UserNotificationCenter",
        "com.apple.notificationcenterui", "com.apple.loginwindow"
    ]

    /// Running applications whose items the mode hides. Protected identifiers never appear. `alsoShowing` lets
    /// single apps through on top of the mode: an item opened from MacPocket's list shows alone, not its group.
    public static func blocked(running: Set<String>, settings: MenuBarOrganizerSettings, mode: MenuBarVisibilityMode,
                               ownBundleID: String?, alsoShowing: Set<String> = []) -> Set<String> {
        let groups: [String]
        switch mode {
        case .collapsed: groups = settings.hidden + settings.alwaysHidden
        case .expanded: groups = settings.alwaysHidden
        case .revealAll: groups = []
        }
        return Set(groups).intersection(running).subtracting(alsoShowing).filter { MenuBarOrganizerSettings.canHide($0, ownBundleID: ownBundleID) }
    }

    /// Whether the restriction in force (`applied`) still does the job of `allowed`: everything `allowed` lets
    /// through is on it, and nothing else on it is an app the settings hide. An app that quit stays on the list
    /// harmlessly, so a quit, or a relaunch of an app that was let through before, needs no new restriction.
    public static func covers(_ applied: Set<String>, allowed: Set<String>, settings: MenuBarOrganizerSettings,
                              mode: MenuBarVisibilityMode, ownBundleID: String?, alsoShowing: Set<String> = []) -> Bool {
        guard allowed.isSubset(of: applied) else { return false }
        let others = applied.subtracting(allowed)
        return blocked(running: others, settings: settings, mode: mode, ownBundleID: ownBundleID, alsoShowing: alsoShowing).isEmpty
    }

    /// nil when the mode hides nothing: the caller then releases the restriction instead of applying one.
    public static func allowed(running: Set<String>, settings: MenuBarOrganizerSettings, mode: MenuBarVisibilityMode,
                               ownBundleID: String?, alsoShowing: Set<String> = []) -> Set<String>? {
        let blocked = blocked(running: running, settings: settings, mode: mode, ownBundleID: ownBundleID, alsoShowing: alsoShowing)
        guard !blocked.isEmpty else { return nil }
        var allowed = running.subtracting(blocked).union(systemBundleIDs)
        if let ownBundleID { allowed.insert(ownBundleID) }
        return allowed
    }
}
