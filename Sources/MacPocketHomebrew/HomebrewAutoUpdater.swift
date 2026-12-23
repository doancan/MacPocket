import AppKit
import Combine
import MacPocketCore
import Observation
import OSLog
import UserNotifications

/// Upgrades the Homebrew packages the person chose, on a schedule and without asking (ADR 0028). It runs while the
/// Developer module is on, never in tests or the development build (unless its override is set), never runs sudo
/// and takes the same one-change-at-a-time gate as every other Homebrew change. Every run is kept in a short
/// history the Homebrew tab shows; a failure stays visible there whatever the notification choice.
@MainActor
@Observable
package final class HomebrewAutoUpdater {
    /// How often the schedule is looked at; a run is due at most once a day.
    static let checkInterval: Duration = .seconds(15 * 60)

    package private(set) var settings: HomebrewAutoUpdateSettings
    package private(set) var state: HomebrewAutoUpdateState
    /// A run is upgrading or about to.
    package private(set) var running = false
    /// What the run is doing now, for the tab.
    package private(set) var currentStep: String?
    /// Why the last run, scheduled or asked for from the tab, did not start; cleared by the next run.
    package private(set) var notStarted: String?

    /// Called on the main actor after a run changed something, so the tab reads its lists again.
    @ObservationIgnored var onFinish: (() -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var settingsObserver: AnyCancellable?
    @ObservationIgnored private let makeClient: @Sendable () async -> HomebrewClient?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let runningApps: @MainActor () -> Set<String>
    @ObservationIgnored private let ownApps: Set<String>
    @ObservationIgnored private let permitted: () -> Bool
    @ObservationIgnored private let notify: (HomebrewAutoUpdateRecord) -> Void
    @ObservationIgnored private let busy: (Bool) -> Void
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "HomebrewAutoUpdate")

    package init(defaults: UserDefaults = .standard,
         makeClient: @escaping @Sendable () async -> HomebrewClient? = HomebrewModel.systemClient,
         now: @escaping () -> Date = Date.init,
         runningApps: @escaping @MainActor () -> Set<String> = { HomebrewAutoUpdater.runningAppNames() },
         ownApps: Set<String> = HomebrewAutoUpdater.ownAppNames,
         permitted: (() -> Bool)? = nil,
         notify: @escaping (HomebrewAutoUpdateRecord) -> Void,
         busy: @escaping (Bool) -> Void) {
        self.defaults = defaults
        self.makeClient = makeClient
        self.now = now
        self.runningApps = runningApps
        self.ownApps = ownApps
        self.permitted = permitted ?? {
            HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: Bundle.main.bundleIdentifier,
                                            isPackagedApp: Bundle.main.bundleURL.pathExtension == "app",
                                            developmentOverride: defaults.bool(forKey: HomebrewAutoUpdateSettings.developmentOverrideKey))
        }
        self.notify = notify
        self.busy = busy
        settings = HomebrewAutoUpdateSettings.load(from: defaults)
        state = HomebrewAutoUpdateState.load(from: defaults)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([HomebrewAutoUpdateSettings.key], in: defaults, into: self, \.settings,
                                                             load: HomebrewAutoUpdateSettings.load(from:))
    }

    /// Whether unattended runs can happen in this copy of MacPocket at all.
    package var isPermitted: Bool { permitted() }

    /// When the next run is due; nil while nothing is chosen.
    package var nextRun: Date? {
        guard settings.isActive else { return nil }
        let earliest = (startedAt ?? now()).addingTimeInterval(HomebrewAutoUpdatePolicy.launchDelay)
        guard let last = state.lastAttempt else { return earliest }
        return max(earliest, last.addingTimeInterval(settings.schedule.interval))
    }

    // MARK: Module

    /// The Developer module started: runs become possible, the first one no sooner than the launch delay.
    package func start() {
        guard loopTask == nil else { return }
        startedAt = now()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.checkInterval)
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
    }

    /// The Developer module stopped or MacPocket quits: no new run, and a running brew gets SIGINT.
    package func stop() {
        loopTask?.cancel()
        loopTask = nil
        startedAt = nil
        runTask?.cancel()
    }

    /// Starts a run when one is due. Cheap when none is.
    func tick() {
        guard startedAt != nil, !running, permitted(),
              HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: now(), startedAt: startedAt ?? now()) else { return }
        begin()
    }

    /// Runs now, from the tab, whatever the schedule; the same rules apply.
    package func runNow() {
        guard !running, settings.isActive, permitted() else { return }
        begin()
    }

    // MARK: Settings

    package func setChosen(_ id: HomebrewPackageID, _ chosen: Bool) {
        settings.set(id, chosen: chosen)
        settings.save(to: defaults)
    }

    package func setSchedule(_ schedule: HomebrewAutoUpdateSettings.Schedule) {
        settings.schedule = schedule
        settings.save(to: defaults)
    }

    package func setNotifies(_ notifies: Bool) {
        settings.notifies = notifies
        settings.save(to: defaults)
    }

    package func clearHistory() {
        state.history = []
        state.save(to: defaults)
    }

    // MARK: Run

    private func begin() {
        notStarted = nil
        running = true
        busy(true)
        runTask = Task { [weak self] in
            await self?.run()
            guard let self else { return }
            self.running = false
            self.currentStep = nil
            self.runTask = nil
            self.busy(false)
        }
    }

    private func run() async {
        guard let client = await makeClient() else { return }
        let label = String(localized: "Otomatik güncelleme")
        // The catalog first, so "outdated" is today's answer. Another change running means no run this time and no
        // attempt recorded: the next check tries again.
        currentStep = String(localized: "Paket listeleri yenileniyor")
        var problem: String?
        do {
            try await client.perform(.update, label: label, onOutput: { _ in })
        } catch .busy(let running) {
            notStarted = String(localized: "Başlamadı: önce süren işlem bitmeli (\(running)). Sonraki denetimde yeniden denenir.")
            return
        } catch .locked {
            notStarted = String(localized: "Başlamadı: Homebrew başka bir işlemle meşgul (bir Terminal penceresinde olabilir). Sonraki denetimde yeniden denenir.")
            return
        } catch .cancelled {
            return
        } catch {
            // Without a fresh catalog the last one still says what is outdated; the run goes on and says so.
            problem = String(localized: "Paket listeleri yenilenemedi: \(error.localizedDescription)")
        }
        state.lastAttempt = now()
        state.save(to: defaults)

        let inventory: HomebrewInventory
        do {
            inventory = try await client.inventory()
        } catch .cancelled {
            return
        } catch {
            finish(HomebrewAutoUpdateRecord(date: now(), outcomes: [], problem: String(localized: "Paketler okunamadı: \(error.localizedDescription)")))
            return
        }
        let plan = HomebrewAutoUpdatePolicy.plan(settings, inventory: inventory, runningApps: runningApps(), ownApps: ownApps)
        var outcomes = plan.skipped
        for item in plan.upgrades {
            guard !Task.isCancelled else { break }
            // An earlier upgrade can take many minutes: an app opened or a package switched off meanwhile is left alone.
            let current = HomebrewAutoUpdatePolicy.plan(settings, inventory: inventory, runningApps: runningApps(), ownApps: ownApps)
            guard current.upgrades.contains(item) else {
                outcomes += current.skipped.filter { $0.kind == item.kind && ($0.package == item.name || $0.package.hasSuffix("/" + item.name)) }
                continue
            }
            currentStep = String(localized: "\(item.name) güncelleniyor")
            do {
                try await client.perform(.upgrade(item.id), label: label, onOutput: { _ in })
                outcomes.append(.init(item.id, .upgraded(from: item.installedVersions.last ?? "—", to: item.latestVersion)))
            } catch .cancelled {
                break
            } catch {
                outcomes.append(HomebrewAutoUpdatePolicy.outcome(for: item.id, error: error))
            }
        }
        finish(HomebrewAutoUpdateRecord(date: now(), outcomes: outcomes, problem: problem))
        // `brew update` ran whether or not anything was upgraded, so the lists may have changed either way.
        onFinish?()
    }

    private func finish(_ record: HomebrewAutoUpdateRecord) {
        // A run with nothing to tell would push the ones that matter out of the short history.
        guard !record.isQuiet else { return }
        state.record(record)
        state.save(to: defaults)
        if record.failureCount > 0 {
            Self.logger.error("Homebrew automatic update: \(record.failureCount, privacy: .public) problem(s)")
        }
        if settings.notifies { notify(record) }
    }

    // MARK: System

    /// The file names of the running apps (`Example Editor.app`), compared with a cask's app names.
    static func runningAppNames() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.lastPathComponent })
    }

    /// MacPocket's own app names, whichever build this is and whatever it was renamed to.
    nonisolated static var ownAppNames: Set<String> {
        ["MacPocket.app", "MacPocket Dev.app", Bundle.main.bundleURL.lastPathComponent].filter { $0.hasSuffix(".app") }.reduce(into: []) { $0.insert($1) }
    }

    /// Posts the run's outcome as a notification. UserNotifications needs a real app bundle, so the app calls this only
    /// when it has one.
    package static func postNotification(_ record: HomebrewAutoUpdateRecord) {
        let content = UNMutableNotificationContent()
        content.title = record.failureCount > 0 ? String(localized: "Otomatik Homebrew güncellemesinde sorun var")
            : String(localized: "Homebrew paketleri güncellendi")
        content.body = HomebrewAutoUpdateText.summary(record)
        content.threadIdentifier = "MacPocket.homebrew.autoUpdate"
        let request = UNNotificationRequest(identifier: "MacPocket.homebrew.autoUpdate." + UUID().uuidString, content: content, trigger: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .provisional])
            }
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            try? await center.add(request)
        }
    }
}

/// The words for a run's outcome, shared by the notification and the tab.
package enum HomebrewAutoUpdateText {
    package static func summary(_ record: HomebrewAutoUpdateRecord) -> String {
        var parts: [String] = []
        let upgraded = record.outcomes.compactMap { outcome -> String? in
            if case .upgraded = outcome.result { outcome.package } else { nil }
        }
        if !upgraded.isEmpty { parts.append(String(localized: "Güncellendi: \(upgraded.formatted(.list(type: .and)))")) }
        let skipped = record.outcomes.filter { if case .skipped = $0.result { true } else { false } }
        if !skipped.isEmpty { parts.append(String(localized: "Atlandı: \(skipped.map(\.package).formatted(.list(type: .and)))")) }
        let failed = record.outcomes.filter(\.isFailure)
        if !failed.isEmpty { parts.append(String(localized: "Güncellenemedi: \(failed.map(\.package).formatted(.list(type: .and)))")) }
        if let problem = record.problem { parts.append(problem) }
        return parts.isEmpty ? String(localized: "Seçili paketlerin hepsi güncel.") : parts.joined(separator: " · ")
    }

    package static func detail(_ result: HomebrewAutoUpdateOutcome.Result) -> String {
        switch result {
        case .upgraded(let from, let to): "\(from) → \(to)"
        case .failed(let message): message
        case .skipped(.pinned): String(localized: "Sabitlenmiş; sabitlemeyi kaldırınca güncellenir.")
        case .skipped(.appRunning): String(localized: "Uygulama açıktı; bir dahaki sefere denenecek.")
        case .skipped(.needsPassword): String(localized: "Yönetici parolası istiyor; otomatik güncelleme sudo çalıştırmaz. Güncellemeler’den elle güncelle.")
        case .skipped(.ownApp): String(localized: "MacPocket kendini kendi güncelleyicisiyle günceller.")
        case .skipped(.notInstalled): String(localized: "Artık kurulu değil.")
        case .skipped(.busy): String(localized: "Başka bir Homebrew işlemi sürüyordu; bir dahaki sefere denenecek.")
        }
    }
}
