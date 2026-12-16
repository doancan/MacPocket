import Foundation

/// A short trigger that is replaced by longer text wherever the person types it.
public struct TextSnippet: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Matched exactly as typed: case-sensitive, compared by canonical equivalence (so a precomposed and a
    /// decomposed "ş" are the same), never case-folded, because folding breaks Turkish İ/i and I/ı.
    public var trigger: String
    /// May contain `{date}`, `{time}`, `{clipboard}` and `{cursor}`; see `TextSnippetTemplate`.
    public var expansion: String
    /// Optional; the list shows the trigger when it is empty.
    public var title: String
    public var isEnabled: Bool
    /// Bundle identifiers of apps this snippet does not expand in, on top of the tool-wide exclusions.
    public var excludedApps: [String]
    public var useCount: Int
    public var lastUsed: Date?

    public init(id: UUID = UUID(), trigger: String, expansion: String, title: String = "", isEnabled: Bool = true,
                excludedApps: [String] = [], useCount: Int = 0, lastUsed: Date? = nil) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
        self.title = title
        self.isEnabled = isEnabled
        self.excludedApps = excludedApps
        self.useCount = useCount
        self.lastUsed = lastUsed
    }

    private enum CodingKeys: String, CodingKey {
        case id, trigger, expansion, title, isEnabled, excludedApps, useCount, lastUsed
    }

    /// Only the trigger and the expansion are required, so a hand-written or older file imports; a missing id gets
    /// a new one.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        trigger = try container.decode(String.self, forKey: .trigger)
        expansion = try container.decode(String.self, forKey: .expansion)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        excludedApps = try container.decodeIfPresent([String].self, forKey: .excludedApps) ?? []
        useCount = max(0, try container.decodeIfPresent(Int.self, forKey: .useCount) ?? 0)
        lastUsed = try container.decodeIfPresent(Date.self, forKey: .lastUsed)
    }

    /// What the list shows as the snippet's name.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? trigger : trimmed
    }
}

/// Tool-wide settings, kept in preferences so they travel with the settings export. The snippets themselves are a
/// file in the support folder (`TextSnippetStore`).
public struct TextSnippetSettings: DefaultedSettings, Equatable, Sendable {
    /// Off until the person turns it on: watching what is typed must be a choice, never an update side effect.
    public var enabled = false
    /// Bundle identifiers of apps no snippet expands in.
    public var excludedApps: [String] = []

    public static let storageKey = "MacPocket.textSnippets.settings"
    public static let storageKeys = [storageKey]

    public init() {}

    public static func load(from defaults: UserDefaults) -> TextSnippetSettings {
        stored(in: defaults, key: storageKey)
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// Where a snippet may expand.
public enum TextSnippetPolicy {
    /// Password managers: never expand inside them, whatever the person's lists say. Their fields are not always
    /// marked secure, and a snippet typed into a vault search or a password field there would leak text into the
    /// wrong place. The one list of these identifiers.
    public static let passwordManagerBundleIDs: Set<String> = [
        "com.apple.Passwords", "com.apple.keychainaccess",
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.dashlane.dashlanephonefinal",
        "in.sinew.Enpass-Desktop", "com.markmcguill.strongbox.mac", "com.lastpass.LastPass",
        "me.proton.pass.electron", "com.nordpass.macos.NordPass",
    ]

    /// Whether `snippet` may expand in the app with `bundleID` (nil when unknown).
    public static func allows(_ snippet: TextSnippet, in bundleID: String?, settings: TextSnippetSettings) -> Bool {
        guard snippet.isEnabled else { return false }
        guard let bundleID else { return true }
        return !passwordManagerBundleIDs.contains(bundleID) && !settings.excludedApps.contains(bundleID)
            && !snippet.excludedApps.contains(bundleID)
    }
}

/// What the Text Snippets page reports, from facts the service can observe.
public enum TextSnippetStatus: Equatable, Sendable {
    /// The module is switched off in MacPocket.
    case moduleOff
    /// The person has not turned expansion on.
    case off
    /// Expansion is on but no enabled snippet is free of errors, so nothing is watched.
    case noSnippets
    /// Accessibility access is missing (never granted, or revoked).
    case needsPermission
    /// Access is granted but macOS refused to create the event tap.
    case tapFailed
    case active

    /// Trust decides before the tap does: a tap object that outlives a revoked permission expands nothing.
    public init(moduleRunning: Bool, enabled: Bool, hasExpandableSnippets: Bool, trusted: Bool, tapInstalled: Bool) {
        if !moduleRunning { self = .moduleOff }
        else if !enabled { self = .off }
        else if !hasExpandableSnippets { self = .noSnippets }
        else if !trusted { self = .needsPermission }
        else if tapInstalled { self = .active }
        else { self = .tapFailed }
    }

    /// Whether the keyboard tap should exist: only while it can expand something.
    public static func wantsTap(moduleRunning: Bool, enabled: Bool, hasExpandableSnippets: Bool, trusted: Bool) -> Bool {
        moduleRunning && enabled && hasExpandableSnippets && trusted
    }
}
