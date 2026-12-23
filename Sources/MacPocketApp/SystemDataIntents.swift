import AppIntents
import AppKit
import MacPocketCore
import OSLog

/// Shortcuts actions for Sistem Verisi: read the size of System Data, or free the Safe items that need no
/// password. They run the same scanner and remover as the page; nothing marked Review is ever touched.
struct SystemDataSizeIntent: AppIntent {
    static let title: LocalizedStringResource = "Sistem Verisi Boyutunu Al"
    static let description = IntentDescription("Son taramanın ölçtüğü Sistem Verisi boyutunu ve hemen güvenle boşaltılabilir miktarı verir.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let report = await SystemDataIntentRunner.scan()
        let size = ByteCountFormatter.string(fromByteCount: report.systemDataBytes, countStyle: .file)
        let safe = ByteCountFormatter.string(fromByteCount: report.safeBytes, countStyle: .file)
        return .result(value: Int(report.systemDataBytes),
                       dialog: "Sistem Verisi \(size); bunun \(safe) kadarı güvenle boşaltılabilir.")
    }
}

struct FreeSafeSystemDataIntent: AppIntent {
    static let title: LocalizedStringResource = "Güvenli Sistem Verisini Temizle"
    static let description = IntentDescription("Yalnızca “Güvenli” olan, parola istemeyen ve sahibi uygulaması kapalı kalemleri kaldırır. “İncele” kalemlerine dokunmaz.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let result = await SystemDataIntentRunner.freeSafeItems()
        return .result(value: Int(result.tally.freedBytes), dialog: IntentDialog(stringLiteral: result.dialog))
    }
}

/// The app's one Shortcuts provider: page navigation, connection diagnosis, Sistem Verisi, pausing trackpad gestures,
/// the microphone mute and Keep Awake.
struct SystemDataShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenPocketPageIntent(), phrases: ["\(.applicationName) sayfası aç", "\(.applicationName)’te \(\.$page) aç"],
                    shortTitle: "Sayfa Aç", systemImageName: "macwindow")
        AppShortcut(intent: DiagnoseConnectionIntent(), phrases: ["\(.applicationName) ile bağlantıyı tanıla"],
                    shortTitle: "Bağlantıyı Tanıla", systemImageName: "stethoscope")
        AppShortcut(intent: SystemDataSizeIntent(), phrases: ["\(.applicationName) ile Sistem Verisi boyutunu al"],
                    shortTitle: "Sistem Verisi Boyutu", systemImageName: "scope")
        AppShortcut(intent: FreeSafeSystemDataIntent(), phrases: ["\(.applicationName) ile güvenli Sistem Verisini temizle"],
                    shortTitle: "Güvenlileri Temizle", systemImageName: "trash")
        AppShortcut(intent: PauseTrackpadGesturesIntent(), phrases: ["\(.applicationName) ile trackpad hareketlerini duraklat"],
                    shortTitle: "Trackpad’i Duraklat", systemImageName: "pause.circle")
        AppShortcut(intent: ToggleMicrophoneIntent(), phrases: ["\(.applicationName) ile mikrofonu aç veya kapat"],
                    shortTitle: "Mikrofonu Aç / Kapat", systemImageName: "mic.slash")
        AppShortcut(intent: KeepAwakeIntent(), phrases: ["\(.applicationName) ile Mac’i uyanık tut"],
                    shortTitle: "Uyanık Tut", systemImageName: "cup.and.saucer")
        AppShortcut(intent: StopKeepAwakeIntent(), phrases: ["\(.applicationName) ile uyanık tutmayı durdur"],
                    shortTitle: "Uyanık Tutmayı Durdur", systemImageName: "moon.zzz")
    }
}

enum SystemDataIntentRunner {
    @MainActor static func scan(environment: SystemDataEnvironment = SystemDataViewModel.liveEnvironment,
                                hidden: Set<String>? = nil) async -> SystemDataReport {
        var finished: SystemDataReport?
        func lists() -> (hidden: Set<String>, kept: Set<String>) {
            (hidden ?? SystemDataViewModel.storedHiddenIDs(in: .standard), SystemDataViewModel.keptPaths(in: .standard))
        }
        let (hiddenIDs, kept) = lists()
        for await event in SystemDataScanner(environment: environment).scan(hidden: hiddenIDs, keptPaths: kept) {
            if case .finished(let report) = event { finished = report }
        }
        // A row hidden while the scan ran is not cleaned either.
        let (hiddenNow, keptNow) = lists()
        return finished?.leavingOut(hidden: hiddenNow, keptPaths: keptNow) ?? SystemDataReport(scannedAt: Date(), items: [], totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: false)
    }

    /// What a Shortcut clean did: deleted and moved to the Trash kept apart, every row that stayed, and the
    /// sentence the Shortcut answers with.
    struct CleanResult {
        let tally: SystemDataAutoCleanTally
        let notRemoved: [SystemDataRemovalOutcome]
        let dialog: String
        var removedCount: Int { tally.deletedCount + tally.trashedCount }
    }

    /// Removes the Safe items that need no password and whose apps are closed, like the weekly clean: only from a
    /// complete scan, with every attempt in the history and the page's saved summary brought up to date.
    /// Everything it touches is injectable so tests can run it against a fixture instead of this Mac.
    @MainActor static func freeSafeItems(environment: SystemDataEnvironment = SystemDataViewModel.liveEnvironment,
                                         remover: SystemDataRemover = SystemDataViewModel.liveRemover,
                                         mode: RemovalMode = RemovalModePreference.load(),
                                         runningBundleIDs: Set<String>? = nil,
                                         store: SystemDataHistoryStore = SystemDataHistoryStore(),
                                         remember: Bool = UserDefaults.standard.object(forKey: SystemDataViewModel.rememberChangesKey) as? Bool ?? true,
                                         publish: (SystemDataReport) -> Void = publishSummary) async -> CleanResult {
        let report = await scan(environment: environment)
        return await clean(report, environment: environment, remover: remover, mode: mode, runningBundleIDs: runningBundleIDs,
                           store: store, remember: remember, publish: publish)
    }

    /// The menu bar item and the page read the last scan's summary; after a clean it leaves out what went.
    static func publishSummary(_ report: SystemDataReport) {
        SystemDataSummary(report: report).publish(to: .standard, file: SystemDataSummary.fileURL)
    }

    @MainActor static func clean(_ report: SystemDataReport, environment: SystemDataEnvironment, remover: SystemDataRemover, mode: RemovalMode,
                                 runningBundleIDs: Set<String>?, store: SystemDataHistoryStore, remember: Bool,
                                 publish: (SystemDataReport) -> Void) async -> CleanResult {
        // A partial scan can miss what makes a row unsafe; the automatic cleans refuse it too.
        guard report.complete else {
            return CleanResult(tally: SystemDataAutoCleanTally(), notRemoved: [],
                               dialog: String(localized: "Tarama tamamlanamadı; hiçbir şey silinmedi. Biraz sonra yeniden dene."))
        }
        let running = runningBundleIDs ?? Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let items = SystemDataAutoClean.eligible(report.items, runningBundleIDs: running, home: environment.home,
                                                 temporaryDirectory: environment.temporaryDirectory)
        let outcomes = await SystemDataAutoClean.removeUnattended(items, remover: remover, mode: mode)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if remember, !outcomes.isEmpty {
            let now = Date()
            let records = outcomes.compactMap { outcome in byID[outcome.itemID].map { SystemDataDeletionRecord(outcome: outcome, item: $0, date: now, mode: mode) } }
            do {
                _ = try await store.update { history in records.forEach { history.recordDeletion($0) } }
            } catch {
                logger.error("Could not save the removal history: \(error.localizedDescription, privacy: .public)")
            }
        }
        let removed = Set(outcomes.filter(\.succeeded).map(\.itemID))
        let remaining = SystemDataReport(scannedAt: report.scannedAt, items: report.items.filter { !removed.contains($0.id) },
                                         totalBytes: report.totalBytes, freeBytes: report.freeBytes, purgeableBytes: report.purgeableBytes,
                                         complete: report.complete, unreadablePlaces: report.unreadablePlaces)
        publish(remaining)
        let tally = SystemDataAutoCleanTally(removed: outcomes, items: byID, mode: mode)
        let notRemoved = outcomes.filter { !$0.succeeded }
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        let done = SystemDataAutoCleanMessage.weekly(tally, size: size)
            ?? (notRemoved.isEmpty ? String(localized: "Kaldırılacak güvenli öğe yok.") : String(localized: "Hiçbir güvenli öğe kaldırılmadı."))
        let dialog = [done, SystemDataViewModel.problemSummary(notRemoved)].compactMap { $0 }.joined(separator: " ")
        return CleanResult(tally: tally, notRemoved: notRemoved, dialog: dialog)
    }

    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "SystemDataIntents")
}
