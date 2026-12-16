import Foundation

/// Tells a Music launch the person asked for (Dock, Spotlight, Finder, Launchpad: each starts with a click or a key
/// press) from one macOS made by itself (the play key with no player open, headphones or a Bluetooth device
/// connecting). See docs/decisions/0024-recognizing-unrequested-music-launches.md.
///
/// Every doubt resolves to leaving Music open: quitting a Music the person opened is worse than missing one.
public enum MusicAutoLaunchRules {
    public static let bundleIdentifier = "com.apple.Music"
    /// A click or key press up to this long before the launch counts as the person asking for it. Any input after
    /// the launch counts too.
    public static let requestWindow: TimeInterval = 1.5
    /// Launches in the first moments after MacPocket starts are left alone: at login macOS reopens apps itself, and
    /// MacPocket's own start is not a moment the person sees.
    public static let startupQuietPeriod: TimeInterval = 30
    /// A launch reported later than this is too old to judge.
    public static let maximumReportDelay: TimeInterval = 15

    public enum Verdict: Equatable, Sendable {
        /// Quit it.
        case unrequested
        /// A click or key press came with the launch.
        case requested
        case notMusic
        case duringStartup
        /// The launch time is unknown or too old.
        case unknown
    }

    /// - Parameters:
    ///   - launchedAt: the process's launch time.
    ///   - observedAt: when the launch was reported.
    ///   - secondsSinceUserInput: at `observedAt`, the time since the last key press or mouse button press.
    ///   - watchingSince: when MacPocket started watching.
    public static func verdict(bundleIdentifier: String?, launchedAt: Date?, observedAt: Date,
                               secondsSinceUserInput: TimeInterval, watchingSince: Date) -> Verdict {
        guard bundleIdentifier == Self.bundleIdentifier else { return .notMusic }
        guard let launchedAt, secondsSinceUserInput.isFinite, secondsSinceUserInput >= 0 else { return .unknown }
        let delay = observedAt.timeIntervalSince(launchedAt)
        guard delay >= -1, delay <= maximumReportDelay else { return .unknown }
        guard launchedAt.timeIntervalSince(watchingSince) >= startupQuietPeriod else { return .duringStartup }
        let lastInput = observedAt.addingTimeInterval(-secondsSinceUserInput)
        return lastInput >= launchedAt.addingTimeInterval(-requestWindow) ? .requested : .unrequested
    }
}
