import AppKit
import Combine
import CoreGraphics
import MacPocketCore
import OSLog
import MacPocketUI

/// Ses Çıkışı › "Apple Music kendiliğinden açılınca kapat": quits Music when macOS opens it without being asked (the
/// play key with no player open, headphones or a Bluetooth device connecting). A Music the person opens is never
/// touched; `MusicAutoLaunchRules` decides, and every doubt keeps Music open.
@MainActor
final class MusicLaunchGuardService: ObservableObject {
    static let shared = MusicLaunchGuardService()
    static let enabledKey = "MacPocket.audio.quitUnrequestedMusic"
    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "MusicLaunch")
    /// How long Music has to quit before the attempt is logged as refused. It is never forced.
    private static let quitCheckDelay: Duration = .seconds(3)
    /// Key presses and mouse button presses; pointer movement alone is not a request.
    private static let requestEvents: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]

    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            // Only a change: following a reset must not store the default as a choice.
            if enabled != defaults.bool(forKey: Self.enabledKey) { defaults.set(enabled, forKey: Self.enabledKey) }
            configure()
        }
    }
    private(set) var moduleRunning = false
    private let defaults: UserDefaults
    private var settingObserver: AnyCancellable?
    private var launchObserver: NSObjectProtocol?
    /// MacPocket's own start: the quiet period counts from here, not from turning the option on.
    private let watchingSince = NSRunningApplication.current.launchDate ?? Date()

    /// `shared` in the app; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.enabledKey)
        // Follows Settings › Import and Reset, so a reset stops quitting Music at once.
        settingObserver = DefaultsKeyObserver.shared.follow([Self.enabledKey], in: defaults, into: self, \.enabled) {
            $0.bool(forKey: Self.enabledKey)
        }
    }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        configure()
    }

    func stopForModule() {
        guard moduleRunning else { return }
        moduleRunning = false
        configure()
    }

    private func configure() {
        let wanted = moduleRunning && enabled
        if wanted, launchObserver == nil {
            launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { self?.launched(app) }
            }
        } else if !wanted, let launchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(launchObserver)
            self.launchObserver = nil
        }
    }

    private func launched(_ app: NSRunningApplication) {
        guard moduleRunning, enabled, app.bundleIdentifier == MusicAutoLaunchRules.bundleIdentifier else { return }
        let inputAge = Self.requestEvents.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
        let now = Date()
        let verdict = MusicAutoLaunchRules.verdict(bundleIdentifier: app.bundleIdentifier, launchedAt: app.launchDate, observedAt: now,
                                                   secondsSinceUserInput: inputAge, watchingSince: watchingSince)
        let delay = app.launchDate.map { now.timeIntervalSince($0) } ?? -1
        Self.logger.notice("Music launch: \(String(describing: verdict), privacy: .public), input \(inputAge, format: .fixed(precision: 2), privacy: .public) s ago, reported after \(delay, format: .fixed(precision: 2), privacy: .public) s, active \(app.isActive, privacy: .public)")
        guard verdict == .unrequested, !app.isTerminated else { return }
        guard app.terminate() else {
            Self.logger.error("Music did not accept the quit request")
            return
        }
        // The message waits for Music to be gone: it may refuse or take a moment.
        Task { [app] in
            let clock = ContinuousClock(), deadline = clock.now.advanced(by: Self.quitCheckDelay)
            while !app.isTerminated, clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard app.isTerminated else {
                Self.logger.error("Music is still running after the quit request")
                return
            }
            PocketToast.show(String(localized: "Apple Music kendiliğinden açıldı; kapatıldı"), symbol: "music.note")
        }
    }

    #if DEBUG
    var moduleDiagnosticResources: [String: Int] { ["launchObserver": launchObserver == nil ? 0 : 1] }
    #endif
}
