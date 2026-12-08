import Foundation

/// Which MacPocket this process belongs to: the release app or the development build ("MacPocket Dev").
///
/// The two builds can sit on one Mac side by side because everything that identifies an installation
/// derives from here: the bundle identifier (and with it preferences and privacy grants), the Application
/// Support folder, and the privileged helper's launchd service. Extensions (the widget) and the helper read
/// their variant from their own bundle, whose identifier starts with the app's.
public enum PocketIdentity {
    public static let releaseBundleIdentifier = "com.doancan.MacPocket"
    public static let developmentBundleIdentifier = "com.doancan.MacPocket.dev"

    /// True in the development build and in its extensions and helper.
    public static let isDevelopment = isDevelopment(bundleIdentifier: Bundle.main.bundleIdentifier)

    /// Only the two known identifiers count: anything else (tests, the probe, a renamed copy) is treated as the
    /// release app, so paths and service names never come from an arbitrary identifier.
    public static func isDevelopment(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier == developmentBundleIdentifier || bundleIdentifier.hasPrefix(developmentBundleIdentifier + ".")
    }

    /// The app's bundle identifier, also inside its helper and extensions.
    public static var appBundleIdentifier: String { isDevelopment ? developmentBundleIdentifier : releaseBundleIdentifier }

    /// "MacPocket" or "MacPocket Dev": the Application Support folder and the name people see.
    public static var displayName: String { folderName(development: isDevelopment) }

    public static func folderName(development: Bool) -> String { development ? "MacPocket Dev" : "MacPocket" }

    /// `~/Library/Application Support/MacPocket` (or `MacPocket Dev`) for the running process.
    public static var supportDirectory: URL {
        URL.applicationSupportDirectory.appending(path: displayName, directoryHint: .isDirectory)
    }

    /// The same folder relative to the home folder, for code that builds paths from the real home (sandboxed
    /// extensions, whose own Application Support lives in their container).
    public static var supportPathInHome: String { "Library/Application Support/\(displayName)" }

    /// The privileged helper's launchd label and Mach service.
    public static var helperServiceName: String { appBundleIdentifier + ".FanHelper" }
}
