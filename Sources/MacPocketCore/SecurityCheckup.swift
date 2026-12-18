import Foundation

// Güvenlik Durumu: the protections of this Mac, read with macOS's own tools and files. Everything here only reads;
// nothing needs root and no setting is changed. A reading that fails, times out or says something unexpected is
// `nil`, which the page shows as unknown, never as good.

/// How a check came out.
public enum SecurityStatus: Sendable, Equatable {
    case good, attention, unknown
}

/// The checks on the page, in page order.
public enum SecurityCheckID: String, CaseIterable, Identifiable, Sendable {
    case fileVault, systemIntegrity, gatekeeper, firewall
    case automaticUpdates, xprotect
    case remoteLogin, screenSharing, remoteManagement, fileSharing
    case timeMachine
    case helper

    public var id: String { rawValue }

    /// The System Settings pane that holds the setting; nil where there is none (System Integrity Protection is
    /// changed only from Recovery) or where the app opens it another way (the helper's Login Items).
    public var settingsURL: URL? {
        let pane: String? = switch self {
        case .fileVault: "com.apple.preference.security?FileVault"
        case .gatekeeper: "com.apple.preference.security?Security"
        case .firewall: "com.apple.Network-Settings.extension?firewall"
        case .automaticUpdates, .xprotect: "com.apple.Software-Update-Settings.extension"
        case .remoteLogin: "com.apple.Sharing-Settings.extension?Services_RemoteLogin"
        case .screenSharing: "com.apple.Sharing-Settings.extension?Services_ScreenSharing"
        case .remoteManagement: "com.apple.Sharing-Settings.extension?Services_ARDService"
        case .fileSharing: "com.apple.Sharing-Settings.extension?Services_PersonalFileSharing"
        case .timeMachine: "com.apple.Time-Machine-Settings.extension"
        case .systemIntegrity, .helper: nil
        }
        return pane.flatMap { URL(string: "x-apple.systempreferences:" + $0) }
    }
}

public enum FileVaultState: Sendable, Equatable {
    case on, off, encrypting, decrypting
}

public enum SystemIntegrityState: Sendable, Equatable {
    case enabled, disabled
    /// Some protections were turned off one by one (`csrutil enable --without …`).
    case custom
}

public struct FirewallState: Sendable, Equatable {
    public var enabled: Bool
    /// "Block all incoming connections".
    public var blocksAll: Bool
    /// nil when the stealth line was missing or unreadable.
    public var stealth: Bool?

    public init(enabled: Bool, blocksAll: Bool = false, stealth: Bool?) {
        self.enabled = enabled
        self.blocksAll = blocksAll
        self.stealth = stealth
    }
}

/// Software Update › Automatic Updates. A key that is not in the preferences file has macOS's default.
public struct UpdateSettings: Sendable, Equatable {
    public var checks: Bool
    public var downloads: Bool
    public var installsMacOS: Bool
    /// "Install Security Responses and system files".
    public var installsSecurityResponses: Bool
    /// XProtect and other security data (`ConfigDataInstall`).
    public var installsSecurityData: Bool

    public init(checks: Bool = true, downloads: Bool = true, installsMacOS: Bool = false,
                installsSecurityResponses: Bool = true, installsSecurityData: Bool = true) {
        self.checks = checks
        self.downloads = downloads
        self.installsMacOS = installsMacOS
        self.installsSecurityResponses = installsSecurityResponses
        self.installsSecurityData = installsSecurityData
    }
}

public struct XProtectInfo: Sendable, Equatable {
    public var version: String
    public var installed: Date?

    public init(version: String, installed: Date?) {
        self.version = version
        self.installed = installed
    }
}

public enum RemoteService: String, CaseIterable, Sendable {
    case remoteLogin, screenSharing, remoteManagement, fileSharing

    /// The system launchd job that is loaded exactly while the service is on. Remote Management has none of its
    /// own (`SecurityCheckup.remoteManagementOn`).
    var systemLabel: String? {
        switch self {
        case .remoteLogin: "com.openssh.sshd"
        case .screenSharing: "com.apple.screensharing"
        case .fileSharing: "com.apple.smbd"
        case .remoteManagement: nil
        }
    }
}

public struct TimeMachineDestination: Sendable, Equatable {
    public var name: String
    public var isNetwork: Bool

    public init(name: String, isNetwork: Bool) {
        self.name = name
        self.isNetwork = isNetwork
    }
}

public struct TimeMachineState: Sendable, Equatable {
    public var destinations: [TimeMachineDestination]
    /// nil when the Time Machine preferences could not be read (they need Full Disk Access).
    public var automaticBackups: Bool?
    /// The newest completed backup; nil when unknown or when there is none yet (`backupHistoryKnown` tells which).
    public var lastBackup: Date?
    public var backupHistoryKnown: Bool
    /// False when the Time Machine preferences could not be read at all: macOS keeps them behind Full Disk Access.
    public var preferencesRead: Bool
    public var running: Bool

    public init(destinations: [TimeMachineDestination], automaticBackups: Bool? = nil, lastBackup: Date? = nil,
                backupHistoryKnown: Bool = false, preferencesRead: Bool = false, running: Bool = false) {
        self.destinations = destinations
        self.automaticBackups = automaticBackups
        self.lastBackup = lastBackup
        self.backupHistoryKnown = backupHistoryKnown
        self.preferencesRead = preferencesRead
        self.running = running
    }
}

/// MacPocket's privileged helper (fan control), as ServiceManagement reports it.
public enum HelperState: Sendable, Equatable {
    case notInstalled, needsApproval, enabled
}

/// Everything the page shows; each reading is nil when it could not be read.
public struct SecuritySnapshot: Sendable, Equatable {
    public var fileVault: FileVaultState?
    public var systemIntegrity: SystemIntegrityState?
    public var gatekeeperEnabled: Bool?
    public var firewall: FirewallState?
    public var updates: UpdateSettings?
    public var xprotect: XProtectInfo?
    /// A service missing from the dictionary is unknown.
    public var remote: [RemoteService: Bool]
    public var timeMachine: TimeMachineState?
    public var helper: HelperState?
    public var checkedAt: Date

    public init(fileVault: FileVaultState? = nil, systemIntegrity: SystemIntegrityState? = nil, gatekeeperEnabled: Bool? = nil,
                firewall: FirewallState? = nil, updates: UpdateSettings? = nil, xprotect: XProtectInfo? = nil,
                remote: [RemoteService: Bool] = [:], timeMachine: TimeMachineState? = nil, helper: HelperState? = nil,
                checkedAt: Date) {
        self.fileVault = fileVault
        self.systemIntegrity = systemIntegrity
        self.gatekeeperEnabled = gatekeeperEnabled
        self.firewall = firewall
        self.updates = updates
        self.xprotect = xprotect
        self.remote = remote
        self.timeMachine = timeMachine
        self.helper = helper
        self.checkedAt = checkedAt
    }

    /// A backup older than this asks for attention.
    public static let backupAgeLimit: TimeInterval = 7 * 86_400
    /// XProtect usually updates every few weeks; one this old means its updates are not arriving.
    public static let xprotectAgeLimit: TimeInterval = 60 * 86_400

    public func status(_ check: SecurityCheckID) -> SecurityStatus {
        switch check {
        case .fileVault: fileVault.map { $0 == .on || $0 == .encrypting ? .good : .attention } ?? .unknown
        case .systemIntegrity: systemIntegrity.map { $0 == .enabled ? .good : .attention } ?? .unknown
        case .gatekeeper: gatekeeperEnabled.map { $0 ? .good : .attention } ?? .unknown
        case .firewall: firewall.map { $0.enabled ? .good : .attention } ?? .unknown
        case .automaticUpdates:
            updates.map { $0.checks && $0.installsSecurityResponses && $0.installsSecurityData ? .good : .attention } ?? .unknown
        case .xprotect: xprotectStatus
        case .remoteLogin: remoteStatus(.remoteLogin)
        case .screenSharing: remoteStatus(.screenSharing)
        case .remoteManagement: remoteStatus(.remoteManagement)
        case .fileSharing: remoteStatus(.fileSharing)
        case .timeMachine: timeMachineStatus
        case .helper: helper.map { $0 == .needsApproval ? .attention : .good } ?? .unknown
        }
    }

    public var attentionCount: Int { SecurityCheckID.allCases.filter { status($0) == .attention }.count }

    /// True when XProtect's last update is older than the limit.
    public var xprotectIsStale: Bool {
        guard let installed = xprotect?.installed else { return false }
        return checkedAt.timeIntervalSince(installed) > Self.xprotectAgeLimit
    }

    /// True when the newest backup is older than the limit.
    public var backupIsOld: Bool {
        guard let last = timeMachine?.lastBackup else { return false }
        return checkedAt.timeIntervalSince(last) > Self.backupAgeLimit
    }

    /// Time Machine has a destination but its preferences, which hold the backup history, could not be read:
    /// granting Full Disk Access is the way to a known state.
    public var backupHistoryNeedsFullDiskAccess: Bool {
        guard let timeMachine, !timeMachine.destinations.isEmpty, timeMachine.lastBackup == nil else { return false }
        return !timeMachine.preferencesRead
    }

    private var xprotectStatus: SecurityStatus {
        if updates?.installsSecurityData == false { return .attention }
        guard xprotect != nil else { return .unknown }
        return xprotectIsStale ? .attention : .good
    }

    private func remoteStatus(_ service: RemoteService) -> SecurityStatus {
        remote[service].map { $0 ? .attention : .good } ?? .unknown
    }

    private var timeMachineStatus: SecurityStatus {
        guard let timeMachine else { return .unknown }
        if timeMachine.destinations.isEmpty || timeMachine.automaticBackups == false { return .attention }
        if timeMachine.lastBackup == nil { return timeMachine.backupHistoryKnown ? .attention : .unknown }
        return backupIsOld ? .attention : .good
    }
}

// MARK: - Parsing

public enum SecurityCheckup {
    /// `fdesetup status`.
    public static func fileVault(_ output: String) -> FileVaultState? {
        if output.contains("Encryption in progress") { return .encrypting }
        if output.contains("Decryption in progress") { return .decrypting }
        if output.contains("FileVault is On") { return .on }
        if output.contains("FileVault is Off") { return .off }
        return nil
    }

    /// `csrutil status`.
    public static func systemIntegrity(_ output: String) -> SystemIntegrityState? {
        guard let line = output.split(separator: "\n").first(where: { $0.contains("System Integrity Protection status:") }) else { return nil }
        if line.contains("Custom Configuration") { return .custom }
        if line.contains("status: enabled") { return .enabled }
        if line.contains("status: disabled") { return .disabled }
        return nil
    }

    /// `spctl --status`.
    public static func gatekeeper(_ output: String) -> Bool? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("assessments enabled") { return true }
        if text.hasPrefix("assessments disabled") { return false }
        return nil
    }

    /// `socketfilterfw --getglobalstate --getstealthmode`. State 1 is on, 2 is on and blocking every incoming
    /// connection, 0 is off.
    public static func firewall(_ output: String) -> FirewallState? {
        let lines = output.split(separator: "\n")
        guard let global = lines.first(where: { $0.hasPrefix("Firewall is ") }) else { return nil }
        let state = global.firstRange(of: "(State = ").map { Int(global[$0.upperBound...].prefix { $0.isNumber }) } ?? nil
        let enabled: Bool
        if let state {
            enabled = state > 0
        } else if global.hasPrefix("Firewall is enabled") || global.hasPrefix("Firewall is blocking") {
            enabled = true
        } else if global.hasPrefix("Firewall is disabled") {
            enabled = false
        } else {
            return nil
        }
        let stealthLine = lines.first { $0.contains("stealth mode is") }
        let stealth: Bool? = stealthLine.flatMap { line in
            if line.hasSuffix("is on") { return true }
            if line.hasSuffix("is off") { return false }
            return nil
        }
        return FirewallState(enabled: enabled, blocksAll: state == 2, stealth: stealth)
    }

    /// `/Library/Preferences/com.apple.SoftwareUpdate.plist`.
    public static func updateSettings(_ data: Data) -> UpdateSettings? {
        guard let values = dictionary(data) else { return nil }
        let defaults = UpdateSettings()
        func flag(_ key: String, _ fallback: Bool) -> Bool { (values[key] as? Bool) ?? fallback }
        return UpdateSettings(checks: flag("AutomaticCheckEnabled", defaults.checks),
                              downloads: flag("AutomaticDownload", defaults.downloads),
                              installsMacOS: flag("AutomaticallyInstallMacOSUpdates", defaults.installsMacOS),
                              installsSecurityResponses: flag("CriticalUpdateInstall", defaults.installsSecurityResponses),
                              installsSecurityData: flag("ConfigDataInstall", defaults.installsSecurityData))
    }

    /// `xprotect version`: "Version: 5377 Installed: 2026-11-20 21:49:52 +0000".
    public static func xprotect(_ output: String) -> XProtectInfo? {
        guard let versionRange = output.firstRange(of: "Version: ") else { return nil }
        let version = output[versionRange.upperBound...].prefix { !$0.isWhitespace }
        guard !version.isEmpty else { return nil }
        var installed: Date?
        if let installedRange = output.firstRange(of: "Installed: ") {
            let text = output[installedRange.upperBound...].prefix { $0 != "\n" }.trimmingCharacters(in: .whitespaces)
            installed = xprotectDateFormatter.date(from: text)
        }
        return XProtectInfo(version: String(version), installed: installed)
    }

    private static let xprotectDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter
    }()

    /// The labels in the `services` block of `launchctl print system`: the jobs loaded in the system domain. Other
    /// blocks (endpoints) repeat labels and are skipped. nil when the block is missing.
    public static func loadedSystemServices(_ output: String) -> Set<String>? {
        var labels = Set<String>()
        var inServices = false, found = false
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inServices {
                if trimmed == "services = {" { inServices = true; found = true }
                continue
            }
            if trimmed == "}" { break }
            if let label = trimmed.split(whereSeparator: \.isWhitespace).last { labels.insert(String(label)) }
        }
        return found ? labels : nil
    }

    /// Whether the Sharing services are on: a service is on while its job is loaded in the system domain.
    public static func remoteServices(systemServices: Set<String>?, remoteManagement: Bool?) -> [RemoteService: Bool] {
        var result: [RemoteService: Bool] = [:]
        if let systemServices {
            for service in RemoteService.allCases {
                if let label = service.systemLabel { result[service] = systemServices.contains(label) }
            }
        }
        result[.remoteManagement] = remoteManagement
        return result
    }

    /// Remote Management is on when its marker file says so (Sharing writes `enabled` into
    /// `RemoteManagement.launchd`) or its agent runs in the user's session (`launchctl print gui/<uid>/…`).
    public static func remoteManagementOn(marker: String?, agent: String?) -> Bool? {
        if marker?.trimmingCharacters(in: .whitespacesAndNewlines) == "enabled" { return true }
        guard let agent else { return nil }
        guard let stateLine = agent.split(separator: "\n").first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("state = ") }) else {
            return nil
        }
        return stateLine.trimmingCharacters(in: .whitespaces) == "state = running"
    }

    /// `tmutil destinationinfo -X`: an empty dictionary means no destination.
    public static func timeMachineDestinations(_ data: Data) -> [TimeMachineDestination]? {
        guard let values = dictionary(data) else { return nil }
        let entries = values["Destinations"] as? [[String: Any]] ?? []
        return entries.map { entry in
            TimeMachineDestination(name: (entry["Name"] as? String) ?? (entry["URL"] as? String) ?? "",
                                   isNetwork: (entry["Kind"] as? String) == "Network")
        }
    }

    /// `tmutil status -X`.
    public static func timeMachineRunning(_ data: Data) -> Bool? {
        guard let values = dictionary(data) else { return nil }
        if let running = values["Running"] as? Bool { return running }
        return (values["Running"] as? Int).map { $0 != 0 }
    }

    /// `/Library/Preferences/com.apple.TimeMachine.plist`: whether automatic backups are on and the newest
    /// completed backup over all destinations. History is known when at least one destination lists its backups.
    public static func timeMachinePreferences(_ data: Data) -> (automaticBackups: Bool?, lastBackup: Date?, historyKnown: Bool)? {
        guard let values = dictionary(data) else { return nil }
        let destinations = values["Destinations"] as? [[String: Any]] ?? []
        let histories = destinations.compactMap { $0["SnapshotDates"] as? [Date] }
        return (values["AutoBackup"] as? Bool, histories.flatMap { $0 }.max(), !histories.isEmpty)
    }

    private static func dictionary(_ data: Data) -> [String: Any]? {
        try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}

// MARK: - Loading

extension SecurityCheckup {
    public typealias Execute = StartupItems.Execute
    /// Reads a file's bytes; nil when it is missing or unreadable.
    public typealias ReadFile = @Sendable (_ path: String) -> Data?

    static let softwareUpdatePreferences = "/Library/Preferences/com.apple.SoftwareUpdate.plist"
    static let timeMachinePreferencesPath = "/Library/Preferences/com.apple.TimeMachine.plist"
    static let remoteManagementMarker = "/Library/Application Support/Apple/Remote Desktop/RemoteManagement.launchd"
    static let commandTimeout: TimeInterval = 10

    public static let systemReadFile: ReadFile = { path in FileManager.default.contents(atPath: path) }

    /// Reads every check at once; the helper's state comes from the app, which owns its registration.
    public static func load(execute: @escaping Execute = StartupItems.systemExecute, readFile: @escaping ReadFile = systemReadFile,
                            uid: uid_t = getuid(), helper: HelperState?, now: @escaping @Sendable () -> Date = Date.init) async -> SecuritySnapshot {
        @Sendable func output(_ path: String, _ arguments: [String]) async -> String? {
            guard let result = try? await execute(path, arguments, commandTimeout) else { return nil }
            return result.output
        }
        async let fileVault = output("/usr/bin/fdesetup", ["status"])
        async let integrity = output("/usr/bin/csrutil", ["status"])
        async let gatekeeper = output("/usr/sbin/spctl", ["--status"])
        async let firewall = output("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate", "--getstealthmode"])
        async let xprotect = output("/usr/bin/xprotect", ["version"])
        async let system = output("/bin/launchctl", ["print", "system"])
        async let agent = output("/bin/launchctl", ["print", "gui/\(uid)/com.apple.RemoteDesktop.agent"])
        async let timeMachine = loadTimeMachine(execute: execute, readFile: readFile)
        let remoteManagement = remoteManagementOn(marker: readFile(remoteManagementMarker).map { String(decoding: $0, as: UTF8.self) },
                                                  agent: await agent)
        return SecuritySnapshot(fileVault: await fileVault.flatMap(Self.fileVault),
                                systemIntegrity: await integrity.flatMap(systemIntegrity),
                                gatekeeperEnabled: await gatekeeper.flatMap(Self.gatekeeper),
                                firewall: await firewall.flatMap(Self.firewall),
                                updates: readFile(softwareUpdatePreferences).flatMap(updateSettings),
                                xprotect: await xprotect.flatMap(Self.xprotect),
                                remote: remoteServices(systemServices: await system.flatMap(loadedSystemServices),
                                                       remoteManagement: remoteManagement),
                                timeMachine: await timeMachine, helper: helper, checkedAt: now())
    }

    /// Destinations first: with none there is nothing else to ask Time Machine.
    static func loadTimeMachine(execute: @escaping Execute, readFile: ReadFile) async -> TimeMachineState? {
        guard let info = try? await execute("/usr/bin/tmutil", ["destinationinfo", "-X"], commandTimeout),
              let destinations = timeMachineDestinations(Data(info.output.utf8)) else { return nil }
        guard !destinations.isEmpty else { return TimeMachineState(destinations: []) }
        let status = try? await execute("/usr/bin/tmutil", ["status", "-X"], commandTimeout)
        let running = status.flatMap { timeMachineRunning(Data($0.output.utf8)) } ?? false
        let preferences = readFile(timeMachinePreferencesPath).flatMap(timeMachinePreferences)
        return TimeMachineState(destinations: destinations, automaticBackups: preferences?.automaticBackups,
                                lastBackup: preferences?.lastBackup, backupHistoryKnown: preferences?.historyKnown ?? false,
                                preferencesRead: preferences != nil, running: running)
    }
}
