import Foundation

// The "forgotten processes" guard: work that keeps a core busy for a long time with nobody looking at it, such as a
// simulator booted days ago, a headless browser a test left behind or a dev server whose terminal was closed.
// These are the shared types; `ForgottenDetector` finds such work, `ForgottenStopper` stops it. Decisions are in
// docs/decisions/0010-forgotten-processes.md.

/// What kind of work a finding is. It picks the policy and the wording.
public enum ForgottenCategory: String, Codable, CaseIterable, Sendable {
    case simulator, headlessBrowser, devServer, buildTool, other
}

/// What the guard does about a category.
public enum ForgottenPolicy: String, Codable, CaseIterable, Sendable {
    /// Neither shown nor notified.
    case off
    /// Shown and notified; nothing is stopped without the person.
    case notify
    /// Also stopped automatically after a grace notification, only when nothing supervises it.
    case auto
}

/// Work the person told the guard to leave alone, for good.
public struct ForgottenExemption: Codable, Hashable, Identifiable, Sendable {
    public enum Target: Hashable, Sendable {
        /// The executable at the root of the process tree.
        case executablePath(String)
        /// An app bundle whose executable is the root of the tree.
        case bundleID(String)
        /// A simulator device, whichever run of it.
        case simulatorUDID(String)
        /// Work told apart by its arguments (a Gradle daemon, a Jupyter kernel), whatever `java` or `python` runs it.
        case preset(ForgottenPreset)
    }

    public let target: Target
    /// The name shown in the list (the finding's title when it was added).
    public var label: String
    public let addedAt: Date

    public var id: Target { target }

    public init(target: Target, label: String, addedAt: Date) {
        self.target = target
        self.label = label
        self.addedAt = addedAt
    }

    private enum CodingKeys: String, CodingKey { case executablePath, bundleID, simulatorUDID, preset, label, addedAt }

    /// Each exemption names exactly one target. A missing label or date takes a fallback rather than dropping an
    /// exemption the person made; an element with no readable target cannot be matched and fails on its own (the
    /// list skips it, see `ForgottenGuardSettings`).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let path = try container.decodeIfPresent(String.self, forKey: .executablePath), !path.isEmpty {
            target = .executablePath(path)
        } else if let bundleID = try container.decodeIfPresent(String.self, forKey: .bundleID), !bundleID.isEmpty {
            target = .bundleID(bundleID)
        } else if let udid = try container.decodeIfPresent(String.self, forKey: .simulatorUDID), !udid.isEmpty {
            target = .simulatorUDID(udid)
        } else if let name = try container.decodeIfPresent(String.self, forKey: .preset), let preset = ForgottenPreset(rawValue: name) {
            target = .preset(preset)
        } else {
            throw DecodingError.dataCorruptedError(forKey: .executablePath, in: container,
                                                   debugDescription: "An exemption needs a target.")
        }
        label = (try? container.decodeIfPresent(String.self, forKey: .label)) ?? target.fallbackLabel
        addedAt = (try? container.decodeIfPresent(Date.self, forKey: .addedAt)) ?? .distantPast
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch target {
        case .executablePath(let path): try container.encode(path, forKey: .executablePath)
        case .bundleID(let bundleID): try container.encode(bundleID, forKey: .bundleID)
        case .simulatorUDID(let udid): try container.encode(udid, forKey: .simulatorUDID)
        case .preset(let preset): try container.encode(preset.rawValue, forKey: .preset)
        }
        try container.encode(label, forKey: .label)
        try container.encode(addedAt, forKey: .addedAt)
    }
}

extension ForgottenExemption.Target {
    fileprivate var fallbackLabel: String {
        switch self {
        case .executablePath(let path): URL(fileURLWithPath: path).lastPathComponent
        case .bundleID(let bundleID): bundleID
        case .simulatorUDID(let udid): udid
        case .preset(let preset): preset.title
        }
    }
}

public struct ForgottenGuardSettings: DefaultedSettings, Equatable, Sendable {
    public static let storageKey = "MacPocket.forgottenProcesses.settings"

    public static let cpuPercentRange: ClosedRange<Double> = 5...400
    public static let sustainedMinutesRange: ClosedRange<Int> = 5...24 * 60
    public static let autoGraceSecondsRange: ClosedRange<Int> = 15...600

    public var enabled = true
    /// The group's total, in percent of one core.
    public var cpuPercent = 25.0
    public var sustainedMinutes = 30
    public var policies: [ForgottenCategory: ForgottenPolicy] = Self.defaultPolicies
    /// How long the "will be stopped" notification waits for "Keep running".
    public var autoGraceSeconds = 60
    /// On battery the work counts as forgotten after half the time.
    public var stricterOnBattery = true
    public var exemptions: [ForgottenExemption] = []
    /// No findings until then.
    public var pausedUntil: Date?

    public static let defaultPolicies = Dictionary(uniqueKeysWithValues: ForgottenCategory.allCases.map { ($0, ForgottenPolicy.notify) })

    public init() {}

    public func policy(for category: ForgottenCategory) -> ForgottenPolicy { policies[category] ?? .notify }

    public func isPaused(at now: Date) -> Bool { pausedUntil.map { now < $0 } ?? false }

    /// The time a group must stay busy before it counts, shorter on battery when the person asked for that.
    public func sustainedDuration(onBattery: Bool) -> TimeInterval {
        let minutes = Double(sustainedMinutes) * (onBattery && stricterOnBattery ? 0.5 : 1)
        return minutes * 60
    }

    public static func load(from defaults: UserDefaults) -> ForgottenGuardSettings {
        stored(in: defaults, key: storageKey)
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, cpuPercent, sustainedMinutes, policies, autoGraceSeconds, stricterOnBattery, exemptions, pausedUntil
    }

    /// Plain keys decode strictly, so `decodeKeepingStoredValues` repairs only the one that is missing or broken.
    /// The policy map and the exemption list are decoded element by element: a category or a policy a later
    /// version added, or one unreadable exemption, must not reset the person's other choices. An unknown policy
    /// becomes `.notify`, never `.auto`: nothing is stopped on a value this version does not understand.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        cpuPercent = try container.decode(Double.self, forKey: .cpuPercent).clamped(to: Self.cpuPercentRange)
        sustainedMinutes = try container.decode(Int.self, forKey: .sustainedMinutes).clamped(to: Self.sustainedMinutesRange)
        autoGraceSeconds = try container.decode(Int.self, forKey: .autoGraceSeconds).clamped(to: Self.autoGraceSecondsRange)
        stricterOnBattery = try container.decode(Bool.self, forKey: .stricterOnBattery)
        pausedUntil = try container.decodeIfPresent(Date.self, forKey: .pausedUntil)

        let storedPolicies = try container.decode([String: String].self, forKey: .policies)
        var policies = Self.defaultPolicies
        for (key, value) in storedPolicies {
            guard let category = ForgottenCategory(rawValue: key) else { continue }
            policies[category] = ForgottenPolicy(rawValue: value) ?? .notify
        }
        self.policies = policies

        var list = try container.nestedUnkeyedContainer(forKey: .exemptions)
        var exemptions: [ForgottenExemption] = []
        while !list.isAtEnd {
            if let exemption = try? list.decode(ForgottenExemption.self) {
                if !exemptions.contains(where: { $0.target == exemption.target }) { exemptions.append(exemption) }
            } else {
                // Step over the unreadable element; an unkeyed container only advances on a successful decode.
                _ = try list.decode(SkippedElement.self)
            }
        }
        self.exemptions = exemptions
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(cpuPercent, forKey: .cpuPercent)
        try container.encode(sustainedMinutes, forKey: .sustainedMinutes)
        try container.encode(Dictionary(uniqueKeysWithValues: policies.map { ($0.key.rawValue, $0.value.rawValue) }),
                             forKey: .policies)
        try container.encode(autoGraceSeconds, forKey: .autoGraceSeconds)
        try container.encode(stricterOnBattery, forKey: .stricterOnBattery)
        try container.encode(exemptions, forKey: .exemptions)
        try container.encodeIfPresent(pausedUntil, forKey: .pausedUntil)
    }

    private struct SkippedElement: Decodable {
        init(from decoder: any Decoder) throws {}
    }
}

extension Comparable {
    fileprivate func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// One run of a group: its root process (`launchd_sim` for a simulator) by identity, so a restart, or a PID
/// another process took over, is a different run.
public struct ForgottenGroupKey: Hashable, Codable, Sendable {
    public let root: ProcessIdentity
    public let simulatorUDID: String?

    public init(root: ProcessIdentity, simulatorUDID: String? = nil) {
        self.root = root
        self.simulatorUDID = simulatorUDID
    }
}

public enum ForgottenAction: Hashable, Sendable {
    /// End the process tree (SIGTERM, then SIGKILL for what ignores it).
    case stop
    /// `simctl shutdown`; a simulator's daemons are never signalled one by one.
    case shutdownSimulator(udid: String)
    case exempt
    case snooze
    case openProcesses
}

/// A simulator device whose `launchd_sim` is running.
public struct BootedSimulator: Equatable, Sendable {
    /// Where CoreSimulator keeps the device. `simctl` must be told the set, or it looks in the default one only.
    public enum DeviceSet: Equatable, Sendable {
        /// `~/Library/Developer/CoreSimulator/Devices`, the one Simulator.app shows.
        case standard
        /// Xcode Previews' devices.
        case previews
        /// Devices Xcode clones for parallel testing.
        case testing
    }

    public let udid: String
    public let name: String
    /// `com.apple.CoreSimulator.SimRuntime.iOS-27-2`.
    public let runtimeIdentifier: String
    public let launchdPID: Int32
    public let deviceSet: DeviceSet
    /// The set folder, passed to `simctl --set`.
    public let deviceSetPath: String

    public init(udid: String, name: String, runtimeIdentifier: String, launchdPID: Int32, deviceSet: DeviceSet,
                deviceSetPath: String) {
        self.udid = udid
        self.name = name
        self.runtimeIdentifier = runtimeIdentifier
        self.launchdPID = launchdPID
        self.deviceSet = deviceSet
        self.deviceSetPath = deviceSetPath
    }

    /// "iOS 27.2" from the runtime identifier; nil when it has an unknown shape.
    public var platformName: String? {
        let prefix = "com.apple.CoreSimulator.SimRuntime."
        guard runtimeIdentifier.hasPrefix(prefix) else { return nil }
        let parts = runtimeIdentifier.dropFirst(prefix.count).split(separator: "-")
        guard let platform = parts.first, parts.count >= 2 else { return nil }
        let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }.joined(separator: ".")
        let name = platform == "xrOS" ? "visionOS" : String(platform)
        return version.isEmpty ? name : name + " " + version
    }
}

/// Work found busy for longer than the threshold.
public struct ForgottenFinding: Identifiable, Equatable, Sendable {
    public let key: ForgottenGroupKey
    public let category: ForgottenCategory
    /// "iOS 27.2 Simülatörü — iPhone 17", an app's name or an executable's name.
    public let title: String
    /// The root's executable. Never a command line: arguments can carry tokens and passwords.
    public let executablePath: String
    /// The well-known kind of work the root is (it gave the title), or nil.
    public let preset: ForgottenPreset?
    /// A member is a container VM (Docker, OrbStack): never stopped automatically, nor from a notification.
    public let containsVirtualMachine: Bool
    /// The first member, root included, that holds work in memory (a notebook kernel under a Jupyter server, a model
    /// server under a script), wherever it sits in the tree; nil when none does.
    public let heldWork: ForgottenPreset?
    public let memberCount: Int
    /// Resident memory of the members that could be read, from the last snapshot; nil when none could.
    public let residentBytes: UInt64?
    /// Average over the sustained window, in percent of one core.
    public let cpuPercent: Double
    /// Since the root started.
    public let runningFor: TimeInterval
    /// When the busy stretch that made this a finding began.
    public let highSince: Date
    /// Nothing that a person works in (a terminal, an IDE, tmux, another app) is its ancestor.
    public var isOrphan: Bool { supervisor == nil }
    /// It runs where a person works: under an app, a terminal session or a coding agent, or on a terminal. Stopping it
    /// ends work they may be looking at, so it is stopped only after the app's warning, never automatically.
    public var runsWherePersonWorks: Bool { supervisor != nil || runsInTerminal }
    /// The living ancestor that owns it, such as "Terminal", "tmux" or "claude".
    public let supervisor: String?
    /// The app a non-app supervisor runs in ("Ghostty" for a Claude Code session in a Ghostty tab), or nil.
    public var supervisorHost: String? = nil
    /// It runs on a terminal (its own, or the one of the shell or session that started it): someone can see it there.
    public var runsInTerminal = false
    /// How long nobody has typed in that terminal, when its input time could be read.
    public var terminalIdleFor: TimeInterval? = nil
    /// The executable name that used the most CPU in the last sample, summed over its processes, when it is not the
    /// root's ("swift-frontend" under "swift-build"); nil when the root is the busiest.
    public var busiestName: String? = nil
    /// It came back each time it was stopped automatically; something (a login item) restarts it.
    public let restartsItself: Bool
    public let allowedActions: Set<ForgottenAction>
    /// Every process in the group, root first. The stopper re-reads the table and checks each one again.
    public let members: [ProcessIdentity]
    public let simulator: BootedSimulator?
    /// What "Always ignore" records.
    public let exemptionTarget: ForgottenExemption.Target

    public var id: ForgottenGroupKey { key }

    public init(key: ForgottenGroupKey, category: ForgottenCategory, title: String, executablePath: String,
                preset: ForgottenPreset? = nil, containsVirtualMachine: Bool = false, heldWork: ForgottenPreset? = nil,
                memberCount: Int,
                residentBytes: UInt64? = nil, cpuPercent: Double, runningFor: TimeInterval, highSince: Date, supervisor: String?,
                restartsItself: Bool, allowedActions: Set<ForgottenAction>, members: [ProcessIdentity], simulator: BootedSimulator?,
                exemptionTarget: ForgottenExemption.Target) {
        self.key = key
        self.category = category
        self.title = title
        self.executablePath = executablePath
        self.preset = preset
        self.containsVirtualMachine = containsVirtualMachine
        self.heldWork = heldWork
        self.memberCount = memberCount
        self.residentBytes = residentBytes
        self.cpuPercent = cpuPercent
        self.runningFor = runningFor
        self.highSince = highSince
        self.supervisor = supervisor
        self.restartsItself = restartsItself
        self.allowedActions = allowedActions
        self.members = members
        self.simulator = simulator
        self.exemptionTarget = exemptionTarget
    }

    /// The stop action this finding offers, if any.
    public var stopAction: ForgottenAction? {
        allowedActions.first { if case .shutdownSimulator = $0 { true } else { $0 == .stop } }
    }

    /// A container VM, a model server or a notebook kernel, as the root or anywhere below it: stopping it loses work,
    /// so only a confirmation in the app stops it.
    public var needsExplicitConfirmation: Bool {
        containsVirtualMachine || heldWork != nil || preset?.needsExplicitConfirmation == true
    }

    /// True when the guard may stop it without asking: its category is set to automatic, nothing supervises it,
    /// it has not proven to come back, it holds no container VM or work in memory, and it can be stopped at all.
    public func allowsAutomaticStop(under settings: ForgottenGuardSettings) -> Bool {
        settings.policy(for: category) == .auto && !runsWherePersonWorks && !restartsItself && !needsExplicitConfirmation
            && stopAction != nil
    }

    /// Whether a notification may offer Stop: it stops without the in-app confirmation, so work that needs that
    /// confirmation, or a process tree that runs where a person works, never does. (Shutting a simulator down is what
    /// Xcode does too, and keeps its offer.)
    public var canStopFromNotification: Bool {
        stopAction != nil && !needsExplicitConfirmation && !stopsWorkWhereAPersonWorks
    }

    /// Stop would end a process tree in a terminal tab, an agent session or an app someone uses. The app asks every
    /// time, with no "Don't ask again": a stop like that once ended a Claude Code session someone was working in.
    public var stopsWorkWhereAPersonWorks: Bool { stopAction == .stop && runsWherePersonWorks }
}

/// What the detector needs to know about the Mac besides the process table.
public struct ForgottenContext: Sendable {
    public var onBattery: Bool
    /// Regular apps and their helper families (`AppProcessFamily`). They are what the person sees; never findings.
    public var visibleAppPIDs: Set<Int32>
    /// Running regular apps by PID with the name people see; an app that started a process tree supervises it.
    public var appNames: [Int32: String]
    /// Executable path prefixes that are never findings (MacPocket's own bundles).
    public var protectedPaths: [String]
    /// Name of a running Simulator.app; it supervises devices of the standard set.
    public var simulatorAppName: String?
    /// Name of a running Xcode; it supervises Previews and testing devices.
    public var xcodeName: String?
    public var ownPID: Int32
    public var currentUserID: UInt32
    /// Shells that lead a job on a terminal: where a person types (`DarwinProcessTable.interactiveShells`). They cut
    /// a tree whatever hosts them, also a host the guard has no name for.
    public var interactiveShellPIDs: Set<Int32>
    /// Presets only a process's arguments show (`ForgottenArgumentPresets`), by PID of this snapshot.
    public var argumentPresets: [Int32: ForgottenPreset]
    /// The controlling terminal device of each process that has one, by PID of this snapshot
    /// (`ForgottenTerminals.controllingTerminals`).
    public var controllingTerminals: [Int32: UInt32]
    /// When someone last typed in each terminal device (its node's access time; output does not count).
    public var terminalLastInput: [UInt32: Date]

    public init(onBattery: Bool, visibleAppPIDs: Set<Int32>, appNames: [Int32: String], protectedPaths: [String],
                simulatorAppName: String?, xcodeName: String?, ownPID: Int32, currentUserID: UInt32,
                interactiveShellPIDs: Set<Int32> = [], argumentPresets: [Int32: ForgottenPreset] = [:],
                controllingTerminals: [Int32: UInt32] = [:], terminalLastInput: [UInt32: Date] = [:]) {
        self.onBattery = onBattery
        self.visibleAppPIDs = visibleAppPIDs
        self.appNames = appNames
        self.protectedPaths = protectedPaths
        self.simulatorAppName = simulatorAppName
        self.xcodeName = xcodeName
        self.ownPID = ownPID
        self.currentUserID = currentUserID
        self.interactiveShellPIDs = interactiveShellPIDs
        self.argumentPresets = argumentPresets
        self.controllingTerminals = controllingTerminals
        self.terminalLastInput = terminalLastInput
    }
}
