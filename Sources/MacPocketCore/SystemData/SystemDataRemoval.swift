import Foundation

// MARK: - Preview

/// What a removal would do, in the words of the commands themselves, shown before anything runs.
public struct SystemDataRemovalPreview: Sendable, Equatable {
    public struct Line: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let sizeBytes: Int64
        public let safety: SystemDataSafety
        public let regeneration: SystemDataRegeneration
        /// One verbatim operation per entry, e.g. `rm -rf '/Users/me/Library/Caches/Homebrew'`.
        public let operations: [String]
        public let warning: String?
        public let requiresAdministrator: Bool
        /// Deleted for good whatever the removal mode is: emptying the Trash, or a command (`docker prune`,
        /// `brew cleanup`, `simctl delete`) that has no Trash to go to.
        public let alwaysPermanent: Bool
        /// The Trash row itself.
        public let emptiesTrash: Bool
    }

    public let lines: [Line]
    public let mode: RemovalMode

    public var totalBytes: Int64 { lines.reduce(0) { $0 + $1.sizeBytes } }
    /// What would need the network to come back.
    public var networkBytes: Int64 { lines.filter { $0.regeneration.needsNetwork }.reduce(0) { $0 + $1.sizeBytes } }
    public var requiresAdministrator: Bool { lines.contains(where: \.requiresAdministrator) }
    public var administratorLineCount: Int { lines.filter(\.requiresAdministrator).count }
    /// True when anything in the plan is deleted for good, so the confirmation may not be accepted with Return
    /// as if it were recoverable.
    public var isPermanent: Bool { mode == .deletePermanently || lines.contains(where: \.alwaysPermanent) }
    /// The Trash row is in the plan; it is emptied for good whatever the mode.
    public var emptiesTrash: Bool { lines.contains(where: \.emptiesTrash) }
    /// Some rows go to the Trash (and can be put back from there).
    public var movesToTrash: Bool { mode == .moveToTrash && lines.contains { !$0.alwaysPermanent } }
    /// In Trash mode, the rows that are deleted for good all the same.
    public var permanentInTrashMode: [Line] { mode == .moveToTrash ? lines.filter(\.alwaysPermanent) : [] }

    /// The confirmation's heading. Its button deletes for good as soon as anything does, so a plan that moves
    /// some rows to the Trash and deletes others for good says that, rather than ask about the Trash alone.
    public var question: String {
        if movesToTrash && isPermanent { return String(localized: "Bazı öğeler kalıcı silinecek") }
        return movesToTrash ? String(localized: "Seçilen öğeler Çöp Sepeti’ne taşınsın mı?") : String(localized: "Seçilen öğeler kalıcı olarak silinsin mi?")
    }

    /// The whole plan as plain text, for the pasteboard.
    public var copyText: String {
        lines.map { line in
            ([String(format: "# %@ (%@, %@)", line.title, ByteCountFormatter.string(fromByteCount: line.sizeBytes, countStyle: .file), line.safety.rawValue)]
                + line.operations).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

public enum SystemDataRemovalPlanner {
    /// Items MacPocket may remove; manual items are dropped here so they can never reach the confirmation.
    public static func preview(items: [SystemDataItem], mode: RemovalMode,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> SystemDataRemovalPreview {
        let lines = items.filter(\.isRemovable).map { item -> SystemDataRemovalPreview.Line in
            let (operations, admin) = operations(for: item, mode: SystemDataRemover.mode(for: item, chosen: mode), home: home.path,
                                                 temporary: temporaryDirectory.path)
            return .init(id: item.id, title: item.title, sizeBytes: item.sizeBytes, safety: item.safety, regeneration: item.regeneration,
                         operations: operations, warning: item.warning, requiresAdministrator: admin,
                         alwaysPermanent: !SystemDataRemover.movesToTrash(item, chosen: .moveToTrash), emptiesTrash: item.group == .trash)
        }
        return SystemDataRemovalPreview(lines: lines, mode: mode)
    }

    static func operations(for item: SystemDataItem, mode: RemovalMode, home: String, temporary: String) -> ([String], Bool) {
        func needsAdmin(_ path: String) -> Bool {
            !(path == home || path.hasPrefix(home + "/") || path == temporary || path.hasPrefix(temporary + "/"))
        }
        /// `glob` appends an unquoted `/*` so the shell would expand it, as the permanent-delete line shows.
        func remove(_ path: String, glob: Bool = false) -> String {
            let prefix = needsAdmin(path) ? String(localized: "Yönetici olarak: ") : ""
            if mode == .moveToTrash { return prefix + String(localized: "Çöp Sepeti’ne taşı: \(path)\(glob ? "/*" : "")") }
            return prefix + "rm -rf -- " + SystemDataCommand.quoted(path) + (glob ? "/*" : "")
        }
        switch item.action {
        case .removeFolder:
            let recheck = item.group == .downloads ? ["# " + String(localized: "Yalnızca taramadan sonra değişmediyse; değiştiyse silinmez.")] : []
            return (item.paths.map { remove($0) } + recheck, item.paths.contains(where: needsAdmin))
        case .removeContents:
            // In system folders macOS protects some entries even from an administrator; MacPocket skips them,
            // and the plan says so rather than show a command that would fail on them.
            let skipsProtected = item.paths.contains(where: needsAdmin) ? ["# " + String(localized: "macOS’un koruduğu öğeler atlanır.")] : []
            return (item.paths.map { remove($0, glob: true) } + skipsProtected, item.paths.contains(where: needsAdmin))
        case .removeContentsKeepingNested(let name):
            // No shell line says this without reaching the kept folders, so the plan says it in words.
            return (item.paths.map { String(localized: "\($0) içindekileri sil; alt klasörlerdeki “\(name)” klasörleri ve son 24 saatte değişen oturumlar kalır") },
                    item.paths.contains(where: needsAdmin))
        case .removeContentsOlderThan(let days):
            let keepsSockets = "# " + String(localized: "Çalışan uygulamaların soketlerini tutan klasörler ve Metro önbellekleri kalır.")
            return (item.paths.map { String(localized: "\($0) içinde \(days) günden eski öğeleri sil") } + [keepsSockets], item.paths.contains(where: needsAdmin))
        case .removeIfUntouched(let days):
            return (item.paths.map { remove($0) } + ["# " + String(localized: "Yalnızca \(days) gündür dokunulmadıysa; o arada kullanıldıysa silinmez.")],
                    item.paths.contains(where: needsAdmin))
        case .run(let command):
            let note = command.administratorFallback ? ["# " + String(localized: "Yalnızca bu başarısız olursa yönetici parolası istenir.")] : []
            return ([command.displayLine] + note, command.asAdministrator)
        case .manual(let hint):
            return ([hint], false)
        }
    }
}

// MARK: - Execution

public struct SystemDataRemovalOutcome: Sendable, Equatable, Identifiable {
    /// Removed; skipped because something it depends on was not true at that moment (nothing was attempted);
    /// or failed while being removed.
    public enum Status: String, Codable, Sendable { case removed, skipped, failed }

    public var id: String { itemID }
    public let itemID: String
    public let title: String
    public let status: Status
    /// What the removal freed: for a command what left the row's folders around it, else what the disk gained
    /// (the scanned size when neither can be read), otherwise the scanned size. Zero for an item that was not removed.
    public let sizeBytes: Int64
    /// Why the item was skipped or failed.
    public let error: String?
    /// True when `sizeBytes` was read off the disk around the removal rather than taken from the scan.
    public let measured: Bool
    public var succeeded: Bool { status == .removed }
    /// A command that reported success while neither the disk nor the row's folders, read before and after,
    /// changed.
    public var freedNothing: Bool { status == .removed && measured && sizeBytes == 0 }

    public init(itemID: String, title: String, status: Status, sizeBytes: Int64, error: String?, measured: Bool = false) {
        self.itemID = itemID
        self.title = title
        self.status = status
        self.sizeBytes = status == .removed ? max(0, sizeBytes) : 0
        self.error = error
        self.measured = measured && status == .removed
    }
}

public enum SystemDataRemovalError: Error, LocalizedError, Equatable {
    case appRunning(String)
    /// A command-line tool that writes into the row is running (a build, an install).
    case toolRunning(String)
    case commandFailed(String)
    case notRemovable
    case usedSinceScan
    /// The re-check of a download could not finish, so it may have been used since the scan.
    case couldNotCheck
    /// The folder is gone or now a link, or everything in it is protected or newer than the cutoff.
    case nothingToRemove
    /// The removal was cancelled before it reached every part of the row.
    case interrupted
    /// The Developer page removes this data (simulator devices, a moved tool's old copy); ADR 0016.
    case managedByDeveloper
    /// The rule that made the row Safe no longer holds.
    case changedSinceScan
    /// The rule that made the row Safe could not be checked again.
    case couldNotVerify
    /// `simctl runtime delete` would shut a booted simulator down, so it waits until none is running.
    case simulatorsOpenForRuntime
    /// Another clean (the page, an automatic clean or a Shortcut) is removing this row right now.
    case removalInProgress
    /// Another drive than the scanned one is mounted where the row's folder was.
    case driveChanged
    /// The drive the row's folder is on now cannot be tied to the one the scan saw.
    case driveNotVerified

    public var errorDescription: String? {
        switch self {
        case .appRunning(let name): String(localized: "\(name) açık; önce uygulamayı kapat.")
        case .toolRunning(let name): String(localized: "\(name) çalışıyor; bitince yeniden dene.")
        case .commandFailed(let detail): String(localized: "Komut başarısız oldu: \(detail)")
        case .notRemovable: String(localized: "Bu öğeyi MacPocket kaldırmaz.")
        case .usedSinceScan: String(localized: "Taramadan sonra kullanıldı; silinmedi.")
        case .couldNotCheck: String(localized: "Taramadan sonra kullanılıp kullanılmadığı anlaşılamadı; silinmedi.")
        case .nothingToRemove: String(localized: "Silinecek bir şey kalmadı: klasör yok, korunuyor ya da içindekiler yeni.")
        case .interrupted: String(localized: "Kaldırma yarıda kesildi; bu öğe tamamen silinmedi.")
        case .changedSinceScan: String(localized: "Taramadan sonra durumu değişti; artık güvenli sayılmadığı için silinmedi.")
        case .couldNotVerify: String(localized: "Hâlâ güvenli olduğu doğrulanamadı; silinmedi.")
        case .managedByDeveloper: String(localized: "Bu veriyi Geliştirici sayfası kaldırır; orada aç.")
        case .simulatorsOpenForRuntime: String(localized: "Açık bir simülatör var; çalışma zamanı kaldırılırsa kapanır. Önce kapat (Simulator ▸ Device ▸ Shut Down All Devices), sonra tekrar dene.")
        case .removalInProgress: String(localized: "Başka bir temizlik bu öğeyi şu an kaldırıyor; bitince sonucu Geçmiş’te görünür.")
        case .driveChanged: String(localized: "Bu konumda artık taranan disk değil, başka bir disk takılı; silinmedi. Yeniden tara.")
        case .driveNotVerified: String(localized: "Klasörün hâlâ taranan diskte olduğu doğrulanamadı; silinmedi. Yeniden tara.")
        }
    }
}

/// The rows being removed right now. The page, the automatic cleans and Shortcuts share `shared`.
public actor SystemDataRemovalGate {
    public static let shared = SystemDataRemovalGate()
    private var inFlight: Set<String> = []

    public init() {}

    /// The ids no one else is removing, now held by the caller.
    func claim(_ ids: Set<String>) -> Set<String> {
        let free = ids.subtracting(inFlight)
        inFlight.formUnion(free)
        return free
    }

    func release(_ ids: Set<String>) { inFlight.subtract(ids) }
}

public actor SystemDataRemover {
    public typealias CommandResult = (status: Int32, message: String)
    public typealias CommandRunner = @Sendable (SystemDataCommand, _ administratorPrompt: String) async -> CommandResult

    private let trash: FileTrashService
    private let runCommand: CommandRunner
    private let isRunning: @Sendable (String) -> String?
    private let runningProcesses: @Sendable (Set<String>) -> Set<String>
    private let bootedSimulators: @Sendable () async -> Int?
    private let freeSpace: @Sendable () -> Int64?
    private let measurePaths: @Sendable ([String]) async -> Int64?
    private let volumeID: SystemDataVolumeIdentity.Reader
    private let reprove: @Sendable (SystemDataItem) async -> Bool?
    private let isInstallFolder: @Sendable (String) -> Bool
    private let keptOldCopies: @Sendable () -> [String]
    private let explainedLocations: @Sendable () -> [String]
    private let now: @Sendable () -> Date
    private let gate: SystemDataRemovalGate

    /// - Parameters:
    ///   - runningAppName: the display name when the app with this bundle identifier is running, otherwise nil.
    ///   - runningProcesses: which of the given process names are running now (`SystemDataBusyTools`).
    ///   - bootedSimulatorCount: how many simulators are booted right now, nil when that cannot be told.
    ///   - freeSpace: free bytes on the startup disk now, nil when unreadable; measures what a command freed.
    ///   - measurePaths: the allocated size of a row's folders now (a missing one counts as empty), nil when a
    ///     walk could not finish; measures what a command removed from the folders it was scanned for.
    ///   - reprove: decides a Safe row again right before it is removed: true when its rule still holds, false
    ///     when it no longer does, nil when that cannot be told.
    ///   - isInstallFolder: true for a folder software is installed in; a row reaching one is never removed, also
    ///     when it comes from a report saved before such folders were set apart.
    ///   - keptOldCopies: the old copies the Storage Location keeps right now; a row reaching one is left to it.
    ///   - explainedLocations: the folders a scan now explains; an unexplained-folder row from an older report that
    ///     reaches one is never removed.
    ///   - gate: the rows being removed right now; the app's removers share `.shared`, so no row is removed twice
    ///     at once.
    ///   - volumeID: the UUID of the drive a path is on now; a row whose folder moved to another drive is skipped.
    public init(trash: FileTrashService = FileTrashService(),
                runCommand: @escaping CommandRunner = SystemDataRemover.liveRunner,
                runningAppName: @escaping @Sendable (String) -> String? = { _ in nil },
                runningProcesses: @escaping @Sendable (Set<String>) -> Set<String> = { BuildActivity.runningProcessNames(among: $0) },
                bootedSimulatorCount: @escaping @Sendable () async -> Int? = SystemDataRemover.liveBootedSimulatorCount,
                freeSpace: @escaping @Sendable () -> Int64? = { (try? VolumeCapacity.read())?.availableBytes },
                reprove: @escaping @Sendable (SystemDataItem) async -> Bool? = SystemDataReproof.live,
                measurePaths: @escaping @Sendable ([String]) async -> Int64? = SystemDataRemover.liveMeasurePaths,
                isInstallFolder: @escaping @Sendable (String) -> Bool = SystemDataInstallRoots.live,
                keptOldCopies: @escaping @Sendable () -> [String] = DeveloperStorageRecordStore.liveKeptOldCopies,
                explainedLocations: @escaping @Sendable () -> [String] = SystemDataScanner.liveExplainedLocations,
                volumeID: @escaping SystemDataVolumeIdentity.Reader = SystemDataVolumeIdentity.live,
                now: @escaping @Sendable () -> Date = { Date() },
                gate: SystemDataRemovalGate = SystemDataRemovalGate()) {
        self.trash = trash
        self.runCommand = runCommand
        self.isRunning = runningAppName
        self.runningProcesses = runningProcesses
        self.bootedSimulators = bootedSimulatorCount
        self.freeSpace = freeSpace
        self.measurePaths = measurePaths
        self.reprove = reprove
        self.isInstallFolder = isInstallFolder
        self.keptOldCopies = keptOldCopies
        self.explainedLocations = explainedLocations
        self.volumeID = volumeID
        self.now = now
        self.gate = gate
    }

    /// Asks `simctl` at this moment; nil when it is missing or does not answer in time.
    public static let liveBootedSimulatorCount: @Sendable () async -> Int? = {
        let executable = "/usr/bin/xcrun"
        guard FileManager.default.isExecutableFile(atPath: executable),
              let result = try? await BoundedProcess.run(executable, ["simctl", "list", "devices", "booted", "-j"], timeout: 15),
              result.status == 0 else { return nil }
        return SystemDataParsers.simulatorDevices(Data(result.output.utf8)).filter(\.isBooted).count
    }

    static let measureSeconds: TimeInterval = 60

    public static let liveMeasurePaths: @Sendable ([String]) async -> Int64? = { paths in
        let control = StorageScanControl(maximumDuration: measureSeconds)
        return await StorageWork.run(control) {
            var total: Int64 = 0
            let links = HardLinkRegistry()
            for path in paths where FileManager.default.fileExists(atPath: path) {
                let measurement = DirectorySizer.measure(path, control: control, links: links)
                guard measurement.complete else { return nil }
                total += measurement.allocatedBytes
            }
            return total
        }
    }

    /// True for a runtime delete, which would shut a booted simulator down under the person.
    static func needsSimulatorsShutDown(_ command: SystemDataCommand) -> Bool {
        command.arguments.starts(with: ["simctl", "runtime", "delete"])
    }


    public static let liveRunner: CommandRunner = { command, prompt in
        guard command.executable.hasPrefix("/"), !command.executable.contains("\0"), !command.arguments.contains(where: { $0.contains("\0") }) else {
            return (1, "invalid command")
        }
        do {
            let result: BoundedProcess.Result
            if command.asAdministrator {
                result = try await BoundedProcess.run("/usr/bin/osascript", ["-e", administratorScript(for: command, prompt: prompt)], timeout: 900)
            } else {
                result = try await BoundedProcess.run(command.executable, command.arguments, timeout: 900)
            }
            let message = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            return (result.status, message.isEmpty ? result.output.trimmingCharacters(in: .whitespacesAndNewlines) : message)
        } catch { return (1, error.localizedDescription) }
    }

    /// The AppleScript that runs `command` as root after one password prompt. Every word is shell-quoted and
    /// the whole line AppleScript-quoted, so a path or argument can never become a second command.
    static func administratorScript(for command: SystemDataCommand, prompt: String) -> String {
        let line = ([command.executable] + command.arguments).map(AdministratorRemover.shellQuoted).joined(separator: " ")
        return "do shell script \(AdministratorRemover.appleScriptQuoted(line)) with prompt \(AdministratorRemover.appleScriptQuoted(prompt)) with administrator privileges"
    }

    /// Removes the items. Files of all items go through one validated pass so a single administrator prompt covers
    /// them; commands run one by one. An item never fails the others.
    /// - Parameter administratorPrompt: the text of the password dialog. Nil means "never ask": items that need root fail
    ///   instead (what tests and unattended runs want).
    public func remove(_ items: [SystemDataItem], mode: RemovalMode, administratorPrompt: String?,
                       progress: @Sendable (SystemDataRemovalOutcome) -> Void = { _ in }) async -> [SystemDataRemovalOutcome] {
        // The page, the automatic cleans and Shortcuts each have a remover of their own; a row one of them is
        // removing right now is skipped by the others rather than removed twice and reported as failed.
        let claimed = await gate.claim(Set(items.map(\.id)))
        let busy = items.filter { !claimed.contains($0.id) }.map { item in
            SystemDataRemovalOutcome(itemID: item.id, title: item.title, status: .skipped, sizeBytes: 0,
                                     error: SystemDataRemovalError.removalInProgress.localizedDescription)
        }
        busy.forEach(progress)
        let removed = await removeClaimed(items.filter { claimed.contains($0.id) }, mode: mode, administratorPrompt: administratorPrompt, progress: progress)
        await gate.release(claimed)
        let byID = Dictionary((removed + busy).map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        return items.compactMap { byID[$0.id] }
    }

    private func removeClaimed(_ items: [SystemDataItem], mode: RemovalMode, administratorPrompt: String?,
                               progress: @Sendable (SystemDataRemovalOutcome) -> Void) async -> [SystemDataRemovalOutcome] {
        var outcomes: [String: SystemDataRemovalOutcome] = [:]
        func finish(_ item: SystemDataItem, _ status: SystemDataRemovalOutcome.Status, _ reason: String? = nil, freedBytes: Int64? = nil) {
            let outcome = SystemDataRemovalOutcome(itemID: item.id, title: item.title, status: status,
                                                   sizeBytes: freedBytes ?? item.sizeBytes, error: reason, measured: freedBytes != nil)
            outcomes[item.id] = outcome
            progress(outcome)
        }
        func skip(_ item: SystemDataItem, _ reason: any Error) { finish(item, .skipped, reason.localizedDescription) }

        var fileRequests: [(item: SystemDataItem, requests: [FileTrashRequest])] = []
        var commandItems: [(SystemDataItem, SystemDataCommand)] = []
        // Read now, not at the scan: a tool may have been moved since, and its old folder is then the Storage
        // Location's to remove.
        let oldCopies = items.contains(where: \.isRemovable) ? keptOldCopies() : []
        let explained = items.contains(where: SystemDataScanner.offersUnexplainedFolder) ? Set(explainedLocations()) : []
        for item in items {
            if item.isRemovable, !SystemDataDeveloperManaged.shownOnly(item, keptOldCopies: oldCopies).isRemovable {
                skip(item, SystemDataRemovalError.managedByDeveloper)
                continue
            }
            guard item.isRemovable, !item.paths.contains(where: isInstallFolder),
                  !SystemDataScanner.offersExplainedFolder(item, explained: explained) else { skip(item, SystemDataRemovalError.notRemovable); continue }
            if let refusal = SystemDataVolumeIdentity.refusal(for: item, volumeID: volumeID) {
                skip(item, refusal)
                continue
            }
            if let name = item.busyBundleIDs.lazy.compactMap(isRunning).first {
                skip(item, SystemDataRemovalError.appRunning(name))
                continue
            }
            let tools = SystemDataBusyTools.processNames(for: item)
            if !tools.isEmpty, let name = runningProcesses(tools).sorted().first {
                skip(item, SystemDataRemovalError.toolRunning(name))
                continue
            }
            if let refusal = await usedSinceScan(item) {
                skip(item, refusal)
                continue
            }
            if item.safety == .safe {
                switch await reprove(item) {
                case true?: break
                case false?: skip(item, SystemDataRemovalError.changedSinceScan); continue
                case nil: skip(item, SystemDataRemovalError.couldNotVerify); continue
                }
            }
            switch item.action {
            case .run(let command): commandItems.append((item, command))
            case .manual: skip(item, SystemDataRemovalError.notRemovable)
            case .removeFolder, .removeContents, .removeContentsOlderThan, .removeContentsKeepingNested, .removeIfUntouched:
                if let folder = Self.unlistableFolder(of: item) {
                    finish(item, .failed, FileServiceError.unreadable.localizedDescription + " " + folder)
                    continue
                }
                fileRequests.append((item, Self.requests(for: item, now: now())))
            }
        }

        var results: [FileTrashResult] = []
        for removalMode in [mode, .deletePermanently] {
            let batch = fileRequests.filter { Self.mode(for: $0.item, chosen: mode) == removalMode }.flatMap(\.requests)
            guard !batch.isEmpty else { continue }
            results += await trash.remove(batch, mode: removalMode, administratorPrompt: administratorPrompt)
            if mode == .deletePermanently { break }
        }
        let resultsByPath = Dictionary(results.map { ($0.source.path, $0) }, uniquingKeysWith: { first, _ in first })
        for (item, requests) in fileRequests {
            // A row only counts as removed when it had something to remove and every part of it went; its size
            // goes into "freed" and the history.
            guard !requests.isEmpty else { skip(item, SystemDataRemovalError.nothingToRemove); continue }
            let itemResults = requests.map { resultsByPath[$0.url.path] }
            if let failure = itemResults.lazy.compactMap({ $0?.error }).first {
                // A cancelled password dialog is a decision, not a failure.
                if failure == FileRemovalError.administratorDeclined.localizedDescription {
                    finish(item, .skipped, failure)
                } else {
                    let partRemoved = itemResults.contains { $0?.succeeded == true }
                    finish(item, .failed, await Self.failureReason(failure, item: item, requests: requests, partRemoved: partRemoved))
                }
            } else if itemResults.contains(where: { $0 == nil }) {
                finish(item, .failed, SystemDataRemovalError.interrupted.localizedDescription)
            } else {
                finish(item, .removed)
            }
        }

        for (item, command) in commandItems {
            // simctl shuts devices down to delete a runtime, so an unknown count refuses too.
            if Self.needsSimulatorsShutDown(command), (await bootedSimulators() ?? 1) > 0 {
                skip(item, SystemDataRemovalError.simulatorsOpenForRuntime)
                continue
            }
            // A row of unknown size (local snapshots) frees space after its command returns, so it is not measured.
            let freeBefore = item.sizeKnown ? freeSpace() : nil
            let pathsBefore = item.sizeKnown && !item.paths.isEmpty ? await measurePaths(item.paths) : nil
            var result: CommandResult
            if command.asAdministrator, administratorPrompt == nil {
                result = (1, "administrator permission is not available")   // never started: nothing may ask for a password
            } else {
                result = await runCommand(command, administratorPrompt ?? "")
                if result.status != 0, command.administratorFallback, !command.asAdministrator, let prompt = administratorPrompt {
                    result = await runCommand(command.elevated, prompt)
                }
            }
            // A cancelled password dialog is a decision, not a failure of the tool.
            if result.status == 0 {
                // A tool can report success and free nothing; the row's own folders and the disk say what it
                // did. What left the folders comes first: the free-space reading can lag (APFS settles late) or
                // move for other reasons (another app writes, files removed just before settle). The disk decides
                // when the folders cannot be read or did not shrink. Without a reading on both sides of either,
                // the scanned size stands.
                // A purge or another app freeing space meanwhile can add far more than the row held: what the scan
                // measured, plus a tenth for what grew since, is the most this row can have freed. A row measured at
                // 0 bytes gives no bound. (A row of unknown size reads no disk at all.)
                let ceiling = item.sizeBytes > 0 ? item.sizeBytes + item.sizeBytes / 10 : Int64.max
                let diskGain = freeBefore.flatMap { before in freeSpace().map { min(max(0, $0 - before), ceiling) } }
                var folderShrink: Int64?
                if let pathsBefore, let pathsAfter = await measurePaths(item.paths) { folderShrink = max(0, pathsBefore - pathsAfter) }
                let freed = folderShrink.flatMap { $0 > 0 ? $0 : nil } ?? diskGain ?? folderShrink
                finish(item, .removed, freedBytes: freed)
            } else if result.message.contains(AdministratorRemover.cancelledMarker) {
                skip(item, FileRemovalError.administratorDeclined)
            } else {
                finish(item, .failed, SystemDataRemovalError.commandFailed(result.message.isEmpty ? "exit \(result.status)" : result.message).localizedDescription)
            }
        }
        return items.compactMap { outcomes[$0.id] }
    }

    /// Downloads are the person's own files and a saved report can be days old: an entry goes only while
    /// nothing in it is newer than the scan saw (a new download of the same name is), and an old entry only
    /// while it is still past its age. An entry already gone is left to the "nothing to remove" outcome.
    private func usedSinceScan(_ item: SystemDataItem) async -> SystemDataRemovalError? {
        var days: Int?
        if case .removeIfUntouched(let limit) = item.action { days = limit }
        guard item.group == .downloads || days != nil else { return nil }
        // A saved report keeps whole seconds.
        guard let seen = item.lastActivity?.addingTimeInterval(1) else { return .usedSinceScan }
        let cutoff = days.map { now().addingTimeInterval(-Double($0) * 86_400) }
        let control = StorageScanControl(maximumDuration: Self.recheckSeconds)
        for path in item.paths {
            switch await StorageWork.run(control, { SystemDataDownloads.lastUse(path, control: control) }) {
            case .gone: continue
            case .unknown: return .couldNotCheck
            case .at(let used):
                if used > seen { return .usedSinceScan }
                if let cutoff, used >= cutoff { return .usedSinceScan }
            }
        }
        return nil
    }

    static let recheckSeconds: TimeInterval = 60

    /// A folder that fails partway through may already be partly gone, so what is still on disk is measured
    /// again and named next to the reason; the scanned size alone would hide that something was deleted.
    /// "Partly deleted" is said only when a part of the row is known to have gone; the scanned size can be
    /// stale, so a smaller reading alone is reported as what is still there.
    static func failureReason(_ failure: String, item: SystemDataItem, requests: [FileTrashRequest], partRemoved: Bool) async -> String {
        let control = StorageScanControl(maximumDuration: recheckSeconds)
        let links = HardLinkRegistry()
        let remaining = await StorageWork.run(control) {
            requests.filter { lstatIdentity($0.url.path) != nil }.map { DirectorySizer.measure($0.url.path, control: control, links: links) }
        }
        var total = StorageMeasurement()
        remaining.forEach { total.add($0) }
        guard total.complete else {
            return String(localized: "Tamamı silinemedi; ne kadarının kaldığı ölçülemedi. \(failure)")
        }
        let left = ByteCountFormatter.string(fromByteCount: total.allocatedBytes, countStyle: .file)
        let scanned = ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file)
        if partRemoved { return String(localized: "Kısmen silindi: \(left) kaldı (taramada \(scanned) idi). \(failure)") }
        return String(localized: "Silinemedi: \(left) hâlâ duruyor (taramada \(scanned) idi). \(failure)")
    }

    /// Moving what is in the Trash to the Trash frees nothing, so the Trash row is always emptied for good,
    /// as the confirmation shows.
    static func mode(for item: SystemDataItem, chosen: RemovalMode) -> RemovalMode {
        item.group == .trash ? .deletePermanently : chosen
    }

    /// True when a successful removal of `item` under `chosen` leaves its bytes in the Trash: file rows follow the
    /// chosen mode, while commands and the Trash itself always delete for good.
    public static func movesToTrash(_ item: SystemDataItem, chosen: RemovalMode) -> Bool {
        if case .run = item.action { return false }
        return mode(for: item, chosen: chosen) == .moveToTrash
    }

    static func requests(for item: SystemDataItem, now: Date,
                         flags: SystemDataProtection.FlagReader = SystemDataProtection.lstatFlags) -> [FileTrashRequest] {
        var requests: [FileTrashRequest] = []
        for path in item.paths {
            let url = URL(fileURLWithPath: path)
            switch item.action {
            case .removeFolder, .removeIfUntouched:
                guard let identity = try? FileIdentity.read(url), !identity.isSymbolicLink else { continue }
                requests.append(FileTrashRequest(url: url, identity: identity, root: url.deletingLastPathComponent()))
            case .removeContentsKeepingNested(let keptName):
                // Decided from the disk at this moment, so a folder that gained the kept entry since the scan
                // keeps it too.
                let protected = SystemDataProtection.protectedChildren(of: path, flags: flags)
                let kept = keptNestedEntries(of: path, name: keptName)
                let inUseSince = now.timeIntervalSince1970 - recentSessionSeconds
                for name in ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() {
                    let child = url.appending(path: name)
                    if protected.contains(child.path) { continue }
                    guard let identity = try? FileIdentity.read(child), !identity.isSymbolicLink else { continue }
                    let inUse = newestModification(of: child.path, identity: identity) >= inUseSince
                    guard inUse || kept.contains(where: { $0.hasPrefix(child.path + "/") }) else {
                        requests.append(FileTrashRequest(url: child, identity: identity, root: url))
                        continue
                    }
                    // A recent session or a kept folder inside: only the other entries one level down go. A
                    // transcript and its folder are one session; the newer of the two keeps both.
                    guard identity.isDirectory else { continue }
                    let entries = ((try? FileManager.default.contentsOfDirectory(atPath: child.path)) ?? []).sorted()
                        .filter { !isKept($0, keptName) }
                        .compactMap { inner -> (name: String, url: URL, identity: FileIdentity)? in
                            let entry = child.appending(path: inner)
                            guard let entryIdentity = try? FileIdentity.read(entry), !entryIdentity.isSymbolicLink else { return nil }
                            return (inner, entry, entryIdentity)
                        }
                    let recentSessions = Set(entries.filter { newestModification(of: $0.url.path, identity: $0.identity) >= inUseSince }
                        .map { sessionName($0.name) })
                    for entry in entries where !recentSessions.contains(sessionName(entry.name)) {
                        requests.append(FileTrashRequest(url: entry.url, identity: entry.identity, root: child))
                    }
                }
            case .removeContents, .removeContentsOlderThan:
                var cutoff: TimeInterval?
                if case .removeContentsOlderThan(let days) = item.action { cutoff = now.timeIntervalSince1970 - Double(days) * 86_400 }
                let protected = SystemDataProtection.protectedChildren(of: path, flags: flags)
                for name in ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() {
                    let child = url.appending(path: name)
                    if protected.contains(child.path) { continue }
                    guard let identity = try? FileIdentity.read(child), !identity.isSymbolicLink else { continue }
                    if let cutoff, newestModification(of: child.path, identity: identity) >= cutoff { continue }
                    // Decided at this moment, so an app started since the scan keeps its socket too.
                    if cutoff != nil, TemporaryFolderRules.isLeftAlone(child.path) { continue }
                    requests.append(FileTrashRequest(url: child, identity: identity, root: url))
                }
            default: break
            }
        }
        return requests
    }

    /// A folder whose contents a row removes but that cannot be listed right now (permission taken away since
    /// the scan, a drive error). A folder that is gone is not one: that is "nothing to remove".
    static func unlistableFolder(of item: SystemDataItem) -> String? {
        switch item.action {
        case .removeContents, .removeContentsOlderThan, .removeContentsKeepingNested: break
        default: return nil
        }
        if let folder = item.paths.first(where: cannotBeListed) { return folder }
        guard case .removeContentsKeepingNested = item.action else { return nil }
        // What such a folder keeps is one level down; where that cannot be seen, it could be deleted with the rest.
        for path in item.paths {
            let children = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
            if let child = children.sorted().map({ path + "/" + $0 })
                .first(where: { lstatIdentity($0)?.isDirectory == true && cannotBeListed($0) }) { return child }
        }
        return nil
    }

    private static func cannotBeListed(_ path: String) -> Bool {
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: path)
            return false
        } catch {
            let code = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code
            return code != Int(ENOENT) && (error as NSError).code != CocoaError.fileReadNoSuchFile.rawValue
        }
    }

    /// The `name` entries inside the folder's child folders, which `.removeContentsKeepingNested` keeps: the
    /// scan leaves them out of the size and the removal leaves them on disk. A child that is a link is not
    /// looked into.
    /// Names are matched without regard to case, as the startup volume does, and returned as they are on disk.
    static func keptNestedEntries(of path: String, name: String) -> Set<String> {
        let children = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return Set(children.flatMap { child -> [String] in
            let folder = path + "/" + child
            guard lstatIdentity(folder)?.isDirectory == true else { return [] }
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return entries.filter { isKept($0, name) }.map { folder + "/" + $0 }
        })
    }

    /// A coding CLI appends to its transcript and closes it, so a session open in a terminal right now shows only
    /// as a recent change. `.removeContentsKeepingNested` leaves entries changed within this window.
    static let recentSessionSeconds: TimeInterval = 24 * 3_600

    /// The entries `.removeContentsKeepingNested` leaves because they changed recently: a recent child that is not a
    /// folder, and the recent sessions one level inside a recent folder (a transcript and its folder count as one).
    /// The scan leaves them out of the size.
    static func recentEntries(of path: String, now: Date) -> Set<String> {
        let since = now.timeIntervalSince1970 - recentSessionSeconds
        func isRecent(_ entry: String) -> (recent: Bool, folder: Bool) {
            guard let identity = lstatIdentity(entry), !identity.isSymbolicLink else { return (false, false) }
            return (identity.newestModification(at: entry) >= since, identity.isDirectory)
        }
        let children = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return Set(children.flatMap { name -> [String] in
            let child = path + "/" + name
            let state = isRecent(child)
            guard state.recent else { return [] }
            guard state.folder else { return [child] }
            let inner = (try? FileManager.default.contentsOfDirectory(atPath: child)) ?? []
            let recentSessions = Set(inner.filter { isRecent(child + "/" + $0).recent }.map(sessionName))
            return inner.filter { recentSessions.contains(sessionName($0)) }.map { child + "/" + $0 }
        })
    }

    /// A session's transcript (`<id>.jsonl`) and the folder beside it (`<id>/`, tool results and subagents)
    /// share this name, so they are kept or removed together.
    static func sessionName(_ entry: String) -> String {
        entry.hasSuffix(".jsonl") ? String(entry.dropLast(".jsonl".count)) : entry
    }

    static func isKept(_ entry: String, _ name: String) -> Bool { entry.caseInsensitiveCompare(name) == .orderedSame }

    /// Newest change inside a child, so a folder with a fresh file inside is never treated as old.
    static func newestModification(of path: String, identity: FileIdentity) -> TimeInterval {
        identity.newestModification(at: path)
    }
}
