import MacPocketBenchmark
import AppKit
import Combine
import MacPocketCore
import Observation
import SwiftUI
import UserNotifications

/// One stress-test second as the page shows it: the workloads' rates plus the sensors at that moment.
struct StressLiveSample: Identifiable, Equatable {
    var id: Double { workload.elapsed }
    let workload: StressSample
    let hottestCelsius: Double?
    let fanRPM: Double?
    let powerWatts: Double?
    let thermalState: String?
}

/// Owns benchmark and stress runs for the Performans Testi page. Long-lived (not a view's state), so a run
/// keeps going and stays visible when the person switches pages or closes the window.
@MainActor
@Observable
final class BenchmarkModel {
    static var shared: BenchmarkModel {
        if let created { return created }
        let model = BenchmarkModel()
        created = model
        return model
    }
    /// Nil until something uses the model; stopping the benchmark module must not create it only to empty it.
    private(set) static var created: BenchmarkModel?

    enum Section: String, CaseIterable, Hashable, Sendable { case benchmark, stress, history }

    enum TestStatus: Equatable {
        case waiting
        case running(since: Date)
        case done(BenchmarkMeasurement)
        case skipped
    }

    // MARK: Settings (remembered)

    var section = Section.benchmark
    var selectedCategories: Set<BenchmarkCategory> {
        didSet { defaults.set(selectedCategories.map(\.rawValue).sorted(), forKey: Keys.categories) }
    }
    /// Volumes the disk test measures, by mount point; the first selected in list order is the scored one.
    var diskVolumePaths: Set<String> { didSet { defaults.set(diskVolumePaths.sorted(), forKey: Keys.volumes) } }
    var diskFileSize: Int64 { didSet { defaults.set(diskFileSize, forKey: Keys.fileSize) } }
    var stressPlan: StressTestPlan {
        didSet {
            savingStressPlan = true
            defer { savingStressPlan = false }
            defaults.set(stressPlan.cpu, forKey: Keys.stressCPU)
            defaults.set(stressPlan.gpu, forKey: Keys.stressGPU)
            defaults.set(stressPlan.memory, forKey: Keys.stressMemory)
            defaults.set(stressPlan.durationSeconds, forKey: Keys.stressDuration)
            defaults.set(stressPlan.memoryBytes, forKey: Keys.stressMemoryBytes)
        }
    }

    // MARK: Benchmark state

    private(set) var volumes: [DiskBenchmarkVolume] = []
    private(set) var isRunning = false { didSet { reportBusy() } }
    private(set) var isStopping = false
    private(set) var runStartedAt: Date?
    private(set) var plannedTests: [BenchmarkTestID] = []
    private(set) var testStatus: [BenchmarkTestID: TestStatus] = [:]
    private(set) var categoryErrors: [BenchmarkCategory: String] = [:]
    private(set) var diskPreparation: Double?
    /// "Macintosh EXT (2/2)" while several disks are measured one after another.
    private(set) var currentDisk: String?
    /// The test that started last; the run card keeps showing it through the short gaps between tests.
    private(set) var lastStartedTest: BenchmarkTestID?
    /// When the current disk's test began, until its file starts being written: a long wait usually means
    /// macOS is showing its removable-volume permission prompt.
    private(set) var diskAwaitingSince: Date?
    private(set) var runError: String?
    /// The last run was stopped by the person; nothing was saved.
    private(set) var runWasStopped = false
    private(set) var history: [BenchmarkResult] = []
    /// The last history read or write that failed, said for what it was.
    private(set) var historyProblem: HistoryProblem?
    /// An unreadable history file moved aside at the last load; the page says where it went.
    private(set) var recoveredHistoryBackup: URL?
    /// True while the history is first read, so the page doesn't call it empty meanwhile.
    private(set) var isLoadingHistory = false
    /// The result the Benchmark section shows; nil shows the newest.
    var displayedResultID: BenchmarkResult.ID?
    /// The result the shown one is compared with; nil compares with the run before it.
    var baselineID: BenchmarkResult.ID?

    // MARK: Stress state

    private(set) var stressRunning = false { didSet { reportBusy() } }
    private(set) var stressStopping = false
    private(set) var stressStartedAt: Date?
    private(set) var stressSamples: [StressLiveSample] = []
    private(set) var stressSummary: StressSummary?
    /// The plan of the run in progress or last finished, for labelling its results.
    private(set) var stressRunPlan: StressTestPlan?

    @ObservationIgnored private var benchmarkStop: BenchmarkStop?
    @ObservationIgnored private var stressStop: BenchmarkStop?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var settingsObservers: [AnyCancellable] = []
    @ObservationIgnored private var savingStressPlan = false
    @ObservationIgnored private let store: BenchmarkHistoryStore
    @ObservationIgnored private let stressStore: StressHistoryStore
    /// The last stress runs, newest first; read with the benchmark history.
    private(set) var stressHistory: [StressRecord] = []
    /// Why the stress history could not be read or saved, if it could not.
    private(set) var stressHistoryProblem: String?
    @ObservationIgnored private var historyLoaded = false

    private enum Keys {
        static let categories = "MacPocket.benchmark.categories"
        static let volumes = "MacPocket.benchmark.diskVolumes"
        static let fileSize = "MacPocket.benchmark.diskFileSize"
        static let stressCPU = "MacPocket.stress.cpu"
        static let stressGPU = "MacPocket.stress.gpu"
        static let stressMemory = "MacPocket.stress.memory"
        static let stressDuration = "MacPocket.stress.duration"
        static let stressMemoryBytes = "MacPocket.stress.memoryBytes"
        static let stress = [stressCPU, stressGPU, stressMemory, stressDuration, stressMemoryBytes]
    }

    /// The app uses `shared`; render tests make their own over a copy of a history file.
    init(store: BenchmarkHistoryStore = BenchmarkHistoryStore(), stressStore: StressHistoryStore = StressHistoryStore(),
         defaults: UserDefaults = .standard) {
        self.store = store
        self.stressStore = stressStore
        self.defaults = defaults
        selectedCategories = Self.storedCategories(in: defaults)
        diskVolumePaths = Self.storedVolumes(in: defaults)
        diskFileSize = Self.storedFileSize(in: defaults)
        stressPlan = Self.storedStressPlan(in: defaults)
        // Follows Settings › Import and Reset, so the next change does not save the older choices over them.
        settingsObservers = [
            DefaultsKeyObserver.shared.follow([Keys.categories], in: defaults, into: self, \.selectedCategories, load: Self.storedCategories(in:)),
            DefaultsKeyObserver.shared.follow([Keys.volumes], in: defaults, into: self, \.diskVolumePaths, load: Self.storedVolumes(in:)),
            DefaultsKeyObserver.shared.follow([Keys.fileSize], in: defaults, into: self, \.diskFileSize, load: Self.storedFileSize(in:)),
            DefaultsKeyObserver.shared.observe(Keys.stress, in: defaults) { [weak self] in self?.reloadStressPlan() },
        ]
    }

    private static func storedCategories(in defaults: UserDefaults) -> Set<BenchmarkCategory> {
        let stored = (defaults.stringArray(forKey: Keys.categories) ?? []).compactMap(BenchmarkCategory.init(rawValue:))
        return stored.isEmpty ? Set(BenchmarkCategory.allCases) : Set(stored)
    }

    private static func storedVolumes(in defaults: UserDefaults) -> Set<String> {
        Set(defaults.stringArray(forKey: Keys.volumes) ?? ["/"])
    }

    private static func storedFileSize(in defaults: UserDefaults) -> Int64 {
        let size = Int64(defaults.integer(forKey: Keys.fileSize))
        return DiskBenchmark.fileSizeChoices.contains(size) ? size : DiskBenchmark.defaultFileSize
    }

    private static func storedStressPlan(in defaults: UserDefaults) -> StressTestPlan {
        StressTestPlan(cpu: defaults.object(forKey: Keys.stressCPU) as? Bool ?? true,
                       gpu: defaults.bool(forKey: Keys.stressGPU),
                       memory: defaults.bool(forKey: Keys.stressMemory),
                       durationSeconds: defaults.object(forKey: Keys.stressDuration) as? Double ?? 5 * 60,
                       memoryBytes: defaults.object(forKey: Keys.stressMemoryBytes) as? Int ?? StressTestPlan.defaultMemoryBytes())
    }

    /// The plan is stored under several keys; while they are written one by one the stored plan is half old.
    private func reloadStressPlan() {
        guard !savingStressPlan else { return }
        let stored = Self.storedStressPlan(in: defaults)
        if stressPlan != stored { stressPlan = stored }
    }

    // MARK: Derived

    @ObservationIgnored private lazy var device = BenchmarkDevice.current()
    @ObservationIgnored private var liveID = UUID()
    /// The run's drives in order, and the finished ones' measurements: the test rows show only the drive in
    /// progress, the live result keeps them all.
    @ObservationIgnored private var liveDiskTargets: [BenchmarkDiskTarget] = []
    private var liveDiskIndex = 0
    private var finishedLiveDisks: [BenchmarkDiskRun] = []

    /// What the run in progress has measured so far, shaped as a result so the page shows it as it comes —
    /// from the start, so the previous run is never shown as if it were this one.
    var liveResult: BenchmarkResult? {
        guard isRunning else { return nil }
        let measured = plannedTests.compactMap { test -> BenchmarkMeasurement? in
            if case let .done(measurement) = testStatus[test] { return measurement }
            return nil
        }
        var disks = finishedLiveDisks
        let currentDisk = measured.filter { $0.test.category == .disk }
        if !currentDisk.isEmpty, liveDiskTargets.indices.contains(liveDiskIndex) {
            disks.append(BenchmarkDiskRun(target: liveDiskTargets[liveDiskIndex], measurements: currentDisk))
        }
        return BenchmarkResult(id: liveID, date: runStartedAt ?? Date(), suiteVersion: BenchmarkSuite.version, device: device,
                               conditions: BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal",
                                                               lowPowerMode: false, powerSource: .unknown),
                               measurements: measured.filter { $0.test.category != .disk } + (disks.first?.measurements ?? []),
                               diskTarget: disks.first?.target,
                               additionalDisks: disks.count > 1 ? Array(disks.dropFirst()) : nil, durationSeconds: 0)
    }

    var isBusy: Bool { isRunning || stressRunning }
    @ObservationIgnored private var reportedBusy = false

    /// Busy state goes to `PocketOperationState`, so the menus and the quit check read it without creating
    /// this model.
    private func reportBusy() {
        guard isBusy != reportedBusy else { return }
        reportedBusy = isBusy
        if isBusy { PocketOperationState.shared.begin(.benchmark) } else { PocketOperationState.shared.end(.benchmark) }
    }

    var displayedResult: BenchmarkResult? {
        if let displayedResultID, let match = history.first(where: { $0.id == displayedResultID }) { return match }
        return history.first
    }

    /// The comparison for the shown result: the chosen baseline, or else the previous run on the same Mac.
    var baseline: BenchmarkResult? {
        guard let shown = displayedResult else { return nil }
        if let baselineID, baselineID != shown.id, let match = history.first(where: { $0.id == baselineID }) { return match }
        guard let index = history.firstIndex(where: { $0.id == shown.id }) else { return nil }
        return history.dropFirst(index + 1).first { $0.device.chip == shown.device.chip && $0.suiteVersion == shown.suiteVersion }
    }

    /// The volumes a run measures, in list order (startup disk first). The saved choice is never changed for an
    /// unplugged drive: the startup disk stands in only while no chosen drive is attached.
    var selectedVolumes: [DiskBenchmarkVolume] { DiskBenchmarkVolume.measured(chosen: diskVolumePaths, in: volumes) }

    var estimatedSeconds: Double {
        selectedCategories.reduce(0) { total, category in
            total + BenchmarkPlan.estimatedSeconds(category) * Double(category == .disk ? max(1, selectedVolumes.count) : 1)
        }
    }

    var canStart: Bool {
        !isBusy && !selectedCategories.isEmpty && (!selectedCategories.contains(.disk) || !selectedVolumes.isEmpty)
    }

    /// Tests finished so far and in total, counting each disk's tests once per selected disk.
    private(set) var completedTestCount = 0
    private(set) var totalTestCount = 0

    // MARK: Loading

    func appear() {
        refreshVolumes()
        Task { await loadHistoryIfNeeded() }
    }

    /// Reads the history once; a failed read is tried again on the next visit.
    func loadHistoryIfNeeded() async {
        guard !historyLoaded, !isLoadingHistory else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        do {
            history = try await store.results()
            historyLoaded = true
            if historyProblem?.operation == .load { historyProblem = nil }
        } catch {
            historyProblem = HistoryProblem(operation: .load, detail: error.localizedDescription)
        }
        if let backup = await store.takeRecoveredBackup() { recoveredHistoryBackup = backup }
        do {
            stressHistory = try await stressStore.records()
            stressHistoryProblem = nil
        } catch {
            stressHistoryProblem = String(localized: "Stres testi geçmişi okunamadı: \(error.localizedDescription)")
        }
        if let backup = await stressStore.takeRecoveredBackup() {
            stressHistoryProblem = String(localized: "Stres testi geçmişi okunamadı; yeni bir geçmiş başlatıldı. Eski dosya şuraya taşındı: \(backup.path)")
        }
    }

    func dismissRecoveredHistoryNotice() { recoveredHistoryBackup = nil }

    /// With the benchmark module: lets go of the loaded history and the last stress run's samples. Only called while
    /// nothing runs (the module refuses to stop during a run); the next visit loads the history again.
    func releaseForModuleStop() {
        guard !isBusy else { return }
        history = []
        historyLoaded = false
        historyProblem = nil
        stressHistory = []
        stressHistoryProblem = nil
        stressSamples = []
        stressSummary = nil
        stressRunPlan = nil
        testStatus = [:]
        plannedTests = []
        volumes = []
        displayedResultID = nil
        baselineID = nil
    }

    func refreshVolumes() {
        Task {
            let found = await Task.detached(priority: .utility) { DiskBenchmarkVolume.available() }.value
            volumes = found
        }
    }

    // MARK: Benchmark

    func startBenchmark(monitoring: PocketModel) {
        guard canStart else { return }
        var plan = BenchmarkPlan(categories: selectedCategories)
        if selectedCategories.contains(.disk) {
            let disks = selectedVolumes.map { DiskBenchmark(volume: $0, fileSizeBytes: diskFileSize) }
            plan.disk = disks.first
            plan.additionalDisks = Array(disks.dropFirst())
        }
        plannedTests = BenchmarkTestID.allCases.filter { selectedCategories.contains($0.category) }
        completedTestCount = 0
        totalTestCount = plannedTests.count + plannedTests.filter { $0.category == .disk }.count * max(0, plan.disks.count - 1)
        testStatus = Dictionary(uniqueKeysWithValues: plannedTests.map { ($0, TestStatus.waiting) })
        categoryErrors = [:]
        runError = nil
        runWasStopped = false
        liveDiskTargets = plan.disks.map { disk in
            BenchmarkDiskTarget(volumeName: disk.volume.name, volumePath: disk.volume.path, fileSizeBytes: disk.fileSizeBytes,
                                connection: disk.volume.connection)
        }
        liveDiskIndex = 0
        finishedLiveDisks = []
        diskPreparation = nil
        currentDisk = nil
        lastStartedTest = nil
        isRunning = true
        isStopping = false
        runStartedAt = Date()
        liveID = UUID()
        // MacPocket's own sampling would compete with the measurement; it resumes as it was afterwards.
        let wasPaused = monitoring.paused
        monitoring.paused = true
        monitoring.suppressResourceAlerts = true
        let stop = BenchmarkStop()
        benchmarkStop = stop
        let (events, continuation) = AsyncStream.makeStream(of: BenchmarkProgressEvent.self)
        let consumer = Task { for await event in events { apply(event) } }
        Task {
            var outcome: Result<BenchmarkResult, Error>
            do {
                outcome = .success(try await BenchmarkSuite.run(plan, stop: stop) { continuation.yield($0) })
            } catch {
                outcome = .failure(error)
            }
            // Every progress event is applied before the run counts as finished.
            continuation.finish()
            await consumer.value
            monitoring.paused = wasPaused
            monitoring.suppressResourceAlerts = stressRunning
            switch outcome {
            case let .success(result):
                await record(result)
                let notice = BenchmarkFormat.completionNotice(for: result)
                Self.notifyIfInBackground(title: notice.title, body: notice.body, id: "benchmark")
            case .failure(BenchmarkError.cancelled): runError = nil; runWasStopped = true
            case let .failure(error): runError = error.localizedDescription
            }
            finishRun()
        }
    }

    private func record(_ result: BenchmarkResult) async {
        do {
            history = try await store.add(result)
            historyProblem = nil
        } catch {
            history.insert(result, at: 0)
            historyProblem = HistoryProblem(operation: .save, detail: error.localizedDescription)
        }
        displayedResultID = nil
        baselineID = nil
    }

    /// Hides "Test durduruldu" once the person has read it; the next run clears it anyway.
    func dismissStoppedNotice() { runWasStopped = false }

    func stopBenchmark() {
        guard isRunning else { return }
        isStopping = true
        benchmarkStop?.request()
    }

    private func apply(_ event: BenchmarkProgressEvent) {
        switch event {
        case let .started(test):
            testStatus[test] = .running(since: Date())
            lastStartedTest = test
            if test.category == .disk { diskPreparation = nil }
        case let .finished(measurement):
            testStatus[measurement.test] = .done(measurement)
            completedTestCount += 1
        case let .failed(category, message):
            if category == .disk { diskAwaitingSince = nil }
            categoryErrors[category] = [categoryErrors[category], message].compactMap { $0 }.joined(separator: "\n")
            for test in plannedTests where test.category == category {
                if case .done = testStatus[test] { continue }
                testStatus[test] = .skipped
            }
        case let .preparing(_, fraction):
            diskPreparation = fraction < 1 ? fraction : nil
            diskAwaitingSince = nil
        case let .diskStarted(name, index, count):
            currentDisk = count > 1 ? "\(name) (\(index + 1)/\(count))" : name
            diskAwaitingSince = Date()
            if index > 0 {
                let previous = plannedTests.compactMap { test -> BenchmarkMeasurement? in
                    if case let .done(measurement) = testStatus[test], test.category == .disk { return measurement }
                    return nil
                }
                if !previous.isEmpty, liveDiskTargets.indices.contains(liveDiskIndex) {
                    finishedLiveDisks.append(BenchmarkDiskRun(target: liveDiskTargets[liveDiskIndex], measurements: previous))
                }
                for test in plannedTests where test.category == .disk { testStatus[test] = .waiting }
            }
            liveDiskIndex = index
        }
    }

    private func finishRun() {
        isRunning = false
        isStopping = false
        benchmarkStop = nil
        diskPreparation = nil
        diskAwaitingSince = nil
        for (test, status) in testStatus {
            if case .done = status { continue }
            if case .skipped = status { continue }
            testStatus[test] = .skipped
        }
    }

    // MARK: Stress

    func startStress(monitoring: PocketModel) {
        guard !isBusy, stressPlan.hasWorkload else { return }
        stressSamples = []
        stressSummary = nil
        stressRunning = true
        stressStopping = false
        stressStartedAt = Date()
        stressRunPlan = stressPlan
        monitoring.suppressResourceAlerts = true
        let plan = stressPlan, stop = BenchmarkStop()
        stressStop = stop
        let (samples, continuation) = AsyncStream.makeStream(of: StressSample.self)
        let consumer = Task {
            for await sample in samples {
                // While monitoring is paused the snapshot is frozen; its sensors would draw flat lines and a
                // peak that never changed.
                let system = monitoring.liveSystem()
                stressSamples.append(StressLiveSample(workload: sample,
                                                      hottestCelsius: system?.temperatures.flatMap(TemperatureSummary.hottest)?.celsius,
                                                      fanRPM: system?.fans?.map(\.rpm).max(),
                                                      powerWatts: system?.systemPowerWatts,
                                                      thermalState: system?.thermalState))
            }
        }
        Task {
            let summary = await StressTestRunner().run(plan, stop: stop) { continuation.yield($0) }
            continuation.finish()
            await consumer.value
            stressSummary = summary
            await remember(summary, plan: plan)
            if summary.reason != .stoppedByUser {
                Self.notifyIfInBackground(title: String(localized: "Stres testi bitti"),
                                          body: BenchmarkFormat.stressNotice(summary, plan: plan), id: "stress")
            }
            stressStop = nil
            stressRunning = false
            stressStopping = false
            monitoring.suppressResourceAlerts = isRunning
        }
    }

    func stopStress() {
        guard stressRunning else { return }
        stressStopping = true
        stressStop?.request()
    }

    // MARK: History

    func remove(_ result: BenchmarkResult) {
        Task {
            do { history = try await store.remove(result.id) } catch {
                historyProblem = HistoryProblem(operation: .remove, detail: error.localizedDescription)
            }
            if displayedResultID == result.id { displayedResultID = nil }
            if baselineID == result.id { baselineID = nil }
        }
    }

    func clearHistory() {
        Task {
            do {
                try await store.clear()
                history = []
                displayedResultID = nil
                baselineID = nil
            } catch {
                historyProblem = HistoryProblem(operation: .clear, detail: error.localizedDescription)
            }
        }
    }

    func show(_ result: BenchmarkResult) {
        displayedResultID = result.id
        section = .benchmark
    }

    /// Keeps a finished run's figures (not its samples) so they outlive the page and the app.
    private func remember(_ summary: StressSummary, plan: StressTestPlan) async {
        let peak = stressSamples.compactMap(\.hottestCelsius).max()
        let record = StressRecord(date: stressStartedAt ?? Date(), summary: summary, plan: plan, peakCelsius: peak)
        do {
            stressHistory = try await stressStore.add(record)
            stressHistoryProblem = nil
        } catch {
            stressHistory.insert(record, at: 0)
            stressHistoryProblem = String(localized: "Stres testi sonucu kaydedilemedi: \(error.localizedDescription)")
        }
    }

    // MARK: Notifying

    /// A run can take minutes; when the person has moved to another app, a notification says it ended. In the
    /// foreground the page itself shows it. Sent only when notifications are already allowed.
    private static func notifyIfInBackground(title: String, body: String, id: String) {
        guard !NSApp.isActive, PocketAlertNotifier.isAvailable else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "MacPocket.benchmark." + id, content: content, trigger: nil))
        }
    }

    // MARK: Quitting

    /// Called when the app quits during a run. The quit guard waits until `.benchmark` is no longer reported busy:
    /// the workloads have unwound and the disk test has removed its file.
    func stopAll() {
        stopBenchmark()
        stopStress()
    }
}

/// A failed read or write of the benchmark history.
struct HistoryProblem: Equatable {
    enum Operation { case load, save, remove, clear }
    let operation: Operation
    let detail: String

    var summary: String {
        switch operation {
        case .load: String(localized: "Geçmiş okunamadı")
        case .save: String(localized: "Geçmiş kaydedilemedi")
        case .remove: String(localized: "Sonuç silinemedi")
        case .clear: String(localized: "Geçmiş temizlenemedi")
        }
    }
}
