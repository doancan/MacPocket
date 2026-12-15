import AppKit
import Combine
import MacPocketCore
import Sparkle
import SwiftUI

/// Sparkle auto-updates. The feed is the latest GitHub release's `appcast.xml`, signed with the project's
/// EdDSA key; checks download only that file and send nothing about the Mac (system profiling is off in
/// Info.plist).
///
/// Scheduled finds and background downloads never open a window: they become the quiet update cue
/// (`UpdatePhase`), and one click restarts into the new version. Checks the person starts, and critical
/// updates, stay with Sparkle's standard window.
@MainActor
final class UpdateService: NSObject, ObservableObject {
    static let shared = UpdateService()

    /// Nil when running outside a signed app bundle (`swift run`), where Sparkle can't install anything.
    private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var status = UpdateStatus()
    /// Installs the downloaded update and relaunches without UI. Sparkle allows calling it again after a
    /// refused quit (2.3+).
    private var installNow: (() -> Void)?
    private var restartFallback: Task<Void, Never>?
    /// The person clicked Restart in the cue, which already said Keep Awake will end; the quit guard skips
    /// asking about it again for this quit only.
    private(set) static var restartingFromCue = false
    private var subscriptions = Set<AnyCancellable>()

    /// A refused quit normally reports itself (`pocketTerminationCancelled`); this covers a refusal that
    /// doesn't, such as an SSH save that fails after the quit was deferred, so the cue never stays on
    /// "Restarting…" for good.
    private static let restartTimeout: Duration = .seconds(30)

    var isAvailable: Bool { controller != nil }
    /// The running version as people see it (`CFBundleShortVersionString`).
    static var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? String(localized: "geliştirme")
    }
    var phase: UpdatePhase { status.phase }

    override init() {
        super.init()
        let bundled = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        guard bundled else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        let updater = controller.updater
        lastCheck = updater.lastUpdateCheckDate
        updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main)
            .sink { [weak self] value in MainActor.assumeIsolated { self?.canCheck = value } }
            .store(in: &subscriptions)
        updater.publisher(for: \.lastUpdateCheckDate).receive(on: RunLoop.main)
            .sink { [weak self] value in MainActor.assumeIsolated { self?.lastCheck = value } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .pocketTerminationCancelled).receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.terminationWasCancelled() } }
            .store(in: &subscriptions)
        // Started after the subscriptions, so the first scheduled check already reaches this delegate.
        controller.startUpdater()
    }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    /// The cue's button: restart into a ready update, or show an available one in Sparkle's window.
    func performCueAction() {
        switch status.phase {
        case .ready: restartToInstall()
        case .available: checkForUpdates()
        case .idle, .installing: break
        }
    }

    /// Quits and relaunches into the downloaded update. Does nothing while an operation that must not be cut
    /// short runs; the cue says why and stays disabled.
    func restartToInstall() {
        guard case .ready = status.phase, let installNow, PocketActivity.blocker == nil else { return }
        send(.restartRequested)
        Self.restartingFromCue = true
        // Set on every attempt: Sparkle reports the relaunch only once per update, and a refused quit clears it.
        WhatsNewModel.markRelaunchedByUpdate()
        installNow()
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
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue; objectWillChange.send() }
    }

    var automaticallyDownloads: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue; objectWillChange.send() }
    }

    private func terminationWasCancelled() {
        Self.restartingFromCue = false
        WhatsNewModel.clearRelaunchMarker()
        restartFallback?.cancel()
        restartFallback = nil
        send(.terminationCancelled)
    }

    private func send(_ event: UpdateEvent) {
        let next = status.applying(event)
        if next != status { status = next }
    }
}

extension UpdateService: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        // Critical updates keep Sparkle's own prompt.
        guard !item.isCriticalUpdate else { return false }
        installNow = immediateInstallHandler
        send(.downloaded(version: item.displayVersionString))
        return true
    }

    /// Fires only when the person chose to install now (the cue, the menu or Sparkle's window), never for an
    /// install on quit, so the relaunched app opens Yenilikler only then.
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

extension UpdateService: @MainActor SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Scheduled finds become the cue instead of a window out of nowhere; critical updates still interrupt.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        update.isCriticalUpdate
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        send(.found(version: update.displayVersionString))
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        send(.attended)
    }

    func standardUserDriverWillFinishUpdateSession() {
        send(.sessionFinished)
    }
}

/// Settings › Genel › Güncellemeler.
struct UpdateSettingsSection: View {
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        Section {
            if updates.isAvailable {
                UpdateStatusRow(status: updates.status, installedVersion: UpdateService.installedVersion,
                                lastCheck: updates.lastCheck, canCheck: updates.canCheck,
                                blocker: PocketActivity.blocker, action: updates.performCueAction,
                                checkNow: updates.checkForUpdates)
                Toggle("Güncellemeleri otomatik denetle", isOn: Binding(get: { updates.automaticallyChecks },
                                                                       set: { updates.automaticallyChecks = $0 }))
                Toggle("Arka planda indir; çıkışta veya tek tıkla kur", isOn: Binding(get: { updates.automaticallyDownloads },
                                                                                       set: { updates.automaticallyDownloads = $0 }))
                    .disabled(!updates.automaticallyChecks)
                Text("Denetim yalnız GitHub’daki son sürümün imzalı listesini indirir; bu Mac hakkında bilgi gönderilmez. Güncellemeler kurulmadan önce imzası doğrulanır.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Otomatik güncelleme yalnız paketlenmiş MacPocket uygulamasında çalışır.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } header: { Text("Güncellemeler") }
    }
}

/// The first row of Settings › Güncellemeler: where the update stands and the one action that fits.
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
                button
            }
        }
        if case .ready = status.phase, let blocker {
            Text(verbatim: blocker.restartHint).font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var button: some View {
        switch status.phase {
        case .ready:
            Button("Yeniden Başlat", action: action).disabled(blocker != nil)
        case .available:
            Button("Göster", action: action)
        case .installing:
            ProgressView().controlSize(.small)
        case .idle:
            Button(status.problem == nil ? "Şimdi Denetle" : "Tekrar Dene", action: checkNow).disabled(!canCheck)
        }
    }

    private var summary: String {
        switch status.phase {
        case .ready(let version): return String(localized: "MacPocket \(version) hazır")
        case .available(let version): return String(localized: "MacPocket \(version) var")
        case .installing: return String(localized: "Yeniden başlatılıyor…")
        case .idle: break
        }
        switch status.problem {
        case .offline: return String(localized: "Denetlenemedi: internet bağlantısı yok")
        case .checkFailed: return String(localized: "Denetlenemedi")
        case .downloadFailed(let version): return String(localized: "\(version) indirilemedi. Daha sonra yeniden denenecek.")
        case .notVerified: return String(localized: "Güncelleme doğrulanamadı ve kurulmadı")
        case .installFailed: return String(localized: "Güncelleme kurulamadı")
        case nil:
            guard let lastCheck else { return String(localized: "Henüz denetlenmedi") }
            return String(localized: "Güncel · \(installedVersion) · \(lastCheck.formatted(.relative(presentation: .named).locale(pocketLocale))) denetlendi")
        }
    }

    private var symbol: String {
        switch (status.phase, status.problem) {
        case (.ready, _), (.available, _), (.installing, _): "arrow.down.circle.fill"
        case (.idle, nil): "checkmark.circle.fill"
        case (.idle, .some): "exclamationmark.triangle.fill"
        }
    }

    private var tone: PocketTone {
        switch (status.phase, status.problem) {
        case (.ready, _), (.available, _), (.installing, _): .accent
        case (.idle, nil): lastCheck == nil ? .neutral : .success
        case (.idle, .some(.notVerified)), (.idle, .some(.installFailed)): .critical
        case (.idle, .some): .warning
        }
    }
}
