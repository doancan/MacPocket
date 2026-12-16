import Foundation
import MacPocketShared

/// Kapatma Koruması › Kapatma davranışı: the apps that quit when their last window is closed. Off until the person
/// turns it on and picks apps.
public struct LastWindowQuitSettings: DefaultedSettings, Equatable, Sendable {
    public var enabled = false
    /// Bundle identifiers.
    public var apps: [String] = []
    public static let storageKey = "MacPocket.lastWindowQuit.settings"

    public init() {}

    public var isActive: Bool { enabled && apps.contains(where: LastWindowQuitRules.canChoose) }

    public func applies(to bundleIdentifier: String?) -> Bool {
        guard enabled, let bundleIdentifier, LastWindowQuitRules.canChoose(bundleIdentifier) else { return false }
        return apps.contains(bundleIdentifier)
    }

    public static func load(from defaults: UserDefaults) -> LastWindowQuitSettings {
        defaults.data(forKey: storageKey).flatMap(decodeKeepingStoredValues(from:)) ?? LastWindowQuitSettings()
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// The windows an app has, for deciding whether its last one closed.
public struct ApplicationWindowCount: Equatable, Sendable {
    /// Windows Accessibility lists (`LastWindowQuitRules.counts`): this Space, minimized and hidden ones included,
    /// dialogs too; not sheets or floating panels.
    public let listed: Int
    /// Of those, the standard (document and main) windows.
    public let standard: Int
    /// Windows on other Spaces (and in full screen), which Accessibility does not list.
    public let elsewhere: Int

    public init(listed: Int, standard: Int, elsewhere: Int) {
        self.listed = listed
        self.standard = min(standard, listed)
        self.elsewhere = elsewhere
    }

    /// Every window that keeps the app running.
    public var total: Int { listed + elsewhere }
    /// The windows whose closing can make the app quit: a dialog or panel closing never does.
    public var standardTotal: Int { standard + elsewhere }
}

/// Decides whether to quit an app after one of its windows closed. Every unknown keeps the app running.
public enum LastWindowQuitRules {
    /// Finder always runs; MacPocket must not quit itself.
    public static let excludedBundleIdentifiers: Set<String> = [
        "com.apple.finder", PocketIdentity.releaseBundleIdentifier, PocketIdentity.developmentBundleIdentifier,
    ]
    /// Windows an app closes while it starts (splash screens, restored state) are not the person closing them.
    public static let launchGrace: TimeInterval = 5
    /// The wait after a window closes before counting again, so switching documents (one closes, another opens)
    /// is not taken for the last window.
    public static let closeGrace: TimeInterval = 1

    public enum Verdict: Equatable, Sendable {
        case quit
        case notChosen
        /// Finder, MacPocket, or an app without a Dock icon (background or menu bar only).
        case excluded
        case terminated
        case launching
        /// It had no standard window before either: a dialog, panel or sheet closed.
        case hadNoWindow
        case hasWindows
        /// The windows could not be counted.
        case unknown
    }

    /// A document or main window, as opposed to a dialog or panel.
    public static func isStandard(role: String, subrole: String?) -> Bool {
        role == "AXWindow" && subrole == "AXStandardWindow"
    }

    public static func canChoose(_ bundleIdentifier: String) -> Bool {
        !bundleIdentifier.isEmpty && !excludedBundleIdentifiers.contains(bundleIdentifier)
    }

    /// - Parameters:
    ///   - previousStandardWindows: the standard windows (`ApplicationWindowCount.standardTotal`) counted before the
    ///     window closed. With none, what closed was a dialog or a panel.
    ///   - windows: the count now, after `closeGrace`; nil when it could not be read.
    public static func verdict(settings: LastWindowQuitSettings, bundleIdentifier: String?, isRegularApp: Bool, isTerminated: Bool,
                               launchedAt: Date?, now: Date, previousStandardWindows: Int, windows: ApplicationWindowCount?) -> Verdict {
        guard let bundleIdentifier, canChoose(bundleIdentifier), isRegularApp else { return .excluded }
        guard settings.applies(to: bundleIdentifier) else { return .notChosen }
        guard !isTerminated else { return .terminated }
        guard let launchedAt, now.timeIntervalSince(launchedAt) >= launchGrace else { return .launching }
        guard previousStandardWindows > 0 else { return .hadNoWindow }
        guard let windows else { return .unknown }
        return windows.total == 0 ? .quit : .hasWindows
    }

    /// Whether an Accessibility window counts: standard windows and dialogs do (and a window that does not say what
    /// it is); floating panels do not. Sheets have their own role and never reach here.
    public static func counts(role: String, subrole: String?) -> Bool {
        guard role == "AXWindow" else { return false }
        return !["AXFloatingWindow", "AXSystemFloatingWindow"].contains(subrole ?? "")
    }

    /// The WindowServer windows Accessibility did not list, split for `windowsElsewhere`. nil when one of them is on
    /// screen: Accessibility missed a visible window (the person switched Space while counting, or the app answers
    /// only in part), so the count cannot be trusted.
    public static func unlistedOffscreen(_ windows: [(id: UInt32, onScreen: Bool)], listed: Set<UInt32>) -> [UInt32]? {
        let unlisted = windows.filter { !listed.contains($0.id) }
        guard !unlisted.contains(where: \.onScreen) else { return nil }
        return unlisted.map(\.id)
    }

    /// Off-screen WindowServer windows Accessibility did not list: on another Space they are windows, on the current
    /// Space they are the leftovers of closed ones, and with no Space at all they are ordered out. nil when the Space
    /// information is missing or incomplete for any of them.
    public static func windowsElsewhere(offscreen: [UInt32], spaces: WindowSpaceSnapshot) -> Int? {
        guard !offscreen.isEmpty else { return 0 }
        guard spaces.available, !spaces.partial else { return nil }
        var count = 0
        for id in offscreen {
            guard spaces.memberships[id] != nil else { return nil }
            guard let membership = spaces.membership(for: id) else { continue }
            switch membership.isVisible {
            case .some(true): continue
            case .some(false): count += 1
            case .none: return nil
            }
        }
        return count
    }
}
