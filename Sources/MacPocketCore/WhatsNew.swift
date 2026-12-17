import Foundation

/// The build that last ran, so the next launch can tell an update from a fresh install or a downgrade.
public struct InstalledRelease: Equatable, Sendable {
    /// `CFBundleVersion`; it only goes up between releases (enforced at release time), so it decides.
    public let build: Int
    /// `CFBundleShortVersionString`; release notes are keyed by it.
    public let version: String

    public init(build: Int, version: String) {
        self.build = build
        self.version = version
    }
}

/// How the launch after an update shows what changed.
public enum WhatsNewDecision: Equatable, Sendable {
    case none
    /// The Yenilikler window, once: the person restarted into the update themselves (a fixes-only release too).
    case window(since: String?)
    /// A dismissible Overview card: the update was installed on quit or MacPocket started at login, so no window
    /// pops up uninvited.
    case card(since: String?)

    /// - Parameters:
    ///   - stored: the release that ran last, nil before 1.3.2 or on a fresh install.
    ///   - hadPriorUse: the setup wizard was finished before, so a missing `stored` means an update from a
    ///     version that did not record it, not a fresh install.
    ///   - relaunchedByUpdate: Sparkle relaunched MacPocket after the person chose to install.
    ///   - onboardingPending: the setup wizard opens at this launch; a window would land on top of it.
    ///   - notes: the bundled notes; without them there is nothing to show.
    /// `since` is the version the person had before (nil when unknown: show only the current release).
    public static func decide(stored: InstalledRelease?, current: InstalledRelease, hadPriorUse: Bool,
                              relaunchedByUpdate: Bool, onboardingPending: Bool, notes: ReleaseNotes?) -> WhatsNewDecision {
        let since: String?
        switch stored {
        case nil:
            guard hadPriorUse else { return .none }
            since = nil
        case let stored?:
            guard current.build > stored.build else { return .none }
            since = stored.version
        }
        let releases = notes?.releases(after: since, through: current.version) ?? []
        // The person chose the update and restarted into it: the notes answer "what did I just install?", fixes
        // included.
        if relaunchedByUpdate, !onboardingPending, !releases.isEmpty { return .window(since: since) }
        // Otherwise a card only for something worth a look; a fixes-only update stays quiet.
        guard releases.contains(where: { !$0.isFixesOnly }) else { return .none }
        return .card(since: since)
    }
}

/// The Overview card waiting to be opened or dismissed.
public struct WhatsNewCard: Codable, Equatable, Sendable {
    /// After this long the card goes away by itself; the notes stay one click away in the app menu.
    public static let lifetime: TimeInterval = 14 * 24 * 60 * 60

    public let since: String?
    public let version: String
    public let createdAt: Date

    public init(since: String?, version: String, createdAt: Date) {
        self.since = since
        self.version = version
        self.createdAt = createdAt
    }

    /// Shown only for the version that created it and within its lifetime.
    public func isShown(currentVersion: String, now: Date) -> Bool {
        version == currentVersion && now.timeIntervalSince(createdAt) < Self.lifetime
    }
}
