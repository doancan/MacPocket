import Foundation
@_exported import MacPocketShared

/// Everything the scanner needs from the outside world, so tests can use a temporary home and canned tool
/// output.
public struct SystemDataEnvironment: Sendable {
    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String]) async -> String?

    public var home: URL
    /// Where absolute catalog locations (`/Library/Caches`, `/opt`) are looked up. Tests and audits point it
    /// at a fixture so they can never measure or remove anything on the real system.
    public var systemRoot: URL
    public var temporaryDirectory: URL
    /// Folders searched for `docker` and `ollama`; a GUI app inherits no shell PATH.
    public var toolSearchPaths: [String]
    /// Plugged-in drives whose top-level project folders are searched, when `includeExternalProjects` is on.
    public var externalVolumes: @Sendable () -> [URL]
    public var includeExternalProjects: Bool
    /// Runs a tool and returns its standard output, or nil when it is missing, fails or times out.
    public var run: CommandRunner
    public var now: @Sendable () -> Date
    /// Display name of the installed app owning a bundle identifier, nil when no such app is installed.
    public var installedAppName: @Sendable (String) -> String?
    public var capacity: @Sendable () -> VolumeCapacity?
    /// Apps open at scan time; a cache folder whose app is open gets that app as its busy owner.
    public var runningApplications: @Sendable () -> [RunningApplicationInfo]
    /// `lstat` flags of a path, nil when unreadable. Tests inject flags a non-root user cannot set.
    var fileFlags: SystemDataProtection.FlagReader = SystemDataProtection.lstatFlags
    /// Names of the processes working inside a folder (their current directory is in it). Tests inject a fixed
    /// answer; the live one reads every process the user may inspect.
    public var processesInside: @Sendable (String) -> [String] = { BuildActivity.listedTools(under: $0, toolNames: nil) ?? ["?"] }
    /// Read-only git for the project checks; it refuses repositories whose config can start a program.
    public var git: any GitRunning = SafeGit()
    /// APFS drives whose Trash and project build folders are looked at, when `includeExternalCleanup` is on.
    public var cleanupVolumes: @Sendable () -> [URL] = SystemDataExternalVolumes.cleanupVolumeURLs
    public var includeExternalCleanup = false
    /// The most the project search and its checks may take of the scan's own budget.
    public var projectSearchBudget: TimeInterval = SystemDataScanner.projectSearchBudget
    /// Old copies of tools moved to the developer disk; Geliştirici › Depolama Yeri removes them, so their rows
    /// are shown, not offered (ADR 0016). The app reads them from the Storage Location records.
    public var keptOldCopies: @Sendable () -> [String] = { [] }
    /// The drive a path is on; each row records it so a saved report never removes from another drive.
    public var volumeID: SystemDataVolumeIdentity.Reader = SystemDataVolumeIdentity.live

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                systemRoot: URL = URL(fileURLWithPath: "/"),
                temporaryDirectory: URL = FileManager.default.temporaryDirectory,
                toolSearchPaths: [String]? = nil,
                externalVolumes: @escaping @Sendable () -> [URL] = SystemDataExternalVolumes.eligibleVolumeURLs,
                includeExternalProjects: Bool = false,
                run: @escaping CommandRunner = SystemDataEnvironment.liveRunner,
                now: @escaping @Sendable () -> Date = { Date() },
                installedAppName: @escaping @Sendable (String) -> String? = { _ in nil },
                capacity: @escaping @Sendable () -> VolumeCapacity? = { try? VolumeCapacity.read() },
                runningApplications: @escaping @Sendable () -> [RunningApplicationInfo] = { [] }) {
        self.home = home
        self.systemRoot = systemRoot
        self.temporaryDirectory = temporaryDirectory
        self.toolSearchPaths = toolSearchPaths ?? SystemDataCatalog.defaultToolSearchPaths(home: home)
        self.externalVolumes = externalVolumes
        self.includeExternalProjects = includeExternalProjects
        self.run = run
        self.now = now
        self.installedAppName = installedAppName
        self.capacity = capacity
        self.runningApplications = runningApplications
    }

    public static let liveRunner: CommandRunner = { executable, arguments in
        guard FileManager.default.isExecutableFile(atPath: executable),
              let result = try? await BoundedProcess.run(executable, arguments, timeout: 25), result.status == 0 else { return nil }
        return result.output
    }
}

/// Counts the places a scan could not read, from any of the concurrent measurements.
final class ScanCompleteness: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func note(_ measurement: StorageMeasurement) { if measurement.inaccessibleCount > 0 { lock.withLock { count += measurement.inaccessibleCount } } }
    var unreadable: Int { lock.withLock { count } }
}

/// A live reading of how far the scan is, sent a few times a second.
public struct SystemDataScanProgress: Sendable, Equatable {
    /// 1-based position of the current phase among `phaseCount`.
    public let phaseIndex: Int
    public let phaseCount: Int
    public let visitedEntries: Int
    public let measuredBytes: Int64
    public let currentName: String

    /// 0…1, by phase: a scan has no honest per-file percentage because nothing knows how many files are
    /// ahead.
    public var fraction: Double { min(1, max(0, (Double(phaseIndex) - 0.5) / Double(max(1, phaseCount)))) }
}

final class ScanPhaseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var index = 0
    func advance() -> Int { lock.withLock { index += 1; return index } }
    var current: Int { lock.withLock { index } }
}

public enum SystemDataScanEvent: Sendable {
    case progress(SystemDataScanProgress)
    case phase(String)
    case item(SystemDataItem)
    case finished(SystemDataReport)
}

/// Measures System Data. Fixed locations come from the catalog; simulators, snapshots, Docker, Ollama, iOS
/// backups, project build folders and unexplained large folders are discovered. A tool that is not installed
/// simply contributes nothing. Nothing is deleted here.
public actor SystemDataScanner {
    private let environment: SystemDataEnvironment
    private let maximumDuration: TimeInterval
    private var control: StorageScanControl?

    public init(environment: SystemDataEnvironment = SystemDataEnvironment(), maximumDuration: TimeInterval = 150) {
        self.environment = environment
        self.maximumDuration = maximumDuration
    }

    /// The phases a scan announces with `.phase`, for "Aşama 2/5".
    static let phaseCount = 5

    public func cancel() { control?.cancel() }

    /// Streams each item as soon as it is measured, then the finished report.
    /// - Parameters:
    ///   - hidden: ids of rows the person hid.
    ///   - keptPaths: paths the person asked to keep; a row that is, holds or sits inside one is left out.
    public nonisolated func scan(hidden: Set<String> = [], keptPaths: Set<String> = []) -> AsyncStream<SystemDataScanEvent> {
        AsyncStream { continuation in
            let task = Task { [self] in
                let report = await run(hidden: hidden, keptPaths: keptPaths) { continuation.yield($0) }
                continuation.yield(.finished(report))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel(); Task { await self.cancel() } }
        }
    }

    private func run(hidden: Set<String>, keptPaths: Set<String>,
                     emit: @Sendable @escaping (SystemDataScanEvent) -> Void) async -> SystemDataReport {
        let control = StorageScanControl(maximumDuration: maximumDuration, maximumEntries: 12_000_000)
        self.control = control
        let links = HardLinkRegistry()
        let completeness = ScanCompleteness()
        let env = environment
        let collector = Collector(hidden: hidden, keptPaths: keptPaths, keptOldCopies: env.keptOldCopies(), volumeID: env.volumeID, emit: emit)
        let phases = ScanPhaseBox()
        func enter(_ text: String) { _ = phases.advance(); emit(.phase(text)) }
        let ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let reading = control.snapshot
                emit(.progress(SystemDataScanProgress(phaseIndex: max(1, phases.current), phaseCount: Self.phaseCount, visitedEntries: reading.visitedEntries,
                                                      measuredBytes: reading.measuredBytes, currentName: reading.currentName)))
            }
        }
        defer { ticker.cancel() }

        enter(String(localized: "Bilinen konumlar ölçülüyor…"))
        let catalog = SystemDataCatalog.probes()
        // The user logs row is added once the Homebrew row is known, which may count part of it.
        var userLogs: UserLogsMeasurement?
        await withTaskGroup(of: UserLogsMeasurement?.self) { group in
            var iterator = catalog.makeIterator()
            var running = 0
            func addNext() {
                guard let probe = iterator.next() else { return }
                running += 1
                group.addTask {
                    if probe.id == SystemDataCatalog.userLogsID {
                        return await Self.measureUserLogs(probe, env: env, control: control, links: links, completeness: completeness)
                    }
                    await collector.add(await Self.measure(probe, env: env, control: control, links: links, completeness: completeness))
                    return nil
                }
            }
            for _ in 0..<4 { addNext() }
            while let measured = await group.next() {
                running -= 1
                if let measured { userLogs = measured }
                if !Task.isCancelled { addNext() }
            }
        }
        let catalogPaths = Self.explainedLocations(home: env.home, systemRoot: env.systemRoot)
        for item in await Self.appCacheItems(env: env, control: control, links: links, completeness: completeness, catalogPaths: catalogPaths) {
            await collector.add(item)
        }

        enter(String(localized: "Geçici dosyalar, simülatörler ve anlık görüntüler…"))
        for item in await Self.temporaryItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.downloadItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.snapshotItems(env: env) { await collector.add(item) }
        for item in await Self.simulatorItems(env: env, control: control, links: links) { await collector.add(item) }

        enter(String(localized: "Docker, yapay zekâ modelleri ve yedekler…"))
        for item in await Self.huggingFaceItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.dockerItems(env: env, control: control) { await collector.add(item) }
        for item in await Self.ollamaItems(env: env) { await collector.add(item) }
        for item in await Self.backupItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }

        enter(String(localized: "Proje derleme klasörleri aranıyor…"))
        for item in await Self.derivedDataItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.compilationCacheItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.previewItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.deviceSupportItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.archiveItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.jetBrainsItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.inactiveXcodeItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.finalCutItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        for item in await Self.projectItems(env: env, control: control, links: links, completeness: completeness, searchBudget: env.projectSearchBudget) { await collector.add(item) }
        for item in await Self.externalVolumeItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }
        let toolchain = await Self.toolchainScan(env: env, control: control, links: links, completeness: completeness)
        for item in toolchain.items { await collector.add(item) }
        let homebrewShown = await collector.items.contains { $0.id == "pkg.homebrew" }
        await collector.add(userLogs?.item(homebrewCountsLogs: toolchain.homebrewCountsLogs && homebrewShown))
        for item in await Self.goItems(env: env, control: control, links: links, completeness: completeness) { await collector.add(item) }

        enter(String(localized: "Açıklanamayan büyük klasörler aranıyor…"))
        let covered = await collector.coveredPaths + catalogPaths
        for item in await Self.catchAllItems(env: env, control: control, links: links, covered: Set(covered), completeness: completeness) { await collector.add(item) }

        return await report(collector: collector, control: control, completeness: completeness)
    }

    private func report(collector: Collector, control: StorageScanControl, completeness: ScanCompleteness) async -> SystemDataReport {
        let items = await collector.items.sorted { $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.id < $1.id }
        let capacity = environment.capacity()
        return SystemDataReport(scannedAt: environment.now(), items: items, totalBytes: capacity?.totalBytes ?? 0,
                                freeBytes: capacity?.availableBytes ?? 0, purgeableBytes: capacity?.purgeableBytes ?? 0,
                                complete: !control.limitReached && !control.isCancelled, unreadablePlaces: completeness.unreadable)
    }

    /// Collects items from concurrent probes, drops hidden and duplicate ones and forwards each to the
    /// stream.
    private actor Collector {
        private let hidden: Set<String>
        private let keptPaths: Set<String>
        private let keptOldCopies: [String]
        private let volumeID: SystemDataVolumeIdentity.Reader
        private let emit: @Sendable (SystemDataScanEvent) -> Void
        private(set) var items: [SystemDataItem] = []
        private var ids = Set<String>()
        /// Paths of rows the person hid: still explained, so a folder holding them is not offered whole.
        private var hiddenPaths: [String] = []
        init(hidden: Set<String>, keptPaths: Set<String>, keptOldCopies: [String], volumeID: @escaping SystemDataVolumeIdentity.Reader,
             emit: @escaping @Sendable (SystemDataScanEvent) -> Void) {
            self.hidden = hidden
            self.keptPaths = keptPaths
            self.keptOldCopies = keptOldCopies
            self.volumeID = volumeID
            self.emit = emit
        }
        var coveredPaths: [String] { items.flatMap(\.paths) + hiddenPaths }
        func add(_ item: SystemDataItem?) {
            guard let item = item.map({ SystemDataDeveloperManaged.shownOnly($0, keptOldCopies: keptOldCopies) }) else { return }
            if SystemDataScanner.isHidden(item, in: hidden) || SystemDataScanner.touches(item, keptPaths) { hiddenPaths += item.paths; return }
            guard ids.insert(item.id).inserted else { return }
            let tied = item.onVolumes(volumeID)
            items.append(tied)
            emit(.item(tied))
        }
    }

    /// `explainedLocations` on this Mac.
    public static let liveExplainedLocations: @Sendable () -> [String] = {
        explainedLocations(home: FileManager.default.homeDirectoryForCurrentUser, systemRoot: URL(fileURLWithPath: "/"))
    }

    /// The folders the catalog and the rules that name no folder of their own explain, as they exist now: the
    /// unexplained-folder scan skips them, and a saved row offering one whole is no longer offered.
    public static func explainedLocations(home: URL, systemRoot: URL) -> [String] {
        (SystemDataCatalog.probes().flatMap(\.locations) + SystemDataToolchainRules.dynamicRowLocations)
            .flatMap { SystemDataCatalog.resolve([$0], home: home, systemRoot: systemRoot) }
    }

    /// An unexplained-folder row, from a report saved by an older version, offering whole a folder a scan now
    /// explains (or one inside or around it): a scan no longer offers it, so neither may the saved row.
    static func offersExplainedFolder(_ item: SystemDataItem, explained: Set<String>) -> Bool {
        offersUnexplainedFolder(item) && touches(item, explained)
    }

    /// A row offering a folder whole because no other row explained it when it was scanned.
    static func offersUnexplainedFolder(_ item: SystemDataItem) -> Bool { item.isRemovable && item.id.hasPrefix("other.") }

    /// A folder hidden while it was an `other.<path>` row stays hidden after a newer version lists it as its
    /// own kind of row (an app cache, for one). Only a row of that one folder: a hidden folder does not hide a
    /// row that also covers others.
    static func isHidden(_ item: SystemDataItem, in hidden: Set<String>) -> Bool {
        if isHidden(item.id, in: hidden) { return true }
        guard item.paths.count == 1, let path = item.paths.first else { return false }
        return hidden.contains("other." + path)
    }

    /// Hugging Face and DerivedData were one row each before they were split per repository and per
    /// project; hiding the old row keeps hiding the rows it became.
    static func isHidden(_ id: String, in hidden: Set<String>) -> Bool {
        if hidden.contains(id) { return true }
        if id == SystemDataDerivedData.remainderID, hidden.contains(SystemDataDerivedData.legacyID) { return true }
        if SystemDataToolchainRules.isHidden(id, in: hidden) { return true }
        // The compilation cache was part of the shared DerivedData row; device support and archives were one row each.
        if id == "xcode.compilationCache", hidden.contains(SystemDataDerivedData.remainderID) || hidden.contains(SystemDataDerivedData.legacyID) { return true }
        return ["ai.huggingface", SystemDataDerivedData.legacyID, "xcode.deviceSupport", "xcode.archives"]
            .contains { id.hasPrefix($0 + ".") && hidden.contains($0) }
    }

    /// True when removing the item would reach a kept path: the item is it, holds it or sits inside it.
    static func touches(_ item: SystemDataItem, _ keptPaths: Set<String>) -> Bool {
        guard !keptPaths.isEmpty else { return false }
        return item.paths.contains { path in
            keptPaths.contains { kept in kept == path || kept.hasPrefix(path + "/") || path.hasPrefix(kept + "/") }
        }
    }

    // MARK: Fixed locations

    static func measure(_ probe: SystemDataProbe, env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                        completeness: ScanCompleteness) async -> SystemDataItem? {
        let paths = SystemDataCatalog.resolve(probe.locations, home: env.home, systemRoot: env.systemRoot)
        return await measure(probe, paths: paths, control: control, links: links, completeness: completeness, flags: env.fileFlags, now: env.now())
    }

    /// Measures already-resolved folders as one item described by `probe`.
    static func measure(_ probe: SystemDataProbe, paths: [String], control: StorageScanControl, links: HardLinkRegistry,
                        completeness: ScanCompleteness,
                        flags: @escaping SystemDataProtection.FlagReader,
                        projectPath: String? = nil, now: Date = Date()) async -> SystemDataItem? {
        guard !paths.isEmpty else { return nil }
        control.setCurrent(probe.title)
        // Protected children cannot be removed, so they are not part of what the row offers to free.
        let skipProtected = probe.action.removesChildren
        let measured = await StorageWork.run(control) {
            paths.map { path in
                var excluded = skipProtected ? SystemDataProtection.protectedChildren(of: path, flags: flags) : []
                if case .removeContentsKeepingNested(let name) = probe.action {
                    excluded.formUnion(SystemDataRemover.keptNestedEntries(of: path, name: name))
                    excluded.formUnion(SystemDataRemover.recentEntries(of: path, now: now))
                }
                return DirectorySizer.measure(path, control: control, links: links, excluding: excluded)
            }
        }
        var total = StorageMeasurement()
        for measurement in measured { total.add(measurement); completeness.note(measurement) }
        guard total.allocatedBytes > 0 else { return nil }
        return SystemDataItem(id: probe.id, group: probe.group, title: probe.title, detail: probe.detail, safety: probe.safety,
                              regeneration: probe.regeneration, paths: paths, sizeBytes: total.allocatedBytes,
                              lastActivity: total.newestModification > 0 ? Date(timeIntervalSince1970: Double(total.newestModification)) : nil,
                              action: probe.action, warning: probe.warning, busyBundleIDs: probe.busyBundleIDs, projectPath: projectPath)
    }

    // MARK: Temporary files

    static let temporaryAgeDays = 3

    static func temporaryItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                               completeness: ScanCompleteness) async -> [SystemDataItem] {
        guard let path = existingCanonicalPath(env.temporaryDirectory) else { return [] }
        let cutoff = env.now().addingTimeInterval(-Double(temporaryAgeDays) * 86_400)
        let measurement = await StorageWork.run(control) { measureChildren(of: path, olderThan: cutoff, control: control, links: links, excluding: TemporaryFolderRules.isLeftAlone) }
        completeness.note(measurement)
        guard measurement.allocatedBytes > 0 else { return [] }
        return [SystemDataItem(id: "temp.user", group: .temporary, title: String(localized: "Geçici dosyalar"),
                               detail: String(localized: "Kullanıcı geçici klasöründe \(Self.temporaryAgeDays) günden uzun süredir dokunulmamış dosyalar."),
                               safety: .safe, regeneration: .rebuildsLocally, paths: [path], sizeBytes: measurement.allocatedBytes,
                               lastActivity: measurement.newestModification > 0 ? Date(timeIntervalSince1970: Double(measurement.newestModification)) : nil,
                               action: .removeContentsOlderThan(days: Self.temporaryAgeDays))]
    }

    /// Sum of direct children whose newest change is older than `cutoff`, leaving out the children the removal
    /// leaves (`isLeftAlone` gets the child's path).
    static func measureChildren(of path: String, olderThan cutoff: Date, control: StorageScanControl, links: HardLinkRegistry,
                                excluding isLeftAlone: (String) -> Bool = { _ in false }) -> StorageMeasurement {
        var total = StorageMeasurement()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return total }
        for name in names {
            let child = path + "/" + name
            var info = stat()
            guard lstat(child, &info) == 0 else { continue }
            let measurement = measureEntry(child, info: info, control: control, links: links)
            let newest = max(measurement.newestModification, Int64(info.st_mtimespec.tv_sec))
            if Double(newest) < cutoff.timeIntervalSince1970, !isLeftAlone(child) { total.add(measurement) }
        }
        return total
    }

    /// A folder is walked; anything else counts its own blocks.
    static func measureEntry(_ path: String, info: stat, control: StorageScanControl, links: HardLinkRegistry) -> StorageMeasurement {
        if (info.st_mode & S_IFMT) == S_IFDIR { return DirectorySizer.measure(path, control: control, links: links) }
        var single = StorageMeasurement()
        single.allocatedBytes = info.allocatedByteCount
        single.logicalBytes = max(0, info.st_size)
        single.newestModification = Int64(info.st_mtimespec.tv_sec)
        return single
    }

    // MARK: Time Machine snapshots

    static func snapshotItems(env: SystemDataEnvironment) async -> [SystemDataItem] {
        guard let output = await env.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]) else { return [] }
        return SystemDataParsers.localSnapshotDates(output).map { stamp in
            SystemDataItem(id: "snapshot.\(stamp)", group: .snapshots,
                           title: SystemDataParsers.snapshotDate(stamp).map { String(localized: "Anlık görüntü: \($0.dayAndTime(date: .abbreviated, time: .shortened))") }
                               ?? String(localized: "Yerel anlık görüntü"),
                           detail: String(localized: "APFS’in Time Machine için tuttuğu yerel anlık görüntü. macOS boyutunu bildirmez; silince tuttuğu alan boşalır."),
                           safety: .review, regeneration: .doesNotReturn, paths: [], sizeBytes: 0,
                           lastActivity: SystemDataParsers.snapshotDate(stamp),
                           action: .run(SystemDataCommand("/usr/bin/tmutil", ["deletelocalsnapshots", stamp], administratorFallback: true)),
                           sizeKnown: false)
        }
    }

    // MARK: Simulators

    private static let runtimePlatformNames = ["iphonesimulator": "iOS", "appletvsimulator": "tvOS",
                                               "watchsimulator": "watchOS", "xrsimulator": "visionOS"]

    /// "iOS 27.2 (24B8117)": the build tells apart two runtimes of one version (a release and a device-specific one).
    static func runtimeTitle(_ runtime: SystemDataParsers.SimulatorRuntime) -> String {
        let platform = runtimePlatformNames[runtime.platform] ?? runtime.platform.replacingOccurrences(of: "simulator", with: "")
        return [platform, runtime.version, runtime.build.isEmpty ? "" : "(\(runtime.build))"].filter { !$0.isEmpty }.joined(separator: " ")
    }

    public static let unavailableSimulatorsID = "simulator.unavailable"
    /// Also what Geliştirici › Simülatörler searches for when it links to this row.
    public static var unavailableSimulatorsTitle: String { String(localized: "Kullanılamayan simülatör aygıtları") }

    static func simulatorItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry) async -> [SystemDataItem] {
        var items: [SystemDataItem] = []
        let verdicts = await runtimeVerdicts(env: env)
        let devices = verdicts.devices ?? []
        let runtimes = verdicts.runtimes
        let matchedBuilds = verdicts.matchedBuilds
        let safeRuntimes = verdicts.safe ?? []
        let downloadCost = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

        for runtime in runtimes where runtime.deletable && runtime.sizeBytes > 0 {
            let users = devices.filter { $0.runtimeIdentifier == runtime.runtimeIdentifier }
            let inUse = users.contains(where: \.isBooted)
            // Only claimed when the match list was readable: then no installed SDK is paired with this build.
            let unmatched = matchedBuilds.map { !runtime.build.isEmpty && !$0.contains(runtime.build) } ?? false
            let lastUsed = users.compactMap(\.lastBooted).max()
            let isSafe = safeRuntimes.contains(runtime.identifier)
            let detail: String = if isSafe {
                String(localized: "Aynı türün daha yeni bir sürümü var, \(SystemDataXcodeRules.runtimeUnusedDays) gündür kullanılmadı ve seçili Xcode’un hiçbir SDK’sı bu sürümle eşleşmiyor; Apple’ın simctl aracıyla kaldırılır.")
            } else if verdicts.devices == nil {
                String(localized: "Simülatör aygıtları okunamadı; bu sürümü kullanan aygıt olup olmadığı doğrulanamadı.")
            } else { switch (unmatched, users.isEmpty) {
            case (true, true):
                String(localized: "Seçili Xcode’un hiçbir SDK’sı bu sürümle eşleşmiyor ve bağlı simülatör aygıtı yok. Xcode güncellemeleri bunları geride bırakır.")
            // Every runtime comes with stock devices, so "no SDK matches" is the real sign of an update leftover.
            case (true, false):
                String(localized: "Seçili Xcode’un hiçbir SDK’sı bu sürümle eşleşmiyor; güncelleme sonrası geride kalmış olabilir. Üzerinde \(users.count) simülatör aygıtı var, kaldırırsan onlar da kullanılamaz olur.")
            case (false, true):
                String(localized: "Bu sürüme bağlı simülatör aygıtı yok; Xcode güncellemeleri bunları geride bırakır.")
            case (false, false):
                String(localized: "Bu sürümde \(users.count) simülatör aygıtı var; kaldırırsan aygıtlar da kullanılamaz olur.")
            } }
            items.append(SystemDataItem(
                id: "simulator.runtime.\(runtime.identifier)", group: .simulators,
                title: String(localized: "Simülatör çalışma zamanı: \(runtimeTitle(runtime))"),
                detail: detail,
                safety: isSafe ? .safe : .review, regeneration: .downloadsAgain, paths: [], sizeBytes: runtime.sizeBytes,
                lastActivity: lastUsed ?? runtime.lastUsed,
                action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "runtime", "delete", runtime.identifier])),
                warning: inUse ? String(localized: "Bu sürümde açık bir simülatör var.")
                    : String(localized: "Gerekirse \(downloadCost(runtime.sizeBytes)) yeniden indirilir; bu sürümdeki simülatörler açılamaz.")))
        }

        // Shown at any size: this row is the one way MacPocket removes these devices (ADR 0016). Confirmed by hand:
        // installing the runtime again would bring the devices back with their app data.
        let unavailable = devices.filter { !$0.isAvailable }
        if !unavailable.isEmpty {
            let names = unavailable.prefix(4).map(\.name).joined(separator: ", ") + (unavailable.count > 4 ? "…" : "")
            items.append(SystemDataItem(
                id: unavailableSimulatorsID, group: .simulators, title: unavailableSimulatorsTitle,
                detail: String(localized: "Çalışma zamanı kaldırılmış \(unavailable.count) aygıt; o sürüm yeniden kurulmadan açılamazlar."),
                safety: .review, regeneration: .doesNotReturn, paths: [], sizeBytes: unavailable.reduce(Int64(0)) { $0 + $1.dataPathSize },
                action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])),
                warning: String(localized: "Silinir: \(names). Bu aygıtlardaki uygulama verileri ve girişler geri gelmez.")))
        }

        // Measured for the totals only; the devices are reset or deleted one by one in Geliştirici › Simülatörler.
        let available = devices.filter(\.isAvailable)
        let deviceBytes = available.reduce(Int64(0)) { $0 + $1.dataPathSize }
        if deviceBytes > 0 {
            items.append(SystemDataItem(
                id: SystemDataDeveloperManaged.simulatorDevicesID, group: .simulators, title: String(localized: "Simülatör aygıt verileri"),
                detail: String(localized: "\(available.count) aygıtın uygulamaları, verileri ve fotoğrafları."),
                safety: .manual, regeneration: .doesNotReturn, paths: [], sizeBytes: deviceBytes,
                lastActivity: available.compactMap(\.lastBooted).max(),
                action: .manual(hint: SystemDataDeveloperManaged.simulatorsHint), managedBy: .developerSimulators))
        }
        return items
    }

    /// What simctl says about runtimes now. `safe` is nil when any of its answers is missing.
    struct RuntimeVerdicts {
        let runtimes: [SystemDataParsers.SimulatorRuntime]
        let devices: [SystemDataParsers.SimulatorDevice]?
        let matchedBuilds: Set<String>?
        let safe: Set<String>?
    }

    static func runtimeVerdicts(env: SystemDataEnvironment) async -> RuntimeVerdicts {
        // Independent simctl processes; together they take as long as the slowest instead of the sum.
        async let runtimeOutput = env.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"])
        async let deviceOutput = env.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"])
        async let matchOutput = env.run("/usr/bin/xcrun", ["simctl", "runtime", "match", "list", "-j"])
        // simctl's own verdicts, only previewed: the delete itself names one runtime at a time.
        async let outdatedOutput = env.run("/usr/bin/xcrun", ["simctl", "runtime", "delete", "--outdated", "--dry-run"])
        async let unusedOutput = env.run("/usr/bin/xcrun", ["simctl", "runtime", "delete", "--notUsedSinceDays",
                                                            String(SystemDataXcodeRules.runtimeUnusedDays), "--dry-run"])
        let (runtimeJSON, deviceJSON, matchJSON, outdatedText, unusedText) = await (runtimeOutput, deviceOutput, matchOutput, outdatedOutput, unusedOutput)
        let matchedBuilds = matchJSON.flatMap { SystemDataParsers.matchedRuntimeBuilds(Data($0.utf8)) }
        let devices = deviceJSON.flatMap { SystemDataParsers.readableSimulatorDevices(Data($0.utf8)) }
        let runtimes = runtimeJSON.flatMap { SystemDataParsers.readableSimulatorRuntimes(Data($0.utf8)) }
        let safe = SystemDataXcodeRules.safeRuntimeIdentifiers(
            runtimes: runtimes, devices: devices, matchedBuilds: matchedBuilds,
            outdated: SystemDataXcodeRules.listedRuntimeIdentifiers(dryRunOutput: outdatedText, among: runtimes ?? []),
            unused: SystemDataXcodeRules.listedRuntimeIdentifiers(dryRunOutput: unusedText, among: runtimes ?? []), now: env.now())
        return RuntimeVerdicts(runtimes: runtimes ?? [], devices: devices, matchedBuilds: matchedBuilds, safe: safe)
    }

    // MARK: Ollama

    static func ollamaItems(env: SystemDataEnvironment) async -> [SystemDataItem] {
        guard let ollama = SystemDataCatalog.executable(named: "ollama", in: env.toolSearchPaths),
              let output = await env.run(ollama, ["list"]) else { return [] }
        let models = SystemDataParsers.ollamaModels(output)
        // `ollama list` rounds (and truncates to whole units from 10 up); the manifests hold the exact byte
        // counts.
        let exact = SystemDataParsers.ollamaExclusiveBytes(models: models.map(\.name),
                                                           modelsDirectory: env.home.appending(path: ".ollama/models", directoryHint: .isDirectory))
        return models.map { model in
            let sizes = exact[model.name]
            let sharing = (sizes?.shared ?? 0) > 0
            return SystemDataItem(id: "ollama.\(model.name)", group: .aiModels, title: String(localized: "Ollama modeli: \(model.name)"),
                                  detail: sharing
                                      ? String(localized: "Yerel dil modeli; “ollama rm” ile kaldırılır. Başka modellerle paylaştığı katmanlar boyuta dahil değil, çünkü onlar kalır.")
                                      : String(localized: "Yerel dil modeli; “ollama rm” ile kaldırılır, blob dosyaları elle silinmez."),
                                  safety: .review, regeneration: .downloadsAgain, paths: [],
                                  sizeBytes: sizes?.exclusive ?? model.sizeBytes,
                                  action: .run(SystemDataCommand(ollama, ["rm", model.name])))
        }
    }

    // MARK: iOS backups

    static func backupItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                            completeness: ScanCompleteness) async -> [SystemDataItem] {
        let root = env.home.appending(path: "Library/Application Support/MobileSync/Backup", directoryHint: .isDirectory)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        var items: [SystemDataItem] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = root.appending(path: name, directoryHint: .isDirectory)
            guard let path = existingCanonicalPath(url) else { continue }
            let info = NSDictionary(contentsOf: url.appending(path: "Info.plist")) as? [String: Any]
            let device = info?["Device Name"] as? String ?? String(localized: "Bilinmeyen aygıt")
            let date = info?["Last Backup Date"] as? Date
            let measurement = await StorageWork.run(control) { DirectorySizer.measure(path, control: control, links: links) }
            completeness.note(measurement)
            guard measurement.allocatedBytes > 0 else { continue }
            items.append(SystemDataItem(id: "backup.\(name)", group: .backups, title: String(localized: "iOS yedeği: \(device)"),
                                        detail: date.map { String(localized: "Son yedekleme: \($0.formatted(date: .abbreviated, time: .omitted)). Aygıt başka yerde yedeklenmediyse geri gelmez.") }
                                            ?? String(localized: "Aygıt başka yerde yedeklenmediyse geri gelmez."),
                                        safety: .review, regeneration: .doesNotReturn, paths: [path], sizeBytes: measurement.allocatedBytes,
                                        lastActivity: date ?? Date(timeIntervalSince1970: Double(measurement.newestModification)),
                                        action: .removeFolder))
        }
        return items
    }
}
