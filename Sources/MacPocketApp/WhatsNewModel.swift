import Foundation
import MacPocketCore
import OSLog
import SwiftUI

/// What changed in this version, and whether this launch shows it: the window once after the person restarted
/// into an update, otherwise a dismissible Overview card. The decision itself is `WhatsNewDecision`.
@MainActor
@Observable
final class WhatsNewModel {
    /// Inert outside a packaged app (`swift run`, tests): nothing is decided or stored there.
    static let shared = WhatsNewModel(defaults: .standard, running: Bundle.main.bundleURL.pathExtension == "app" ? .running : nil,
                                      notes: WhatsNewModel.bundledNotes())

    enum Key {
        static let lastSeenBuild = "MacPocket.whatsNew.lastSeenBuild"
        static let lastSeenVersion = "MacPocket.whatsNew.lastSeenVersion"
        static let relaunchedByUpdate = "MacPocket.whatsNew.relaunchedByUpdate"
        static let card = "MacPocket.whatsNew.card"
    }

    let notes: ReleaseNotes?
    let running: InstalledRelease?
    /// The version the window starts after; nil shows the running release only.
    private(set) var windowSince: String?
    private(set) var card: WhatsNewCard?
    @ObservationIgnored private var opensWindowAtLaunch = false
    @ObservationIgnored private let defaults: UserDefaults
    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "WhatsNew")

    init(defaults: UserDefaults, running: InstalledRelease?, notes: ReleaseNotes?, now: Date = Date()) {
        self.defaults = defaults
        self.running = running
        self.notes = notes
        guard let running else { return }
        evaluateLaunch(running: running, now: now)
    }

    /// The releases the window lists, newest first.
    var releases: [ReleaseNotes.Release] {
        guard let notes else { return [] }
        let current = running?.version ?? notes.releases.first?.version ?? ""
        return notes.releases(after: windowSince, through: current)
    }

    /// The Overview card, while it is due.
    func visibleCard(now: Date = Date()) -> WhatsNewCard? {
        guard let card, let running, card.isShown(currentVersion: running.version, now: now) else { return nil }
        return card
    }

    /// True once, at the launch that should open the window.
    func takeLaunchWindow() -> Bool {
        defer { opensWindowAtLaunch = false }
        return opensWindowAtLaunch
    }

    /// Before opening the window: from the card (everything since the version the person had) or from the menu
    /// (this release). Either way the card has done its job.
    func prepareWindow(since: String?) {
        windowSince = since
        dismissCard()
    }

    func dismissCard() {
        card = nil
        defaults.removeObject(forKey: Key.card)
    }

    /// Called just before Sparkle relaunches into an update the person chose to install.
    static func markRelaunchedByUpdate(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: Key.relaunchedByUpdate)
    }

    /// The quit for that relaunch was refused; a later install on quit must not open the window uninvited.
    static func clearRelaunchMarker(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: Key.relaunchedByUpdate)
    }

    private func evaluateLaunch(running: InstalledRelease, now: Date) {
        let stored = (defaults.object(forKey: Key.lastSeenBuild) as? Int).map {
            InstalledRelease(build: $0, version: defaults.string(forKey: Key.lastSeenVersion) ?? "")
        }
        let decision = WhatsNewDecision.decide(stored: stored, current: running,
                                               hadPriorUse: OnboardingRecord.wasEverCompleted(defaults),
                                               relaunchedByUpdate: defaults.bool(forKey: Key.relaunchedByUpdate),
                                               onboardingPending: OnboardingRecord.needsPresentation(defaults), notes: notes)
        defaults.removeObject(forKey: Key.relaunchedByUpdate)
        defaults.set(running.build, forKey: Key.lastSeenBuild)
        defaults.set(running.version, forKey: Key.lastSeenVersion)
        card = defaults.data(forKey: Key.card).flatMap { try? JSONDecoder().decode(WhatsNewCard.self, from: $0) }
        switch decision {
        case .none:
            if card != nil, visibleCard(now: now) == nil { dismissCard() }
        case .window(let since):
            windowSince = since
            opensWindowAtLaunch = true
            dismissCard()
        case .card(let since):
            let card = WhatsNewCard(since: since, version: running.version, createdAt: now)
            self.card = card
            windowSince = since
            do {
                defaults.set(try JSONEncoder().encode(card), forKey: Key.card)
            } catch {
                Self.logger.error("Could not store the What's New card: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// `<lang>.lproj/ReleaseNotes.json` in the release notes language for the app's language (Bundle follows the
    /// language override): Turkish for Turkish, English for every other language.
    private static func bundledNotes(bundle: Bundle = .main) -> ReleaseNotes? {
        let language = ReleaseNotes.Language(appLanguage: bundle.preferredLocalizations.first)
        guard let url = bundle.url(forResource: "ReleaseNotes", withExtension: "json", subdirectory: nil,
                                   localization: language.rawValue) else {
            return nil
        }
        do {
            return try ReleaseNotes(data: Data(contentsOf: url))
        } catch {
            logger.error("Could not read the bundled release notes: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

extension InstalledRelease {
    /// This app's `CFBundleVersion` and `CFBundleShortVersionString`; nil when either is missing or not a number.
    static var running: InstalledRelease? {
        let info = Bundle.main.infoDictionary
        guard let build = (info?["CFBundleVersion"] as? String).flatMap(Int.init),
              let version = info?["CFBundleShortVersionString"] as? String else { return nil }
        return InstalledRelease(build: build, version: version)
    }
}
