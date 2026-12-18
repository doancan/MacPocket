import AppKit
import SwiftUI
import Foundation
import MacPocketCore
import UserNotifications

/// Keeps moved developer tools pointing at the right place while MacPocket runs: at the developer disk while it
/// is mounted, back at their old locations while it is away (ADR 0014). Without a record it observes nothing.
@MainActor @Observable
final class DeveloperStorageService {
    static let shared = DeveloperStorageService()

    /// While a setting waits for its tool to quit, the check repeats this often (`xcodebuild` is no app and
    /// sends no quit notification).
    static let waitingRetry: Duration = .seconds(60)
    static let notificationIdentifier = "MacPocket.developerStorage.unplugged"

    let engine: DeveloperStorageEngine
    private(set) var record: DeveloperStorageRecord?
    private(set) var status: DeveloperStorageStatus = .notInUse
    private(set) var waiting: [DeveloperStorageTool: [String]] = [:]
    private(set) var failures: [DeveloperStorageTool: String] = [:]
    private(set) var recordError: String?

    @ObservationIgnored private var stopDiskObservation: (@MainActor () -> Void)?
    @ObservationIgnored private var quitObserver: NSObjectProtocol?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private let mountedVolumes: @Sendable () -> [SystemDataExternalVolumes.Volume]
    @ObservationIgnored private let measureWriteSpeed: @Sendable (String) -> Double?
    /// Write speed measurements by volume UUID, finished or in flight. The 256 MB test runs once per drive while
    /// MacPocket runs (ADR 0014), however often the page is opened; only a measurement that could not write is tried
    /// again.
    @ObservationIgnored private var writeSpeeds: [String: Task<Double?, Never>] = [:]

    init(engine: DeveloperStorageEngine = DeveloperStorageEngine(),
         mountedVolumes: @escaping @Sendable () -> [SystemDataExternalVolumes.Volume] = { SystemDataExternalVolumes.mounted(detailed: true) },
         measureWriteSpeed: @escaping @Sendable (String) -> Double? = { DeveloperStorageMeasurements.writeSpeed(of: $0) }) {
        self.engine = engine
        self.mountedVolumes = mountedVolumes
        self.measureWriteSpeed = measureWriteSpeed
    }

    /// The volume's sequential write speed in bytes per second, measured the first time it is asked for and
    /// remembered by UUID. A caller that stops waiting does not stop the measurement: the next caller gets its result.
    func writeSpeed(ofVolume uuid: String, mountPath: String) async -> Double? {
        let measurement: Task<Double?, Never>
        if let known = writeSpeeds[uuid] {
            measurement = known
        } else {
            let measure = measureWriteSpeed
            measurement = Task.detached(priority: .utility) { measure(mountPath) }
            writeSpeeds[uuid] = measurement
        }
        let value = await measurement.value
        if value == nil, writeSpeeds[uuid] == measurement { writeSpeeds[uuid] = nil }
        return value
    }


    /// Called at launch and after every change made on the page.
    func start() {
        refresh()
    }

    /// Follows the volume once and starts or stops observing depending on whether anything is recorded.
    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { await reconcile() }
    }

    /// Returns once the refresh started last has finished.
    func waitForRefresh() async { await refreshTask?.value }

    private func reconcile() async {
        let volumes = await Task.detached(priority: .utility) { [mountedVolumes] in mountedVolumes() }.value
        let outcome = await engine.reconcile(mounted: volumes)
        guard !Task.isCancelled else { return }
        do {
            record = try await engine.record()
            recordError = nil
        } catch {
            record = nil
            recordError = error.localizedDescription
        }
        waiting = outcome.waiting
        failures = outcome.failed
        status = DeveloperStorageStatus(record: record, mountedUUIDs: Set(volumes.compactMap(\.uuid)), waiting: waiting.count,
                                        recordUnreadable: recordError != nil)
        if !outcome.fellBack.isEmpty, case .away(let name, _) = status { await notifyUnplugged(volumeName: name) }
        if !outcome.reapplied.isEmpty, case .connected = status { withdrawUnplugged() }
        updateObservation()
    }

    private func updateObservation() {
        let inUse = record.map { !$0.isEmpty } ?? false
        if inUse, stopDiskObservation == nil {
            // The observer's first callback covers the current state, so a change missed at launch is caught.
            stopDiskObservation = DiskChangeObservation.observe { [weak self] in self?.refresh() }
            quitObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                                             object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.waiting.isEmpty else { return }
                    self.refresh()
                }
            }
        } else if !inUse {
            stopDiskObservation?()
            stopDiskObservation = nil
            if let quitObserver { NSWorkspace.shared.notificationCenter.removeObserver(quitObserver) }
            quitObserver = nil
        }
        retryTask?.cancel()
        retryTask = nil
        guard !waiting.isEmpty else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.waitingRetry)
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    // MARK: Notification

    /// Once per unplug: the identifier is fixed, so a second fallback replaces the first notice.
    private func notifyUnplugged(volumeName: String) async {
        guard PocketAlertNotifier.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications().contains { $0.request.identifier == Self.notificationIdentifier }
        guard !delivered else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Geliştirici diski çıkarıldı")
        content.body = String(localized: "“\(volumeName)” takılı değil; build'ler ve önbellekler takılana kadar dahili diske gidiyor.")
        try? await center.add(UNNotificationRequest(identifier: Self.notificationIdentifier, content: content, trigger: nil))
    }

    private func withdrawUnplugged() {
        guard PocketAlertNotifier.isAvailable else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notificationIdentifier])
    }
}

/// The menu bar panel's warning while the developer disk is away or the record of what was moved is unreadable.
struct DeveloperStoragePanelRow: View {
    var service: DeveloperStorageService
    let open: () -> Void

    var body: some View {
        if let message {
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "externaldrive.badge.xmark").font(.title3).foregroundStyle(PocketTone.warning.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: message.title).font(.callout.weight(.semibold))
                    Text(verbatim: message.detail)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: PocketSpacing.s)
                Button("Göster", action: open).buttonStyle(.pocketSecondary).controlSize(.small)
            }
            .padding(.horizontal, PocketSpacing.m)
            .padding(.vertical, PocketSpacing.s)
            .background {
                let shape = RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)
                shape.fill(PocketTone.warning.color.opacity(0.10))
                    .overlay { shape.strokeBorder(PocketTone.warning.color.opacity(0.25), lineWidth: 0.5) }
            }
        }
    }

    private var message: (title: String, detail: String)? {
        switch service.status {
        case .away(let name, _):
            (String(localized: "Geliştirici diski takılı değil"), String(localized: "“\(name)” takılana kadar build'ler dahili diske gidiyor."))
        case .recordUnreadable:
            (String(localized: "Taşıma kaydı okunamadı"), String(localized: "Araçlar diske göre takip edilmiyor; Depolama Yeri’nde ayrıntıya bak."))
        case .notInUse, .connected: nil
        }
    }
}
