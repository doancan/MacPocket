import Foundation
import MacPocketShared

/// Pauses (SIGSTOP) chosen apps while they sit in the background and resumes them (SIGCONT) when they come
/// to the front: a backgrounded browser or chat app stops burning CPU and battery until it's used again.
public struct AppFreezeRule: Codable, Hashable, Identifiable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    /// Minutes in the background before freezing.
    public var delayMinutes: Int
    /// Freeze only while the Mac runs on battery; plugging in resumes the app.
    public var onlyOnBattery: Bool

    public init(bundleID: String, delayMinutes: Int = Self.defaultDelayMinutes, onlyOnBattery: Bool = false) {
        self.bundleID = bundleID
        self.delayMinutes = delayMinutes
        self.onlyOnBattery = onlyOnBattery
    }

    public static let delayChoices = [1, 5, 15, 30, 60]
    public static let defaultDelayMinutes = 5

    private enum CodingKeys: String, CodingKey { case bundleID, delayMinutes, onlyOnBattery }

    /// Rules live inside the `rules` array, which settings repair replaces as a whole; an option missing from a
    /// rule saved by an earlier version therefore takes its default here instead of failing the whole list.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try container.decode(String.self, forKey: .bundleID)
        delayMinutes = try container.decodeIfPresent(Int.self, forKey: .delayMinutes) ?? Self.defaultDelayMinutes
        onlyOnBattery = try container.decodeIfPresent(Bool.self, forKey: .onlyOnBattery) ?? false
    }
}

public struct AppFreezerSettings: DefaultedSettings, Equatable, Sendable {
    public var enabled = false
    public var rules: [AppFreezeRule] = []
    public static let storageKey = "MacPocket.freezer.settings"

    /// False when nothing can ever be frozen, so the app list needs no periodic scan.
    public var hasWork: Bool { enabled && !rules.isEmpty }

    /// Adds a default rule for each app that has none yet, also skipping repeats inside `bundleIDs` itself.
    public mutating func addRules(for bundleIDs: [String]) {
        for bundleID in bundleIDs where !rules.contains(where: { $0.bundleID == bundleID }) {
            rules.append(AppFreezeRule(bundleID: bundleID))
        }
    }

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
    /// Why an app is never frozen.
    public enum Protection: Equatable, Sendable {
        /// Its pause would stall the session, the Dock, the desktop or the tools used to recover (Activity Monitor).
        case system
        /// A terminal or an IDE: everything run inside it (builds, servers, ssh, tmux) would stop with it.
        case developerTool
        /// MacPocket, release or development build: the other copy's event taps would stall input.
        case macPocket
    }

    static let systemApps: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter",
        "com.apple.notificationcenterui", "com.apple.WindowManager", "com.apple.Spotlight", "com.apple.SecurityAgent",
        "com.apple.systempreferences", "com.apple.ActivityMonitor",
    ]

    /// Well-known terminals and IDEs. The freezer stops only an app's own processes, but these exist to run other
    /// work, and someone who freezes one most likely expects that work to keep going.
    static let developerTools: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty",
        "com.github.wez.wezterm", "co.zeit.hyper", "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders",
        "com.vscodium", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.sublimetext.4", "com.panic.Nova",
        "com.google.android.studio", "com.google.antigravity",
    ]
    /// Vendors that ship several editions under one prefix (IntelliJ, PyCharm, Fleet…; Warp and Zed channels).
    static let developerToolPrefixes = ["com.jetbrains.", "dev.warp.Warp", "dev.zed.Zed"]

    public static func protection(for bundleID: String) -> Protection? {
        if bundleID == PocketIdentity.releaseBundleIdentifier || PocketIdentity.isDevelopment(bundleIdentifier: bundleID) {
            return .macPocket
        }
        if systemApps.contains(bundleID) { return .system }
        if developerTools.contains(bundleID) || developerToolPrefixes.contains(where: bundleID.hasPrefix) { return .developerTool }
        return nil
    }

    public static func canFreeze(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && protection(for: bundleID) == nil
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
    /// thaws when the rule goes, the feature is turned off, or the rule is for battery only and the Mac is
    /// plugged in; one the person froze stays until they bring it forward or thaw it. Ruled background apps past
    /// their delay are frozen.
    public static func decide(_ app: AppState, settings: AppFreezerSettings, now: Date, onBattery: Bool) -> Decision? {
        let rule = settings.rules.first { $0.bundleID == app.bundleID }.flatMap { !$0.onlyOnBattery || onBattery ? $0 : nil }
        switch app.frozen {
        case .manual?:
            return app.isFrontmost || !canFreeze(app.bundleID) ? .thaw : nil
        case .automatic?:
            return app.isFrontmost || !settings.enabled || rule == nil || !canFreeze(app.bundleID) ? .thaw : nil
        case nil:
            break
        }
        // `rule` is nil here also for a battery-only rule while plugged in.
        guard settings.enabled, let rule, canFreeze(app.bundleID), !app.isFrontmost else { return nil }
        return now.timeIntervalSince(app.backgroundSince) >= Double(rule.delayMinutes) * 60 ? .freeze : nil
    }
}
