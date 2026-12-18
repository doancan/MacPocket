import Foundation
import ServiceManagement

/// Where a launchd plist lives; decides who may change it and which launchd domain it loads into.
public enum StartupScope: String, Sendable {
    /// ~/Library/LaunchAgents: the user's own, changeable without a password.
    case userAgent
    /// /Library/LaunchAgents and /Library/LaunchDaemons: installed for every user, changing them needs an
    /// administrator.
    case globalAgent, globalDaemon
    /// Inside an app bundle and registered by the app through `SMAppService`: a login item app
    /// (`Contents/Library/LoginItems`), an agent or a daemon (`Contents/Library/LaunchAgents|LaunchDaemons`).
    case appLoginItem, appAgent, appDaemon

    /// Daemons load into the `system` domain; agents, global ones included, into each user's `gui/<uid>`.
    var loadsIntoSystemDomain: Bool { self == .globalDaemon || self == .appDaemon }
}

public enum StartupClass: String, Sendable, CaseIterable, Identifiable {
    case direct, appManaged, systemManaged, readOnly
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .direct: String(localized: "Senin hesabın")
        case .appManaged: String(localized: "Uygulamaların içindekiler")
        case .systemManaged: String(localized: "Tüm kullanıcılar için")
        case .readOnly: String(localized: "Apple’a ait")
        }
    }

    public var detail: String {
        switch self {
        case .direct: String(localized: "Kendi kullanıcı klasöründeki öğeler; buradan açıp kapatabilirsin.")
        case .appManaged: String(localized: "Uygulamaların kendi paketinde taşıdığı öğeler; uygulamanın kendisinden ya da Giriş Öğeleri ayarlarından yönetilir.")
        case .systemManaged: String(localized: "Tüm kullanıcılar için kurulmuş; değiştirmek yönetici onayı ister.")
        case .readOnly: String(localized: "macOS bileşenleri; değiştirilmez.")
        }
    }
}

/// Whether launchd starts the job.
public enum StartupState: Sendable, Equatable {
    case enabled
    /// Switched off with `launchctl disable` or the plist's own `Disabled` key.
    case disabled
    /// Switched off under System Settings › Login Items › Allow in the Background.
    case notAllowed
    /// A bundled item launchd does not know: the app has not registered it, or it was switched off in Login Items.
    case notLoaded
}

public struct StartupItem: Identifiable, Sendable, Equatable {
    public var id: String { plistURL.path }
    public let label: String
    public let plistURL: URL
    public let scope: StartupScope
    public let kind: StartupClass
    /// What launchd runs: `Program`, or the first of `ProgramArguments`.
    public let program: String?
    /// The script an interpreter runs (`/bin/zsh /Users/u/job.sh` → `/Users/u/job.sh`); nil for other programs.
    public let script: String?
    public let owner: StartupOwner?
    public let runsAtLoad: Bool
    public let keepsAlive: Bool
    public let state: StartupState
    /// The program (or the script an interpreter runs) is an absolute path that no longer exists: usually an
    /// uninstalled app left the job behind. launchd keeps trying to start it.
    public let isLeftover: Bool
    /// The plist as it was when the page was read; a removal is refused if the file has changed since.
    public internal(set) var plistIdentity: FileIdentity? = nil
    /// Who signed what the job runs (`.script` when an interpreter runs a script); nil when not read.
    public internal(set) var signer: ProgramSigner? = nil

    /// The name to show: the owning app's, otherwise the launchd label.
    public var displayName: String { owner?.name ?? label }

    /// Worth a look when reviewing what starts by itself: the program is gone, its signature names nobody, or it
    /// runs from a temporary, shared or hidden folder, as adware and other unwanted jobs usually do.
    public var needsReview: Bool { isLeftover || reviewReason != nil }

    /// Why a working job deserves a look; nil when nothing stands out. A leftover has its own badge.
    public var reviewReason: String? {
        if let signer, signer.isAnonymous {
            return signer == .script
                ? String(localized: "Bir komut dosyası çalıştırıyor; komut dosyaları imzalanmaz, kimin yazdığını içeriğine bakarak anla.")
                : String(localized: "İmzası kimin yaptığını söylemiyor; tanımıyorsan incele.")
        }
        guard let path = script ?? program else { return nil }
        let unusual = Self.unusualFolders.contains { path.hasPrefix($0) } || path.split(separator: "/").dropLast().contains { $0.hasPrefix(".") }
        return unusual ? String(localized: "Geçici, paylaşılan ya da gizli bir klasörden çalışıyor; tanımıyorsan incele.") : nil
    }

    static let unusualFolders = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/var/folders/", "/private/var/folders/",
                                 "/Users/Shared/"]
}

/// Why a plist in a launchd folder could not be shown as a job. launchd skips such files too, so they are worth
/// seeing: an app often leaves them behind.
public enum StartupFileProblem: Error, Sendable, Equatable {
    /// The file could not be opened, usually because only root may read it.
    case unreadable
    /// Not a property list dictionary (empty, truncated or another format).
    case malformed
    /// No `Label`, so launchd ignores it.
    case missingLabel

    public var localizedDescription: String {
        switch self {
        case .unreadable: String(localized: "Dosya okunamadı; yalnız yönetici okuyabiliyor olabilir.")
        case .malformed: String(localized: "Dosya bozuk ya da boş; macOS bunu yüklemez.")
        case .missingLabel: String(localized: "Dosyada öğe adı (Label) yok; macOS bunu yüklemez.")
        }
    }
}

public struct UnreadableStartupFile: Identifiable, Sendable, Equatable {
    public var id: String { url.path }
    public let url: URL
    public let scope: StartupScope
    public let problem: StartupFileProblem
    /// The file as it was when the page was read; a removal is refused if it has changed since.
    public internal(set) var identity: FileIdentity? = nil
}

/// `launchctl print-disabled` overrides: label → disabled. A label set to `enabled` overrides the plist's
/// `Disabled` key, so both values matter.
public struct LaunchdOverrides: Sendable, Equatable {
    public var user: [String: Bool]
    public var system: [String: Bool]

    public init(user: [String: Bool] = [:], system: [String: Bool] = [:]) {
        self.user = user
        self.system = system
    }

    func isDisabled(_ label: String, scope: StartupScope) -> Bool? {
        scope.loadsIntoSystemDomain ? system[label] : user[label]
    }
}

/// The Login Items › Allow in the Background state of a legacy launchd plist (`SMAppService.statusForLegacyPlist`).
public protocol LegacyPlistStatusReading: Sendable {
    func status(ofLegacyPlist url: URL) -> LoginItemStatus
}

public struct ServiceManagementLegacyPlistStatus: LegacyPlistStatusReading {
    public init() {}

    public func status(ofLegacyPlist url: URL) -> LoginItemStatus {
        switch SMAppService.statusForLegacyPlist(at: url) {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notRegistered: .notRegistered
        case .notFound: .notFound
        @unknown default: .unknown
        }
    }
}

/// launchd jobs that start by themselves (login or boot). Reading only: nothing here changes a job.
public enum StartupItems {
    public typealias Execute = @Sendable (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) async throws -> BoundedProcess.Result

    public static let systemExecute: Execute = { path, arguments, timeout in
        try await BoundedProcess.run(path, arguments, timeout: timeout)
    }

    static let launchctl = "/bin/launchctl"
    static let launchctlTimeout: TimeInterval = 5
    /// Shells and script runners whose first file argument is the real job.
    static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish",
                                            "python", "python3", "perl", "ruby", "node", "osascript", "env"]

    /// What `parse` needs besides the file: launchd's overrides, Login Items' state and the installed apps.
    public struct Context: Sendable {
        public let overrides: LaunchdOverrides
        public let status: any LegacyPlistStatusReading
        public let owners: StartupOwnerResolver
        /// True only when the path is known not to exist; see `StartupItems.pathIsMissing`.
        public let pathIsMissing: @Sendable (String) -> Bool
        /// Reads a program's code signature.
        public let signer: @Sendable (String) -> ProgramSigner

        public init(overrides: LaunchdOverrides, status: any LegacyPlistStatusReading, owners: StartupOwnerResolver,
                    pathIsMissing: @escaping @Sendable (String) -> Bool = { StartupItems.pathIsMissing($0) },
                    signer: @escaping @Sendable (String) -> ProgramSigner = { ProgramSignatureReader.read(path: $0) }) {
            self.overrides = overrides
            self.status = status
            self.owners = owners
            self.pathIsMissing = pathIsMissing
            self.signer = signer
        }
    }

    public static func directories(home: URL) -> [(URL, StartupScope)] {
        [(home.appendingPathComponent("Library/LaunchAgents", isDirectory: true), .userAgent),
         (URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true), .globalAgent),
         (URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true), .globalDaemon)]
    }

    public static func parse(_ data: Data, url: URL, scope: StartupScope, context: Context,
                             identity: FileIdentity? = nil) throws(StartupFileProblem) -> StartupItem {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw .malformed
        }
        guard let label = plist["Label"] as? String, !label.isEmpty else { throw .missingLabel }
        let arguments = plist["ProgramArguments"] as? [String] ?? []
        let program = (plist["Program"] as? String) ?? arguments.first
        let kind: StartupClass = label.hasPrefix("com.apple.") ? .readOnly : (scope == .userAgent ? .direct : .systemManaged)
        let associated = plist["AssociatedBundleIdentifiers"] as? [String] ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
        let script = script(program: program, arguments: Array(arguments.dropFirst()))
        var item = StartupItem(label: label, plistURL: url, scope: scope, kind: kind, program: program, script: script,
                           owner: context.owners.owner(label: label, associatedBundleIDs: associated, program: program),
                           runsAtLoad: plist["RunAtLoad"] as? Bool ?? false, keepsAlive: keepsAlive(plist["KeepAlive"]),
                           state: state(label: label, url: url, scope: scope, disabledInPlist: plist["Disabled"] as? Bool ?? false,
                                        context: context),
                           isLeftover: isMissing(program, context: context) || isMissing(script, context: context),
                           plistIdentity: identity)
        item.signer = signer(of: item, context: context)
        return item
    }

    /// The script, not the interpreter that runs it, is what a reviewer needs to judge; scripts carry no signature.
    /// A missing program or a bare name looked up on launchd's PATH is not read.
    static func signer(of item: StartupItem, context: Context) -> ProgramSigner? {
        if item.script != nil { return .script }
        guard let program = item.program, program.hasPrefix("/"), !item.isLeftover else { return nil }
        return context.signer(program)
    }

    /// A `KeepAlive` dictionary (restart on crash, on a path…) also keeps the job running.
    static func keepsAlive(_ value: Any?) -> Bool {
        switch value {
        case let flag as Bool: flag
        case is [String: Any]: true
        default: false
        }
    }

    /// Only absolute paths are checked; a bare name is looked up on launchd's PATH.
    static func isMissing(_ path: String?, context: Context) -> Bool {
        guard let path, path.hasPrefix("/") else { return false }
        return context.pathIsMissing(path)
    }

    /// Home folders macOS guards with a privacy prompt; looking inside them could ask the user for access, so a
    /// program there is never called a leftover.
    static let privacyProtectedFolders = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Pictures", "Movies", "Music",
                                          "Library/Containers", "Library/Group Containers"]

    /// A path is missing only when `lstat` says it does not exist (ENOENT, ENOTDIR). A folder that can't be read,
    /// or a disk that isn't attached, is not proof that an app was removed.
    public static func pathIsMissing(_ path: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        if privacyProtectedFolders.contains(where: { path.hasPrefix(home.appendingPathComponent($0).path + "/") }) { return false }
        if path.hasPrefix("/Volumes/") { return false }
        var info = stat()
        guard lstat(path, &info) != 0 else { return false }
        return errno == ENOENT || errno == ENOTDIR
    }

    /// Login Items' "not allowed" stops the job whatever launchd says; otherwise launchctl's override wins over
    /// the plist's own `Disabled` key. Only `.enabled` and `.requiresApproval` carry information: an item macOS
    /// does not track comes back as not found or not registered.
    static func state(label: String, url: URL, scope: StartupScope, disabledInPlist: Bool, context: Context) -> StartupState {
        if context.status.status(ofLegacyPlist: url) == .requiresApproval { return .notAllowed }
        let disabled = context.overrides.isDisabled(label, scope: scope) ?? disabledInPlist
        return disabled ? .disabled : .enabled
    }

    /// The script is the interpreter's first argument; `env` first names the interpreter. Any option before it
    /// means no script is reported: some run inline code (`-c`, `-lc`, `-e`) and others take a value
    /// (`perl -I dir x.pl`, `node --require m y.js`) that would pass for the script, and telling them apart
    /// needs each interpreter's option list. Missing a leftover is better than flagging a working job.
    static func script(program: String?, arguments: [String]) -> String? {
        guard let program, let first = arguments.first, !first.hasPrefix("-") else { return nil }
        let name = (program as NSString).lastPathComponent
        guard interpreters.contains(name) else { return nil }
        if name == "env" { return script(program: first, arguments: Array(arguments.dropFirst())) }
        return first.hasPrefix("/") ? first : nil
    }

    /// `launchctl print-disabled` lines: `"label" => disabled|enabled` (older systems print `true|false`).
    public static func parseOverrides(_ output: String) -> [String: Bool] {
        var overrides: [String: Bool] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let label = parts[0].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"")))
            guard !label.isEmpty else { continue }
            switch parts[1].trimmingCharacters(in: .whitespaces) {
            case "disabled", "true": overrides[label] = true
            case "enabled", "false": overrides[label] = false
            default: continue
            }
        }
        return overrides
    }

    public struct ScanResult: Sendable, Equatable {
        public let items: [StartupItem]
        public let unreadable: [UnreadableStartupFile]
    }

    public static func scan(directories: [(URL, StartupScope)], context: Context) -> ScanResult {
        var items: [StartupItem] = []
        var unreadable: [UnreadableStartupFile] = []
        for (directory, scope) in directories {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names.sorted() where name.hasSuffix(".plist") {
                let url = directory.appendingPathComponent(name)
                let identity = try? FileIdentity.read(url)
                do throws(StartupFileProblem) {
                    guard let data = try? Data(contentsOf: url) else { throw StartupFileProblem.unreadable }
                    items.append(try parse(data, url: url, scope: scope, context: context, identity: identity))
                } catch {
                    unreadable.append(UnreadableStartupFile(url: url, scope: scope, problem: error, identity: identity))
                }
            }
        }
        return ScanResult(items: sorted(items), unreadable: unreadable)
    }

    /// By class (yours first), then by the name shown.
    static func sorted(_ items: [StartupItem]) -> [StartupItem] {
        let order = Dictionary(uniqueKeysWithValues: StartupClass.allCases.enumerated().map { ($1, $0) })
        return items.sorted { lhs, rhs in
            let (l, r) = (order[lhs.kind, default: 0], order[rhs.kind, default: 0])
            return l == r ? lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending : l < r
        }
    }

    public struct Snapshot: Sendable {
        public let items: [StartupItem]
        public let unreadable: [UnreadableStartupFile]
        /// False when launchctl could not be read for a domain: enabled/disabled is then only what the plists and
        /// Login Items say.
        public let stateKnown: Bool

        public init(items: [StartupItem], unreadable: [UnreadableStartupFile], stateKnown: Bool) {
            self.items = items
            self.unreadable = unreadable
            self.stateKnown = stateKnown
        }
    }

    public static func load(home: URL = FileManager.default.homeDirectoryForCurrentUser, uid: uid_t = getuid(),
                            directories: [(URL, StartupScope)]? = nil, execute: @escaping Execute = systemExecute,
                            status: any LegacyPlistStatusReading = ServiceManagementLegacyPlistStatus(),
                            applications: @Sendable () async -> [InstalledApplication] = installedApplications) async -> Snapshot {
        async let user = overrides(domain: "gui/\(uid)", execute: execute)
        async let system = overrides(domain: "system", execute: execute)
        let (userOverrides, systemOverrides) = await (user, system)
        let installed = await applications()
        let overrides = LaunchdOverrides(user: userOverrides ?? [:], system: systemOverrides ?? [:])
        let context = Context(overrides: overrides, status: status, owners: StartupOwnerResolver(applications: installed))
        let folders = directories ?? Self.directories(home: home)
        let (result, bundled) = await Task.detached { (scan(directories: folders, context: context), bundledCandidates(in: installed)) }.value
        let registered = await registeredStates(bundled.candidates, uid: uid, overrides: overrides, execute: execute, context: context)
        return Snapshot(items: sorted(result.items + registered.items), unreadable: result.unreadable + bundled.unreadable,
                        stateKnown: userOverrides != nil && systemOverrides != nil && registered.answered)
    }

    /// The overrides of one launchd domain, or nil when launchctl could not be read.
    static func overrides(domain: String, execute: Execute) async -> [String: Bool]? {
        do {
            let result = try await execute(launchctl, ["print-disabled", domain], launchctlTimeout)
            return result.status == 0 ? parseOverrides(result.output) : nil
        } catch {
            return nil
        }
    }

    /// Installed apps name the jobs they own. Without them the page still works and shows launchd labels.
    public static let installedApplications: @Sendable () async -> [InstalledApplication] = {
        (try? await ApplicationInventory().scan()) ?? []
    }
}
