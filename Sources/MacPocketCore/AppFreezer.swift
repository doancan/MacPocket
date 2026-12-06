import Foundation

/// Pauses (SIGSTOP) chosen apps while they sit in the background and resumes them (SIGCONT) when they come
/// to the front: a backgrounded browser or chat app stops burning CPU and battery until it's used again.
public struct AppFreezeRule: Codable, Hashable, Identifiable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    /// Minutes in the background before freezing.
    public var delayMinutes: Int

    public init(bundleID: String, delayMinutes: Int = 5) {
        self.bundleID = bundleID
        self.delayMinutes = delayMinutes
    }

    public static let delayChoices = [1, 5, 15, 30, 60]
}

public struct AppFreezerSettings: DefaultedSettings, Equatable, Sendable {
    public var enabled = false
    public var rules: [AppFreezeRule] = []
    public static let storageKey = "MacPocket.freezer.settings"

    /// False when nothing can ever be frozen, so the app list needs no periodic scan.
    public var hasWork: Bool { enabled && !rules.isEmpty }

    public init() {}

    public static func load(from defaults: UserDefaults) -> AppFreezerSettings {
        guard let data = defaults.data(forKey: storageKey),
              var settings = decodeKeepingStoredValues(from: data) else { return AppFreezerSettings() }
        // Rules for apps that must never be paused are dropped even if a file says otherwise.
        settings.rules.removeAll { !AppFreezer.canFreeze($0.bundleID) }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// Why an app is frozen.
public enum FreezeOrigin: Equatable, Sendable {
    /// A rule froze it after its delay in the background.
    case automatic
    /// The person chose “Şimdi dondur”.
    case manual
}

public enum AppFreezer {
    /// Apps whose pause would stall the session, the Dock, the desktop or MacPocket itself.
    static let neverFreeze: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter",
        "com.apple.notificationcenterui", "com.apple.WindowManager", "com.apple.Spotlight", "com.apple.SecurityAgent",
        "com.apple.systempreferences", "com.apple.ActivityMonitor", "com.apple.Terminal", "com.doancan.MacPocket",
    ]

    public static func canFreeze(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && !neverFreeze.contains(bundleID)
    }

    /// A running app as the freezer sees it.
    public struct AppState: Equatable, Sendable {
        public let bundleID: String
        public let isFrontmost: Bool
        /// When MacPocket last saw the app leave the front, or first saw it in the background.
        public let backgroundSince: Date
        /// How the app was frozen; nil while it runs.
        public let frozen: FreezeOrigin?

        public init(bundleID: String, isFrontmost: Bool, backgroundSince: Date, frozen: FreezeOrigin?) {
            self.bundleID = bundleID
            self.isFrontmost = isFrontmost
            self.backgroundSince = backgroundSince
            self.frozen = frozen
        }
    }

    public enum Decision: Equatable, Sendable { case freeze, thaw }

    /// What to do with one app now. Every frozen app thaws when it comes to the front. One frozen by a rule also
    /// thaws when the rule goes or the feature is turned off; one the person froze stays until they bring it
    /// forward or thaw it. Ruled background apps past their delay are frozen.
    public static func decide(_ app: AppState, settings: AppFreezerSettings, now: Date) -> Decision? {
        let rule = settings.rules.first { $0.bundleID == app.bundleID }
        switch app.frozen {
        case .manual?:
            return app.isFrontmost || !canFreeze(app.bundleID) ? .thaw : nil
        case .automatic?:
            return app.isFrontmost || !settings.enabled || rule == nil || !canFreeze(app.bundleID) ? .thaw : nil
        case nil:
            break
        }
        guard settings.enabled, let rule, canFreeze(app.bundleID), !app.isFrontmost else { return nil }
        return now.timeIntervalSince(app.backgroundSince) >= Double(rule.delayMinutes) * 60 ? .freeze : nil
    }
}
