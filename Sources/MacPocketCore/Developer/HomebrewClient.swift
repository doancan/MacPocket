import Foundation

/// Why a brew command did not do what was asked.
public enum HomebrewCommandError: Error, Equatable, Sendable, LocalizedError {
    case notInstalled
    case timedOut
    /// Stopped by the person, or the page that waited went away.
    case cancelled
    /// Another change is running in MacPocket; only one runs at a time.
    case busy(running: String)
    /// Another brew process (a terminal, another app) holds Homebrew's lock.
    case locked
    /// The step needs an administrator password and none could be asked for: an unattended run, or a system service
    /// that only `sudo brew services` changes. `command` is what the person can run themselves.
    case needsPassword(command: String)
    /// sudo refused the password three times.
    case passwordRejected
    /// This account may not use sudo, so brew cannot do the steps that need it.
    case notAdministrator
    /// Installed packages still need it; removing it would break them.
    case hasDependents([String])
    case invalidName
    case malformed
    /// brew's own last lines.
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled: String(localized: "Homebrew bulunamadı.")
        case .timedOut: String(localized: "Homebrew zamanında bitmedi; işlem durduruldu.")
        case .cancelled: String(localized: "İşlem durduruldu.")
        case .busy(let running): String(localized: "Önce süren işlem bitmeli: \(running)")
        case .locked: String(localized: "Başka bir Homebrew işlemi sürüyor (bir Terminal penceresinde olabilir). O bitince yeniden dene.")
        case .needsPassword: String(localized: "Bu adım yönetici parolası istiyor.")
        case .passwordRejected: String(localized: "Parola kabul edilmedi; adım yapılmadı.")
        case .notAdministrator: String(localized: "Bu adım yönetici izni istiyor; bu hesap yönetici değil.")
        case .hasDependents(let names):
            String(localized: "Kaldırılmadı: kurulu \(names.count) paket buna bağlı (\(names.joined(separator: ", "))).")
        case .invalidName: String(localized: "Paket adı geçerli değil.")
        case .malformed: String(localized: "Homebrew yanıtı okunamadı.")
        case .failed(let detail): detail.isEmpty ? String(localized: "Homebrew işlemi tamamlayamadı.")
            : String(localized: "Homebrew işlemi tamamlayamadı: \(detail)")
        }
    }
}

/// Reads what a finished brew command printed: the cases a person has to act on, the rest as a failure.
public enum HomebrewOutputClassifier {
    /// What sudo and brew print when a step needs a password and there is no terminal to type it into.
    static let passwordSignals = ["a terminal is required to read the password", "no tty present", "a password is required",
                                  "no askpass program", "askpass helper", "sudo: unable to read password", "no password was provided"]
    static let rejectedSignals = ["incorrect password attempt"]
    static let notAdministratorSignals = ["sudo is unavailable or disabled", "is not in the sudoers file", "is not allowed to run sudo"]
    /// Homebrew's two lock messages: the shell lock (`brew update`) and the Ruby lock on a keg or the cache.
    static let lockSignals = ["process is already running", "has already locked"]

    public static func error(status: Int32, output: String, command: String) -> HomebrewCommandError? {
        guard status != 0 else { return nil }
        let lowered = output.lowercased()
        if lockSignals.contains(where: lowered.contains) { return .locked }
        if rejectedSignals.contains(where: lowered.contains) { return .passwordRejected }
        if notAdministratorSignals.contains(where: lowered.contains) { return .notAdministrator }
        if passwordSignals.contains(where: lowered.contains) { return .needsPassword(command: command) }
        return .failed(lastError(in: output))
    }

    /// The `Error:` lines brew ended with, or the last non-empty lines; at most 600 characters.
    static func lastError(in output: String) -> String {
        let lines = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let errors = lines.filter { $0.hasPrefix("Error:") }
        let chosen = errors.isEmpty ? Array(lines.suffix(3)) : Array(errors.suffix(3))
        let text = chosen.joined(separator: "\n")
        return text.count > 600 ? String(text.suffix(600)) : text
    }
}

/// What the Homebrew tab asks brew to change. Each one runs alone (see `HomebrewOperationGate`).
public enum HomebrewOperation: Equatable, Sendable {
    public enum ServiceAction: String, Sendable { case start, stop, restart }

    case upgrade(HomebrewPackageID)
    /// From Discover, by the exact name and kind chosen there.
    case install(HomebrewPackageID)
    /// A repair `brew doctor` suggested.
    case reinstall(HomebrewPackageID)
    /// The packages the Updates list showed, by name: a bare `brew upgrade` would decide for itself what is outdated
    /// (self-updating casks, `HOMEBREW_UPGRADE_GREEDY` in a `brew.env`). Pinned packages are never passed.
    case upgradeAll([HomebrewPackageID])
    case uninstall(HomebrewPackageID)
    case pin(HomebrewPackageID)
    case unpin(HomebrewPackageID)
    case service(ServiceAction, HomebrewService)
    /// `owner/repo` from GitHub; never a URL.
    case tap(String)
    /// Refused while installed packages come from the tap; never `--force`.
    case untap(String)
    case analytics(enabled: Bool)
    /// Kegs `brew doctor` found unlinked; never `--overwrite` or `--force`.
    case link([String])
    case update
    /// Run after `brew cleanup -n` was shown and confirmed.
    case cleanup
    /// Run after `brew autoremove -n` was shown and confirmed.
    case autoremove

    /// brew's arguments, one list per brew run. Only Upgrade All has two: `--formula` and `--cask` cannot share one.
    public var steps: [[String]] {
        if case .upgradeAll(let ids) = self {
            return HomebrewPackageKind.allCases.compactMap { kind in
                let names = ids.filter { $0.kind == kind }.map(\.name)
                return names.isEmpty ? nil : ["upgrade", kind.flag] + names
            }
        }
        return [arguments]
    }

    private var arguments: [String] {
        switch self {
        case .upgrade(let id): ["upgrade", id.kind.flag, id.name]
        case .install(let id): ["install", id.kind.flag, id.name]
        case .reinstall(let id): ["reinstall", id.kind.flag, id.name]
        case .upgradeAll: []
        case .tap(let name): ["tap", name]
        case .untap(let name): ["untap", name]
        case .analytics(let enabled): ["analytics", enabled ? "on" : "off"]
        case .link(let names): ["link", "--formula"] + names
        // Never `--ignore-dependencies` or `--force`: brew refuses to break dependents, and so does MacPocket.
        case .uninstall(let id): ["uninstall", id.kind.flag, id.name]
        case .pin(let id): ["pin", id.kind.flag, id.name]
        case .unpin(let id): ["unpin", id.kind.flag, id.name]
        case .service(let action, let service): ["services", action.rawValue, service.name]
        case .update: ["update"]
        case .cleanup: ["cleanup"]
        case .autoremove: ["autoremove"]
        }
    }

    /// Long enough for a large upgrade on a slow connection; a stuck brew still ends.
    public var timeout: TimeInterval {
        switch self {
        case .upgrade, .upgradeAll, .install, .reinstall: 30 * 60
        case .update, .uninstall, .cleanup, .autoremove, .tap, .untap: 10 * 60
        case .service, .link: 2 * 60
        case .pin, .unpin, .analytics: 60
        }
    }

    /// The names it hands to brew, checked before anything runs.
    var names: [String] {
        switch self {
        case .upgrade(let id), .install(let id), .reinstall(let id), .uninstall(let id), .pin(let id), .unpin(let id): [id.name]
        case .upgradeAll(let ids): ids.map(\.name)
        case .link(let names): names
        case .service(_, let service): [service.name]
        case .update, .cleanup, .autoremove, .tap, .untap, .analytics: []
        }
    }

    /// What it changes, so only that is read again afterwards.
    public var changes: Set<HomebrewDataPart> {
        switch self {
        case .upgrade, .upgradeAll, .install, .reinstall, .uninstall, .autoremove: [.packages, .services, .summary]
        case .pin, .unpin, .link: [.packages]
        case .service: [.services]
        case .update: [.packages, .summary, .catalog]
        case .cleanup: [.summary]
        case .tap, .untap: [.packages, .configuration, .catalog]
        case .analytics: [.configuration]
        }
    }

    /// The command as a person types it, with the full path to brew; shown under Details and offered to copy.
    public func commandLine(brew: String) -> String {
        let command = steps.map { Self.commandLine(brew: brew, arguments: $0) }.joined(separator: " && ")
        if case .service(_, let service) = self, service.runsAsRoot { return "sudo " + command }
        return command
    }

    static func commandLine(brew: String, arguments: [String]) -> String {
        ([HomebrewShellWord.quoted(brew)] + arguments).joined(separator: " ")
    }
}

/// The parts of the tab that a change can make stale. `catalog` is what Discover shows: the packages brew can install.
public enum HomebrewDataPart: Hashable, Sendable { case packages, services, summary, configuration, catalog }

extension HomebrewOperation {
    /// The tap a tap or untap names, checked before anything runs.
    var tapName: String? {
        switch self {
        case .tap(let name), .untap(let name): name
        default: nil
        }
    }
}

/// One Homebrew change at a time across MacPocket: the Homebrew tab and the Applications page both take it.
/// Homebrew has its own lock too; this one turns a second click into a clear message instead of a brew error.
public actor HomebrewOperationGate {
    public static let shared = HomebrewOperationGate()

    public private(set) var running: String?

    public init() {}

    /// True when the gate was free and is now held under `label`.
    public func enter(_ label: String) -> Bool {
        guard running == nil else { return false }
        running = label
        return true
    }

    public func leave() { running = nil }
}

/// Runs brew. `Sendable`: commands run off the main thread.
public protocol HomebrewRunning: Sendable {
    /// A read-only command; the output is collected.
    func read(_ arguments: [String], timeout: TimeInterval) async throws(HomebrewCommandError) -> BoundedProcess.Result
    /// A change; the output is passed on line by line while it runs. `environment` is added to brew's own (the
    /// password helper for a change the person started).
    func change(_ arguments: [String], timeout: TimeInterval, environment: [String: String],
                onOutput: @escaping @Sendable (String) -> Void) async throws(HomebrewCommandError) -> BoundedProcess.Result
}

/// brew through `BoundedProcess`, with an environment of its own: no inherited variables and no terminal. sudo can
/// ask for a password only through the helper a change the person started adds (`HomebrewAskpass`).
public struct BrewProcessRunner: HomebrewRunning {
    public let executable: String
    private let environment: [String: String]

    public init(executable: String, environment: [String: String]) {
        self.executable = executable
        self.environment = environment
    }

    /// brew's environment. `HOMEBREW_NO_AUTO_UPDATE` only for reads: a read must not start a `brew update`, a change
    /// may. `HOMEBREW_NO_AUTOREMOVE` always: `uninstall` and `cleanup` would otherwise also remove dependencies nobody
    /// saw listed; that happens only through Autoremove, after its own dry run (`brew autoremove` ignores the
    /// variable). The person's analytics and other settings are left as they are. `cache` is the `HOMEBREW_CACHE` that
    /// Storage Location may have set for the session.
    public static func environment(executable: String, read: Bool, home: String = NSHomeDirectory(),
                                   temporaryDirectory: String = NSTemporaryDirectory(), user: String? = ProcessInfo.processInfo.environment["USER"],
                                   cache: String? = nil) -> [String: String] {
        let folder = (executable as NSString).deletingLastPathComponent
        var environment = ["PATH": "\(folder):/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home, "TMPDIR": temporaryDirectory,
                           "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
                           "HOMEBREW_NO_ENV_HINTS": "1", "NONINTERACTIVE": "1", "HOMEBREW_NO_COLOR": "1", "HOMEBREW_NO_AUTOREMOVE": "1"]
        if read { environment["HOMEBREW_NO_AUTO_UPDATE"] = "1" }
        if let user, !user.isEmpty { environment["USER"] = user }
        if let cache, cache.hasPrefix("/") { environment["HOMEBREW_CACHE"] = cache }
        return environment
    }

    public func read(_ arguments: [String], timeout: TimeInterval) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        do {
            return try await BoundedProcess.run(executable, arguments, timeout: timeout, environment: readEnvironment)
        } catch {
            throw Self.translate(error)
        }
    }

    public func change(_ arguments: [String], timeout: TimeInterval, environment added: [String: String],
                       onOutput: @escaping @Sendable (String) -> Void) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        var changing = environment.merging(added) { _, new in new }
        changing.removeValue(forKey: "HOMEBREW_NO_AUTO_UPDATE")
        do {
            return try await BoundedProcess.stream(executable, arguments, timeout: timeout, environment: changing, onOutput: onOutput)
        } catch {
            throw Self.translate(error)
        }
    }

    private var readEnvironment: [String: String] {
        var reading = environment
        reading["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        return reading
    }

    static func translate(_ error: any Error) -> HomebrewCommandError {
        switch error {
        case BoundedProcess.Failure.timedOut: .timedOut
        case BoundedProcess.Failure.cancelled, is CancellationError: .cancelled
        default: .failed(error.localizedDescription)
        }
    }
}

/// Reads Homebrew and runs one change at a time. Every change checks its names first, and removal asks brew for
/// the installed dependents at the moment it acts, whatever the list on screen said.
public struct HomebrewClient: Sendable {
    public let executable: String
    private let runner: any HomebrewRunning
    private let gate: HomebrewOperationGate
    private let modificationDate: @Sendable (String) -> Date?

    public init(executable: String, runner: any HomebrewRunning, gate: HomebrewOperationGate = .shared,
                modificationDate: @escaping @Sendable (String) -> Date? = HomebrewClient.fileModificationDate) {
        self.executable = executable
        self.runner = runner
        self.gate = gate
        self.modificationDate = modificationDate
    }

    static let readTimeout: TimeInterval = 120
    static let doctorTimeout: TimeInterval = 5 * 60

    // MARK: Reads

    /// Installed packages, outdated packages and services, read side by side.
    public func inventory() async throws(HomebrewCommandError) -> HomebrewInventory {
        async let packages = packages()
        async let outdated = outdated()
        async let services = services()
        do {
            return try await HomebrewInventory(packages: packages, outdated: outdated, services: services)
        } catch let error as HomebrewCommandError {
            throw error
        } catch {
            throw .failed(error.localizedDescription)
        }
    }

    public func packages() async throws(HomebrewCommandError) -> [HomebrewPackage] {
        let data = try await readJSON(["info", "--json=v2", "--installed"])
        do { return try HomebrewParsers.installed(data) } catch { throw .malformed }
    }

    /// Casks that update themselves are listed too (`--greedy-auto-updates`): brew can upgrade them like any other.
    /// Not `--greedy`, which adds `version :latest` casks that would always read as outdated.
    public func outdated() async throws(HomebrewCommandError) -> [HomebrewOutdatedItem] {
        let data = try await readJSON(["outdated", "--json=v2", "--greedy-auto-updates"])
        do { return try HomebrewParsers.outdated(data) } catch { throw .malformed }
    }

    public func services() async throws(HomebrewCommandError) -> [HomebrewService] {
        let data = try await readJSON(["services", "list", "--json"])
        do { return try HomebrewParsers.services(data) } catch { throw .malformed }
    }

    /// Version and folders; each of these is answered by brew's shell part, without starting Ruby.
    public func summary() async -> HomebrewSummary {
        async let version = line(["--version"])
        async let prefix = line(["--prefix"])
        async let cache = line(["--cache"])
        async let repository = line(["--repository"])
        let (versionText, prefixPath, cachePath, repositoryPath) = await (version, prefix, cache, repository)
        return HomebrewSummary(executable: executable, version: versionText.flatMap(HomebrewParsers.version), prefix: prefixPath,
                               cachePath: cachePath, lastUpdate: lastUpdate(repository: repositoryPath, cache: cachePath))
    }

    /// `brew update` fetches the repository; with the API it also downloads the package lists into the cache
    /// (`formula_names.txt` since Homebrew 7, `formula.jws.json` before).
    func lastUpdate(repository: String?, cache: String?) -> Date? {
        let lists = ["/api/formula_names.txt", "/api/formula.jws.json"].compactMap { file in cache.map { $0 + file } }
        let candidates = [repository.map { $0 + "/.git/FETCH_HEAD" }].compactMap { $0 } + lists
        return candidates.compactMap(modificationDate).max()
    }

    /// Installed formulae and casks that need `formula`, directly or not.
    public func dependents(of id: HomebrewPackageID) async throws(HomebrewCommandError) -> [String] {
        guard HomebrewNames.isValid(id.name) else { throw .invalidName }
        // `brew uses` takes a formula; a cask can only be needed by another cask, which brew checks itself.
        guard id.kind == .formula else { return [] }
        let result = try await runner.read(["uses", "--installed", "--recursive", id.name], timeout: Self.readTimeout)
        if let error = HomebrewOutputClassifier.error(status: result.status, output: result.errorOutput + result.output,
                                                      command: "brew uses") { throw error }
        return HomebrewParsers.names(result.output).filter { $0 != id.name }
    }

    /// `brew doctor` exits with 1 when it has warnings; that is a report, not a failure.
    public func doctor() async throws(HomebrewCommandError) -> HomebrewDoctorReport {
        let result = try await runner.read(["doctor"], timeout: Self.doctorTimeout)
        let text = [result.output, result.errorOutput].filter { !$0.isEmpty }.joined(separator: "\n")
        let report = HomebrewParsers.doctor(text)
        if result.status != 0, report.isHealthy {
            throw HomebrewOutputClassifier.error(status: result.status, output: text, command: "brew doctor") ?? .malformed
        }
        return report
    }

    /// Installed formulae and casks that came from `tap`, asked at the moment of an untap.
    public func packages(from tap: String) async throws(HomebrewCommandError) -> [String] {
        try await packages().filter { $0.tap?.lowercased() == tap.lowercased() }.map(\.name)
    }

    // MARK: Discover

    /// `brew search --formula` and `--cask` side by side: piped, brew prints a bare list only per kind.
    public func search(_ text: String, installed: Set<HomebrewPackageID>) async throws(HomebrewCommandError) -> HomebrewSearchResults {
        guard let query = HomebrewSearchQuery.validated(text) else { throw .invalidName }
        async let formulae = searchNames(query, kind: .formula)
        async let casks = searchNames(query, kind: .cask)
        do {
            return try await HomebrewSearchResults.make(query: query, formulae: formulae, casks: casks, installed: installed)
        } catch let error as HomebrewCommandError {
            throw error
        } catch {
            throw .failed(error.localizedDescription)
        }
    }

    private func searchNames(_ query: String, kind: HomebrewPackageKind) async throws(HomebrewCommandError) -> [String] {
        let result = try await runner.read(["search", kind.flag, query], timeout: Self.readTimeout)
        if HomebrewParsers.isEmptySearch(status: result.status, output: result.errorOutput + result.output) { return [] }
        if let error = HomebrewOutputClassifier.error(status: result.status, output: result.errorOutput + "\n" + result.output,
                                                      command: "brew search") { throw error }
        return HomebrewParsers.searchNames(result.output)
    }

    /// `brew info --json=v2` for one package, installed or not.
    public func info(_ id: HomebrewPackageID) async throws(HomebrewCommandError) -> HomebrewPackage {
        guard HomebrewNames.isValid(id.name) else { throw .invalidName }
        let data = try await readJSON(["info", "--json=v2", id.kind.flag, id.name])
        let packages: [HomebrewPackage]
        do { packages = try HomebrewParsers.installed(data) } catch { throw .malformed }
        guard let package = packages.first(where: { $0.kind == id.kind }) else { throw .malformed }
        return package
    }

    /// Every name brew can install (`brew formulae` / `brew casks`, read from brew's own lists, without Ruby), so
    /// names from elsewhere are checked before they become arguments.
    public func availableNames(_ kind: HomebrewPackageKind) async throws(HomebrewCommandError) -> Set<String> {
        Set(HomebrewParsers.names(try await readText([kind == .formula ? "formulae" : "casks"])).filter(HomebrewNames.isValid))
    }

    /// `brew info --json=v2` for many packages of one kind in one process: a list of 50 reads in about half a second,
    /// one process per name would take half a minute. One unknown name fails brew's whole answer; brew names it, so
    /// it is left out and the rest asked once more.
    public func details(_ names: [String], kind: HomebrewPackageKind) async throws(HomebrewCommandError) -> [HomebrewPackage] {
        var remaining = names.filter(HomebrewNames.isValid)
        // Each failed round removes at least one name, so this many rounds always end in an answer or an error.
        for _ in 0...remaining.count {
            guard !remaining.isEmpty else { return [] }
            let result = try await runner.read(["info", "--json=v2", kind.flag] + remaining, timeout: Self.readTimeout)
            if result.status == 0 {
                do { return try HomebrewParsers.installed(Data(result.output.utf8)).filter { $0.kind == kind } } catch { throw .malformed }
            }
            let unknown = HomebrewParsers.unknownNames(result.errorOutput + "\n" + result.output)
            guard !unknown.isEmpty, remaining.contains(where: unknown.contains) else {
                throw HomebrewOutputClassifier.error(status: result.status, output: result.errorOutput + "\n" + result.output,
                                                     command: "brew info") ?? .malformed
            }
            remaining.removeAll(where: unknown.contains)
        }
        return []
    }

    // MARK: Configuration

    public func config() async throws(HomebrewCommandError) -> HomebrewConfig {
        HomebrewConfig.parse(try await readText(["config"]))
    }

    /// Nil when brew's answer could not be read.
    public func analyticsEnabled() async throws(HomebrewCommandError) -> Bool? {
        HomebrewParsers.analyticsEnabled(try await readText(["analytics", "state"]))
    }

    public func taps() async throws(HomebrewCommandError) -> [String] {
        HomebrewParsers.taps(try await readText(["tap"]))
    }

    /// `brew bundle dump --file=-`: a Brewfile of everything installed, printed rather than written anywhere.
    public func brewfile() async throws(HomebrewCommandError) -> String {
        try await readText(["bundle", "dump", "--file=-"])
    }

    public func cleanupPreview() async throws(HomebrewCommandError) -> HomebrewCleanupPreview {
        HomebrewParsers.cleanup(try await readText(["cleanup", "-n"]))
    }

    public func autoremovePreview() async throws(HomebrewCommandError) -> [String] {
        HomebrewParsers.autoremove(try await readText(["autoremove", "-n"]))
    }

    // MARK: Changes

    /// Runs one change, passing its output on as it comes. Throws `.busy` while another change runs anywhere in
    /// MacPocket, `.needsPassword` when a step needs sudo and `environment` has no password helper (or the step is a
    /// system service), `.locked` when another brew holds Homebrew's lock.
    public func perform(_ operation: HomebrewOperation, label: String, environment: [String: String] = [:],
                        onOutput: @escaping @Sendable (String) -> Void) async throws(HomebrewCommandError) {
        guard operation.names.allSatisfy(HomebrewNames.isValid), operation.tapName.map(HomebrewNames.isTap) ?? true else { throw .invalidName }
        if case .upgradeAll(let ids) = operation, ids.isEmpty { return }
        if case .link(let names) = operation, names.isEmpty { return }
        let command = operation.commandLine(brew: executable)
        // A launch daemon is changed only by brew itself running under sudo; MacPocket does not do that.
        if case .service(_, let service) = operation, service.runsAsRoot { throw .needsPassword(command: command) }
        guard await gate.enter(label) else { throw .busy(running: await gate.running ?? label) }
        do {
            try await run(operation, command: command, environment: environment, onOutput: onOutput)
        } catch {
            await gate.leave()
            throw error
        }
        await gate.leave()
    }

    private func run(_ operation: HomebrewOperation, command: String, environment: [String: String],
                     onOutput: @escaping @Sendable (String) -> Void) async throws(HomebrewCommandError) {
        if case .uninstall(let id) = operation {
            let dependents = try await dependents(of: id)
            guard dependents.isEmpty else { throw .hasDependents(dependents) }
        }
        if case .untap(let tap) = operation {
            let installed = try await packages(from: tap)
            guard installed.isEmpty else { throw .hasDependents(installed) }
        }
        // Every step runs even when one before it failed (as brew goes on past one failing package); a stop, the
        // time limit, a lock or a password ends the run. The first failure is reported, with its own command.
        var firstFailure: HomebrewCommandError?
        for arguments in operation.steps {
            let stepCommand = operation.steps.count == 1 ? command : HomebrewOperation.commandLine(brew: executable, arguments: arguments)
            onOutput("$ " + stepCommand + "\n")
            let result = try await runner.change(arguments, timeout: operation.timeout, environment: environment, onOutput: onOutput)
            guard let error = HomebrewOutputClassifier.error(status: result.status, output: result.output, command: stepCommand) else { continue }
            guard case .failed = error else { throw error }
            firstFailure = firstFailure ?? error
        }
        if let firstFailure { throw firstFailure }
    }

    // MARK: Helpers

    private func readJSON(_ arguments: [String]) async throws(HomebrewCommandError) -> Data {
        Data(try await readText(arguments).utf8)
    }

    private func readText(_ arguments: [String]) async throws(HomebrewCommandError) -> String {
        let result = try await runner.read(arguments, timeout: Self.readTimeout)
        let command = ([executable] + arguments).joined(separator: " ")
        if let error = HomebrewOutputClassifier.error(status: result.status, output: result.errorOutput + "\n" + result.output,
                                                      command: command) { throw error }
        return result.output
    }

    private func line(_ arguments: [String]) async -> String? {
        guard let result = try? await runner.read(arguments, timeout: 30), result.status == 0 else { return nil }
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public static let fileModificationDate: @Sendable (String) -> Date? = { path in
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}

/// Shell quoting for the commands MacPocket shows to copy.
public enum HomebrewShellWord {
    /// A path as one shell word: as it is when it holds only safe characters, in single quotes otherwise.
    static func quoted(_ path: String) -> String {
        guard path.range(of: #"^[A-Za-z0-9_./@+-]+$"#, options: .regularExpression) == nil else { return path }
        return "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
