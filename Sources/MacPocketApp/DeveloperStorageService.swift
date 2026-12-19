import AppKit
import MacPocketUI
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
    /// The move, undo or deletion that runs now. It belongs to the service, not to the page, so leaving the page
    /// neither loses it nor lets a second one start.
    private(set) var operation: Operation?
    /// What the last operation did, until the person dismisses it or starts another.
    private(set) var lastResult: OperationResult?
    /// How much of the copy under way has reached the drive, while a move copies data.
    private(set) var copyProgress: CopyProgress?
    /// The person stopped the move; it ends once the copy under way is discarded.
    private(set) var isStopping = false

    struct CopyProgress: Equatable {
        let tool: DeveloperStorageTool
        var copiedBytes: Int64
        let totalBytes: Int64
        var fraction: Double { totalBytes > 0 ? min(1, Double(copiedBytes) / Double(totalBytes)) : 0 }
    }

    /// How often the copy's progress is read: the drive's free space, which costs one call however large the copy.
    static let progressInterval: Duration = .seconds(2)

    enum Operation: Equatable {
        case moving(DeveloperStorageTool?)
        case undoing
        case deleting(DeveloperStorageTool)
        case trashingDriveFolder(DeveloperStorageTool)
    }

    struct OperationResult: Equatable {
        let events: [DeveloperStorageEvent]
        /// Said when every tool succeeded.
        let success: String
        /// The history file that could not be written, if any.
        let historyError: String?
    }
    /// The person closed the Overview's low-disk suggestion; it stays closed until MacPocket starts again.
    var lowDiskSuggestionDismissed = false

    @ObservationIgnored private var stopDiskObservation: (@MainActor () -> Void)?
    @ObservationIgnored private var quitObserver: NSObjectProtocol?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var operationTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private let freeSpace: DeveloperStorageEngine.FreeSpaceReader
    @ObservationIgnored private let mountedVolumes: @Sendable () -> [SystemDataExternalVolumes.Volume]
    @ObservationIgnored private let measureWriteSpeed: @Sendable (String) -> Double?
    /// Write speed measurements by volume UUID, finished or in flight. The 256 MB test runs once per drive while
    /// MacPocket runs (ADR 0014), however often the page is opened; only a measurement that could not write is tried
    /// again.
    @ObservationIgnored private var writeSpeeds: [String: Task<Double?, Never>] = [:]

    init(engine: DeveloperStorageEngine = DeveloperStorageEngine(),
         mountedVolumes: @escaping @Sendable () -> [SystemDataExternalVolumes.Volume] = { SystemDataExternalVolumes.mounted(detailed: true) },
         measureWriteSpeed: @escaping @Sendable (String) -> Double? = { DeveloperStorageMeasurements.writeSpeed(of: $0) },
         freeSpace: @escaping DeveloperStorageEngine.FreeSpaceReader = DeveloperStorageEngine.liveFreeSpace) {
        self.engine = engine
        self.freeSpace = freeSpace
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

    // MARK: Operations

    /// Starts moving the plan's tools; false while another operation runs.
    @discardableResult
    func startMove(_ plan: DeveloperStorageMovePlan, to volume: SystemDataExternalVolumes.Volume) -> Bool {
        run(.moving(nil), success: String(localized: "Seçili araçlar taşındı. Eski kopyalar sen silene kadar yerinde duruyor.")) { engine, service in
            await engine.move(plan, to: volume) { tool in
                // Progress may arrive after the move ended; it must not bring the busy state back.
                Task { @MainActor in
                    guard let service, case .moving? = service.operation else { return }
                    service.operation = .moving(tool)
                    service.followCopy(of: plan.items.first { $0.tool == tool }, on: volume)
                }
            }
        }
    }

    /// Stops the running move: ditto is stopped and its partial copy removed, no setting changes, and the tools
    /// not reached yet are skipped. A switch already under way finishes, so record and setting agree.
    func stopMove() {
        guard case .moving? = operation, !isStopping else { return }
        isStopping = true
        progressTask?.cancel()
        copyProgress = nil
        operationTask?.cancel()
    }

    /// Reads the drive's free space every few seconds while `item` is copied; what it lost since the copy began is
    /// the part written. An estimate: anything else writing to the drive counts too, so it is capped at the size.
    private func followCopy(of item: DeveloperStorageMoveItem?, on volume: SystemDataExternalVolumes.Volume) {
        progressTask?.cancel()
        copyProgress = nil
        guard !isStopping, let item, item.mode == .copy, item.bytes > 0 else { return }
        let path = volume.url.path, freeSpace = freeSpace
        let read: @Sendable () async -> Int64? = { await Task.detached(priority: .utility) { try? freeSpace(path) }.value }
        progressTask = Task { [weak self] in
            guard let start = await read() else { return }
            self?.copyProgress = CopyProgress(tool: item.tool, copiedBytes: 0, totalBytes: item.bytes)
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.progressInterval)
                guard !Task.isCancelled, let now = await read(), !Task.isCancelled else { return }
                self?.copyProgress?.copiedBytes = min(item.bytes, max(0, start - now))
            }
        }
    }

    /// Points the tools back at their old locations; data whose old copy is gone and that the tool cannot rebuild
    /// is copied back first.
    @discardableResult
    func startUndo(_ tools: [DeveloperStorageTool], mounted volumes: [SystemDataExternalVolumes.Volume]) -> Bool {
        run(.undoing, success: String(localized: "Eski konumlar geri yüklendi. Harici diskteki veriler silinmedi.")) { engine, _ in
            await engine.undo(tools, copyBack: true, mounted: volumes)
        }
    }

    @discardableResult
    func startDeletingOldCopy(of tool: DeveloperStorageTool, mounted volumes: [SystemDataExternalVolumes.Volume]) -> Bool {
        run(.deleting(tool), success: String(localized: "Eski kopya silindi.")) { engine, _ in
            do {
                try await engine.deleteOldCopy(of: tool, mounted: volumes)
                return [DeveloperStorageEvent(date: Date(), tool: tool, action: .removeOldCopy, outcome: .done)]
            } catch {
                return [DeveloperStorageEvent(date: Date(), tool: tool, action: .removeOldCopy, outcome: .failed(error.localizedDescription))]
            }
        }
    }

    /// Moves the folder an undo or a stopped move left on the drive to the Trash, so the tool can be moved again.
    @discardableResult
    func startTrashingDriveFolder(of tool: DeveloperStorageTool, on volume: SystemDataExternalVolumes.Volume) -> Bool {
        run(.trashingDriveFolder(tool), success: String(localized: "Diskteki eski klasör Çöp Sepeti’ne taşındı; araç yeniden taşınabilir.")) { engine, _ in
            do {
                try await engine.trashDriveFolder(of: tool, on: volume)
                return []
            } catch {
                return [DeveloperStorageEvent(date: Date(), tool: tool, action: .removeOldCopy, outcome: .failed(error.localizedDescription))]
            }
        }
    }

    /// Returns once the running operation, and the refresh after it, have finished.
    func waitForOperation() async { await operationTask?.value }

    func dismissResult() { lastResult = nil }

    /// Runs one operation at a time and holds quitting meanwhile. The result is kept before the record is read
    /// again, so the page that shows the new state also shows what happened.
    private func run(_ operation: Operation, success: String,
                     _ body: @escaping @MainActor (DeveloperStorageEngine, DeveloperStorageService?) async -> [DeveloperStorageEvent]) -> Bool {
        guard self.operation == nil else { return false }
        self.operation = operation
        lastResult = nil
        PocketOperationState.shared.begin(.developerStorageMove)
        let engine = engine
        operationTask = Task { [weak self] in
            defer { PocketOperationState.shared.end(.developerStorageMove) }
            let events = await body(engine, self)
            let historyError = await engine.historyError
            guard let self else { return }
            progressTask?.cancel()
            copyProgress = nil
            lastResult = OperationResult(events: events, success: success, historyError: historyError)
            refresh()
            await waitForRefresh()
            self.operation = nil
            isStopping = false
        }
        return true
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

/// The Overview's suggestion while the startup disk is low: developer data can live on an external drive. It
/// only opens Storage Location, where nothing moves until the person confirms a move.
struct DeveloperStorageSuggestionCard: View {
    var service: DeveloperStorageService
    /// Read in this view's own body so the page around it does not redraw on every sample.
    var model: PocketModel
    let open: () -> Void

    var body: some View {
        if !service.lowDiskSuggestionDismissed, let startup = model.system?.startupVolume,
           DeveloperStorageSuggestion.applies(startupAvailableBytes: startup.availableBytes, startupTotalBytes: startup.totalBytes,
                                              status: service.status) {
            HStack(spacing: PocketSpacing.m) {
                PocketIconTile(symbol: "externaldrive.badge.plus", tint: .orange, size: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: String(localized: "Başlangıç diskinde \(pocketDiskBytes(startup.availableBytes)) boş kaldı")).font(.headline)
                    Text("Xcode DerivedData, arşivler ve model önbellekleri harici bir diske taşınabilir. Depolama Yeri en büyüklerini ve takılı diskleri gösterir; sen onaylamadan hiçbir şey taşınmaz.")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: PocketSpacing.m)
                Button("Depolama Yeri’ni Aç", action: open).buttonStyle(.pocketPrimary)
                Button {
                    service.lowDiskSuggestionDismissed = true
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Kapat")
                .accessibilityLabel(Text("Öneriyi kapat"))
            }
            .pocketCard(padding: PocketSpacing.m)
        }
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
