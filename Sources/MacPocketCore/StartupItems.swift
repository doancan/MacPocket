import Foundation
import ServiceManagement

/// Where a launchd plist lives; decides who may change it and which launchd domain it loads into.
public enum StartupScope: String, Sendable {
    /// ~/Library/LaunchAgents: the user's own, changeable without a password.
    case userAgent
    /// /Library/LaunchAgents and /Library/LaunchDaemons: installed for every user, changing them needs an
    /// administrator.
    case globalAgent, globalDaemon

    /// Daemons load into the `system` domain; agents, global ones included, into each user's `gui/<uid>`.
    var loadsIntoSystemDomain: Bool { self == .globalDaemon }
}

public enum StartupClass: String, Sendable, CaseIterable, Identifiable {
    case direct, systemManaged, readOnly
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .direct: String(localized: "Senin hesabın")
        case .systemManaged: String(localized: "Yönetici gerektirir")
        case .readOnly: String(localized: "Apple’a ait")
        }
    }

    public var detail: String {
        switch self {
        case .direct: String(localized: "Kendi kullanıcı klasöründeki öğeler; Giriş Öğeleri ayarlarından açıp kapatabilirsin.")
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

    /// The name to show: the owning app's, otherwise the launchd label.
    public var displayName: String { owner?.name ?? label }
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

        public init(overrides: LaunchdOverrides, status: any LegacyPlistStatusReading, owners: StartupOwnerResolver) {
            self.overrides = overrides
            self.status = status
            self.owners = owners
        }
    }

    public static func directories(home: URL) -> [(URL, StartupScope)] {
        [(home.appendingPathComponent("Library/LaunchAgents", isDirectory: true), .userAgent),
         (URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true), .globalAgent),
         (URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true), .globalDaemon)]
    }

    public static func parse(_ data: Data, url: URL, scope: StartupScope, context: Context) throws(StartupFileProblem) -> StartupItem {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw .malformed
        }
        guard let label = plist["Label"] as? String, !label.isEmpty else { throw .missingLabel }
        let arguments = plist["ProgramArguments"] as? [String] ?? []
        let program = (plist["Program"] as? String) ?? arguments.first
        let keepsAlive: Bool = switch plist["KeepAlive"] {
        case let flag as Bool: flag
        case is [String: Any]: true
        default: false
        }
        let kind: StartupClass = label.hasPrefix("com.apple.") ? .readOnly : (scope == .userAgent ? .direct : .systemManaged)
        let associated = plist["AssociatedBundleIdentifiers"] as? [String] ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
        return StartupItem(label: label, plistURL: url, scope: scope, kind: kind, program: program,
                           script: script(program: program, arguments: Array(arguments.dropFirst())),
                           owner: context.owners.owner(label: label, associatedBundleIDs: associated, program: program),
                           runsAtLoad: plist["RunAtLoad"] as? Bool ?? false, keepsAlive: keepsAlive,
                           state: state(label: label, url: url, scope: scope, disabledInPlist: plist["Disabled"] as? Bool ?? false,
                                        context: context))
    }

    /// Login Items' "not allowed" stops the job whatever launchd says; otherwise launchctl's override wins over
    /// the plist's own `Disabled` key. Only `.enabled` and `.requiresApproval` carry information: an item macOS
    /// does not track comes back as not found or not registered.
    static func state(label: String, url: URL, scope: StartupScope, disabledInPlist: Bool, context: Context) -> StartupState {
        if context.status.status(ofLegacyPlist: url) == .requiresApproval { return .notAllowed }
        let disabled = context.overrides.isDisabled(label, scope: scope) ?? disabledInPlist
        return disabled ? .disabled : .enabled
    }

    static func script(program: String?, arguments: [String]) -> String? {
        guard let program, interpreters.contains((program as NSString).lastPathComponent) else { return nil }
        for argument in arguments {
            if argument == "-c" || argument == "-e" { return nil }
            if argument.hasPrefix("-") { continue }
            if argument.contains("/") { return argument }
        }
        return nil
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
                do throws(StartupFileProblem) {
                    guard let data = try? Data(contentsOf: url) else { throw StartupFileProblem.unreadable }
                    items.append(try parse(data, url: url, scope: scope, context: context))
                } catch {
                    unreadable.append(UnreadableStartupFile(url: url, scope: scope, problem: error))
                }
            }
        }
        let order = Dictionary(uniqueKeysWithValues: StartupClass.allCases.enumerated().map { ($1, $0) })
        let sorted = items.sorted { lhs, rhs in
            let (l, r) = (order[lhs.kind, default: 0], order[rhs.kind, default: 0])
            return l == r ? lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending : l < r
        }
        return ScanResult(items: sorted, unreadable: unreadable)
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
                            directories: [(URL, StartupScope)]? = nil, execute: Execute = systemExecute,
                            status: any LegacyPlistStatusReading = ServiceManagementLegacyPlistStatus(),
                            applications: @Sendable () async -> [InstalledApplication] = installedApplications) async -> Snapshot {
        async let user = overrides(domain: "gui/\(uid)", execute: execute)
        async let system = overrides(domain: "system", execute: execute)
        let (userOverrides, systemOverrides) = await (user, system)
        let context = Context(overrides: LaunchdOverrides(user: userOverrides ?? [:], system: systemOverrides ?? [:]),
                              status: status, owners: StartupOwnerResolver(applications: await applications()))
        let folders = directories ?? Self.directories(home: home)
        let result = await Task.detached { scan(directories: folders, context: context) }.value
        return Snapshot(items: result.items, unreadable: result.unreadable, stateKnown: userOverrides != nil && systemOverrides != nil)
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
