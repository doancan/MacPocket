import AppKit
import MacPocketCore

/// Where Ghostty is installed and what it can do.
package struct GhosttyInstallation: Equatable, Sendable {
    package let app: URL
    package let version: GhosttyVersion

    package init(app: URL, version: GhosttyVersion) {
        self.app = app
        self.version = version
    }

    package static let bundleIdentifier = "com.mitchellh.ghostty"

    var executable: String { app.appending(path: "Contents/MacOS/ghostty").path }
    var themes: URL { app.appending(path: "Contents/Resources/ghostty/themes", directoryHint: .isDirectory) }
}

/// What the editor needs from Ghostty and macOS, so the logic above runs on fixtures in tests.
package protocol GhosttyControlling: Sendable {
    func installation() async -> GhosttyInstallation?
    /// Runs one read-only `ghostty +…` command.
    func run(_ arguments: [String], of installation: GhosttyInstallation) async throws -> BoundedProcess.Result
    func reload(_ installation: GhosttyInstallation) async -> GhosttyReload
    /// Families Ghostty can use, fixed-width ones first in the picker.
    func fontFamilies() async -> [GhosttyFontFamily]
}

package struct GhosttyFontFamily: Equatable, Sendable, Identifiable {
    package let name: String
    package let isMonospaced: Bool
    package var id: String { name }
    package init(name: String, isMonospaced: Bool) {
        self.name = name
        self.isMonospaced = isMonospaced
    }
}

package enum GhosttyReload: Equatable, Sendable {
    case notRunning
    case reloaded
    /// This Ghostty is not known to reload on a signal, which would end it: the person reloads with ⇧⌘,.
    case manual
}

package struct LiveGhosttyController: GhosttyControlling {
    package init() {}

    package func installation() async -> GhosttyInstallation? {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: GhosttyInstallation.bundleIdentifier),
              let version = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
        return GhosttyInstallation(app: app, version: GhosttyVersion(version))
    }

    package func run(_ arguments: [String], of installation: GhosttyInstallation) async throws -> BoundedProcess.Result {
        try await BoundedProcess.run(installation.executable, arguments, timeout: 15)
    }

    /// The first version whose macOS app was seen to answer SIGUSR2 by reloading. The signal ends a program that does
    /// not handle it, so an older or unknown one is never sent it.
    static let reloadsOnSignal = GhosttyVersion("1.4.0")

    /// Only the app's own processes get the signal, found by bundle identifier: `ghostty +ssh` and other command-line
    /// runs share the program name and do not handle it.
    package func reload(_ installation: GhosttyInstallation) async -> GhosttyReload {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: GhosttyInstallation.bundleIdentifier).filter { !$0.isTerminated }
        guard !running.isEmpty else { return .notRunning }
        let installed = Self.changeDate(of: installation.executable)
        let safe = running.allSatisfy {
            Self.canSignal(version: installation.version, launched: $0.launchDate, installed: installed,
                           sameApp: $0.bundleURL?.standardizedFileURL == installation.app.standardizedFileURL)
        }
        guard safe else { return .manual }
        var sent = true
        for app in running where kill(app.processIdentifier, SIGUSR2) != 0 { sent = false }
        return sent ? .reloaded : .manual
    }

    /// An app updated after it was launched still runs the old version, which the version on disk says nothing about.
    static func canSignal(version: GhosttyVersion, launched: Date?, installed: Date?, sameApp: Bool) -> Bool {
        guard sameApp, version >= reloadsOnSignal, let launched, let installed else { return false }
        return installed < launched
    }

    /// When the file was put in place; an update keeps the build's modification date.
    private static func changeDate(of path: String) -> Date? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_ctimespec.tv_sec))
    }

    @MainActor package func fontFamilies() async -> [GhosttyFontFamily] {
        let manager = NSFontManager.shared
        let fixed = Set((manager.availableFontNames(with: .fixedPitchFontMask) ?? []).compactMap { NSFont(name: $0, size: 12)?.familyName })
        return manager.availableFontFamilies.filter { !$0.hasPrefix(".") }.map { name in
            // Nerd Fonts with double-width icons are not marked fixed-width, yet are made for terminals.
            GhosttyFontFamily(name: name, isMonospaced: fixed.contains(name) || name.localizedCaseInsensitiveContains("mono")
                || name.localizedCaseInsensitiveContains("nerd font") || name.localizedCaseInsensitiveContains("code"))
        }
    }
}
