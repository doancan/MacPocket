import AppKit
import Combine
import MacPocketCore
import MacPocketUI
import OSLog
import Sparkle
import SwiftUI

/// Sparkle updates with MacPocket's own update UI (ADR 0030). The feed is the latest GitHub release's
/// `appcast.xml`, signed with the project's EdDSA key; checks download only that file and send nothing about
/// the Mac (system profiling is off in Info.plist).
///
/// A scheduled check only shows the quiet update cue (`UpdatePhase.available`). Nothing is downloaded before
/// the person asks: Update (the cue, the app menu or Settings) fetches the feed again, so it always installs the
/// newest release, downloads it with its progress in the cue and relaunches into it. Sparkle's own windows are
/// never shown; Sparkle still verifies every download's signature before installing it.
@MainActor
final class UpdateService: NSObject, ObservableObject {
    static let shared = UpdateService()

    /// Nil when running outside a signed app bundle (`swift run`), where Sparkle can't install anything.
    private(set) var updater: SPUUpdater?
    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var status = UpdateStatus()

    /// What the person asked of the check that runs now; a scheduled check asks nothing.
    enum Request {
        /// Check for Updates: report what was found, offer the update.
        case check
        /// Update: install the newest release without asking again.
        case install
    }

    var request: Request?
    /// Sparkle's answer block for a verified update waiting to restart, held while something must not be cut
    /// short; Restart sends it.
    var pendingRestart: ((SPUUserUpdateChoice) -> Void)?
    /// Given by Sparkle once it asked MacPocket to quit; asks again after a refused quit.
    var retryTermination: (() -> Void)?
    var expectedDownloadLength: UInt64 = 0
    var receivedDownloadLength: UInt64 = 0
    private var restartFallback: Task<Void, Never>?
    /// The cue started this update: the person asked for the restart there.
    private var startedFromCue = false
    /// The restart was started from the cue, so the quit guard does not ask about Keep Awake for this quit only
    /// (it resumes after the restart when "Resume after restart" is on). Other ways in (the menu, Settings, the
    /// alert) still ask.
    private(set) static var restartingFromCue = false
    private var subscriptions = Set<AnyCancellable>()
    static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "Updates")

    /// A refused quit normally reports itself (`pocketTerminationCancelled`); this covers a refusal that
    /// doesn't, such as an SSH save that fails after the quit was deferred, so the cue never stays on
    /// "Restarting…" for good.
    private static let restartTimeout: Duration = .seconds(30)

    var isAvailable: Bool { updater != nil }
    /// The running version as people see it (`CFBundleShortVersionString`).
    static var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? String(localized: "geliştirme")
    }
    var phase: UpdatePhase { status.phase }

    override init() {
        super.init()
        let bundled = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        guard bundled else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        self.updater = updater
        updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main)
            .sink { [weak self] value in MainActor.assumeIsolated { self?.canCheck = value } }
            .store(in: &subscriptions)
        updater.publisher(for: \.lastUpdateCheckDate).receive(on: RunLoop.main)
            .sink { [weak self] value in MainActor.assumeIsolated { self?.lastCheck = value } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .pocketTerminationCancelled).receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.terminationWasCancelled() } }
            .store(in: &subscriptions)
        #if DEBUG
        UpdateRuntimeAudit.attach(to: self)
        #endif
        // Started after the subscriptions, so the first scheduled check already reaches this driver.
        do {
            try updater.start()
        } catch {
            Self.logger.error("Sparkle did not start: \(error.localizedDescription, privacy: .public)")
            self.updater = nil
            return
        }
        // Earlier versions downloaded updates in the background and installed them on quit. That staged update
        // was what every later check resumed, so a newer release was never found; nothing is staged any more.
        updater.automaticallyDownloadsUpdates = false
    }

    /// Check for Updates: the feed is read again, whatever was found before.
    func checkForUpdates() {
        start(.check)
    }

    /// Update: reads the feed again and installs the newest release it lists.
    @discardableResult
    func installUpdate() -> Bool {
        start(.install)
    }

    /// False when no check can start now (one is running, or an update is on its way); the buttons are disabled
    /// then too.
    @discardableResult
    func start(_ request: Request) -> Bool {
        guard let updater, updater.canCheckForUpdates, !status.phase.isUnderway else { return false }
        self.request = request
        send(.checkStarted)
        updater.checkForUpdates()
        return true
    }

    /// The cue's button: Update for an available release, Restart for one waiting on a running operation.
    func performCueAction() {
        switch status.phase {
        case .available:
            if installUpdate() { startedFromCue = true }
        case .ready:
            startedFromCue = true
            restartToInstall()
        case .idle, .downloading, .preparing, .installing: break
        }
    }

    /// Restarts into the verified update. Does nothing while an operation that must not be cut short runs; the
    /// cue says why and stays disabled.
    func restartToInstall() {
        guard case .ready = status.phase, PocketActivity.blocker == nil else { return }
        if let retryTermination {
            beginRestart()
            retryTermination()
        } else if let pendingRestart {
            self.pendingRestart = nil
            beginRestart()
            pendingRestart(.install)
        }
    }

    /// Marks the coming quit as the person's restart into the update, then watches for a refused quit.
    func beginRestart() {
        send(.restartRequested)
        Self.restartingFromCue = startedFromCue
        // Set on every attempt: Sparkle reports the relaunch only once per update, and a refused quit clears it.
        WhatsNewModel.markRelaunchedByUpdate()
        restartFallback?.cancel()
        restartFallback = Task { [weak self] in
            try? await Task.sleep(for: Self.restartTimeout)
            // A quit confirmation still open is the person deciding, not a lost refusal.
            while !Task.isCancelled, NSApp.modalWindow != nil {
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            self?.terminationWasCancelled()
        }
    }

    var automaticallyChecks: Bool {
        get { updater?.automaticallyChecksForUpdates ?? false }
        set { updater?.automaticallyChecksForUpdates = newValue; objectWillChange.send() }
    }

    private func terminationWasCancelled() {
        guard case .installing = status.phase else { return }
        endRestart()
        send(.terminationCancelled)
    }

    /// Sparkle ended the update session without relaunching (an error, or the person cancelled the administrator
    /// prompt during the install). Nothing is left to restart into: the update goes back to available, and the
    /// next quit is an ordinary one.
    func sessionEnded() {
        switch status.phase {
        case .ready, .installing: endRestart()
        case .idle, .available, .downloading, .preparing: break
        }
        startedFromCue = false
        send(.sessionFinished)
    }

    private func endRestart() {
        Self.restartingFromCue = false
        WhatsNewModel.clearRelaunchMarker()
        restartFallback?.cancel()
        restartFallback = nil
    }

    func send(_ event: UpdateEvent) {
        let next = status.applying(event)
        if next != status { status = next }
    }
}

extension UpdateService: SPUUpdaterDelegate {
    /// Fires when the person chose to install, so the relaunched app opens Yenilikler.
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        WhatsNewModel.markRelaunchedByUpdate()
        send(.relaunching)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        send(.checked)
    }

    /// Pinned with its version: the abort and end-of-cycle callbacks that follow repeat the error without it.
    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
        send(.failed(.downloadFailed(version: item.displayVersionString)))
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        send(.aborted(UpdateProblem(error: error, version: status.phase.version)))
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        send(.cycleFinished(error.flatMap { UpdateProblem(error: $0, version: status.phase.version) }))
    }
}

/// Settings › Genel › Güncellemeler.
struct UpdateSettingsSection: View {
    @ObservedObject private var updates = UpdateService.shared
    static let automaticChecksItem = SettingsSearchItem("general.updates", section: "Güncellemeler", title: "Güncellemeleri otomatik denetle",
                                                        keywords: "update upgrade sparkle sürüm version yükselt")

    var body: some View {
        Section {
            if updates.isAvailable {
                UpdateStatusRow(status: updates.status, installedVersion: UpdateService.installedVersion,
                                lastCheck: updates.lastCheck, canCheck: updates.canCheck,
                                blocker: PocketActivity.blocker, action: updates.performCueAction,
                                checkNow: updates.checkForUpdates)
                Toggle(Self.automaticChecksItem.title, isOn: Binding(get: { updates.automaticallyChecks },
                                                                    set: { updates.automaticallyChecks = $0 }))
                    .settingsSearchAnchor(Self.automaticChecksItem)
                Text("Denetim yalnız GitHub’daki son sürümün imzalı listesini indirir; bu Mac hakkında bilgi gönderilmez. Güncelle her zaman en yeni sürümü kurar ve kurmadan önce imzasını doğrular.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Otomatik güncelleme yalnız paketlenmiş MacPocket uygulamasında çalışır.")
                    .font(.callout).foregroundStyle(.secondary)
                    .settingsSearchAnchor(Self.automaticChecksItem)
            }
        } header: { Text(Self.automaticChecksItem.section) }
    }
}

/// The first row of Settings › Güncellemeler: where the update stands, Check Now whenever a check can start,
/// and the update's own action next to it.
struct UpdateStatusRow: View {
    let status: UpdateStatus
    let installedVersion: String
    let lastCheck: Date?
    let canCheck: Bool
    let blocker: BusyActivity?
    let action: () -> Void
    let checkNow: () -> Void

    var body: some View {
        LabeledContent("Durum") {
            HStack(spacing: PocketSpacing.s) {
                Label { Text(verbatim: summary) } icon: { Image(systemName: symbol).foregroundStyle(tone.color) }
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.trailing)
                buttons
            }
        }
        if case .ready = status.phase, let blocker {
            Text(verbatim: blocker.restartHint).font(.callout).foregroundStyle(.secondary)
        }
        switch status.phase {
        case .available(let version), .ready(let version):
            Link("Bu sürümde neler var", destination: PocketLinks.changelog(version: version))
        case .idle, .downloading, .preparing, .installing:
            EmptyView()
        }
    }

    @ViewBuilder private var buttons: some View {
        if status.checking || status.phase.isUnderway {
            ProgressView().controlSize(.small).accessibilityLabel(status.checking ? "Denetleniyor" : "Güncelleniyor")
        } else {
            switch status.phase {
            case .available:
                Button(status.problem == nil ? "Güncellemeleri Denetle" : "Yeniden Dene", action: checkNow).disabled(!canCheck)
                Button("Güncelle", action: action).buttonStyle(.borderedProminent).disabled(!canCheck)
            case .ready:
                // The verified update waits only for the restart; a new check can't start until it is installed.
                Button("Yeniden Başlat", action: action).buttonStyle(.borderedProminent).disabled(blocker != nil)
            case .idle, .downloading, .preparing, .installing:
                Button(status.problem == nil ? "Güncellemeleri Denetle" : "Yeniden Dene", action: checkNow).disabled(!canCheck)
            }
        }
    }

    private var summary: String {
        if status.checking { return String(localized: "Denetleniyor…") }
        switch status.phase {
        case .downloading(let version, let progress):
            guard let progress else { return String(localized: "MacPocket \(version) indiriliyor…") }
            return String(localized: "MacPocket \(version) indiriliyor · \(progress.formatted(.percent.precision(.fractionLength(0)).locale(pocketLocale)))")
        case .preparing(let version): return String(localized: "MacPocket \(version) hazırlanıyor…")
        case .ready(let version): return String(localized: "MacPocket \(version) hazır")
        case .installing: return String(localized: "Yeniden başlatılıyor…")
        case .idle, .available: break
        }
        switch status.problem {
        case .offline: return String(localized: "Denetlenemedi: internet bağlantısı yok")
        case .checkFailed: return String(localized: "Denetlenemedi")
        case .downloadFailed(let version): return String(localized: "MacPocket \(version) indirilemedi")
        case .notVerified: return String(localized: "Güncelleme doğrulanamadı ve kurulmadı")
        case .installFailed: return String(localized: "Güncelleme kurulamadı")
        case nil: break
        }
        if case .available(let version) = status.phase { return String(localized: "MacPocket \(version) var") }
        guard let lastCheck else { return String(localized: "Henüz denetlenmedi") }
        return String(localized: "Güncel · \(installedVersion) · \(lastCheck.formatted(.relative(presentation: .named).locale(pocketLocale))) denetlendi")
    }

    private var symbol: String {
        if status.checking { return "arrow.clockwise.circle.fill" }
        return switch (status.phase, status.problem) {
        case (.idle, nil): "checkmark.circle.fill"
        case (.idle, .some), (.available, .some): "exclamationmark.triangle.fill"
        default: "arrow.down.circle.fill"
        }
    }

    private var tone: PocketTone {
        if status.checking { return .neutral }
        return switch (status.phase, status.problem) {
        case (.idle, nil): lastCheck == nil ? .neutral : .success
        case (.idle, .some(.notVerified)), (.idle, .some(.installFailed)),
             (.available, .some(.notVerified)), (.available, .some(.installFailed)): .critical
        case (.idle, .some), (.available, .some): .warning
        default: .accent
        }
    }
}
