import Foundation

/// Packages the person chose to keep up to date without asking (ADR 0028). Off until a package is chosen.
public struct HomebrewAutoUpdateSettings: DefaultedSettings, Equatable, Sendable {
    public static let key = "MacPocket.developer.homebrew.autoUpdate"
    /// Lets the development build upgrade real packages; set only by hand (`defaults write`), never in the app.
    public static let developmentOverrideKey = "MacPocket.developer.homebrew.autoUpdate.allowInDevelopmentBuild"

    public enum Schedule: String, Codable, CaseIterable, Sendable {
        case daily, weekly

        public var interval: TimeInterval { self == .daily ? 86_400 : 7 * 86_400 }
    }

    /// Stored as `formula:name` / `cask:token`, in the order they were chosen.
    public var packages: [String] = []
    public var schedule = Schedule.daily
    /// Post a notification with the result; failures are always kept in the tab's history either way.
    public var notifies = false

    public init() {}

    public static func load(from defaults: UserDefaults) -> Self { stored(in: defaults, key: key) }
    public func save(to defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    public var chosen: [HomebrewPackageID] { packages.compactMap(HomebrewPackageID.init(storageKey:)) }
    public var isActive: Bool { !chosen.isEmpty }

    public func contains(_ id: HomebrewPackageID) -> Bool { packages.contains(id.storageKey) }

    public mutating func set(_ id: HomebrewPackageID, chosen: Bool) {
        packages.removeAll { $0 == id.storageKey }
        if chosen { packages.append(id.storageKey) }
    }
}

/// What happened to one chosen package in one run.
public struct HomebrewAutoUpdateOutcome: Codable, Equatable, Sendable, Identifiable {
    public enum Result: Codable, Equatable, Sendable {
        case upgraded(from: String, to: String)
        case skipped(SkipReason)
        case failed(String)
    }

    public enum SkipReason: String, Codable, Sendable {
        /// Pinned in Homebrew; unpinning is the person's call.
        case pinned
        /// The cask's app is open; it is tried again next time.
        case appRunning
        /// The step needs an administrator password, which an unattended run never asks for.
        case needsPassword
        /// MacPocket's own cask: updated through MacPocket's own updater, never by itself mid-run.
        case ownApp
        /// No longer installed.
        case notInstalled
        /// Another Homebrew change was running; tried again next time.
        case busy
    }

    public let package: String
    public let kind: HomebrewPackageKind
    public let result: Result

    public var id: String { kind.rawValue + ":" + package }
    public var isFailure: Bool { if case .failed = result { true } else { false } }

    public init(package: String, kind: HomebrewPackageKind, result: Result) {
        self.package = package
        self.kind = kind
        self.result = result
    }

    public init(_ id: HomebrewPackageID, _ result: Result) { self.init(package: id.name, kind: id.kind, result: result) }
}

extension HomebrewPackageKind: Codable {}

/// One unattended run, kept for the tab's history.
public struct HomebrewAutoUpdateRecord: Codable, Equatable, Sendable, Identifiable {
    public let date: Date
    public let outcomes: [HomebrewAutoUpdateOutcome]
    /// A problem with the run as a whole (`brew update` failed, the list could not be read).
    public let problem: String?

    public var id: Date { date }
    public var upgradedCount: Int { outcomes.count { if case .upgraded = $0.result { true } else { false } } }
    public var failureCount: Int { outcomes.count(where: \.isFailure) + (problem == nil ? 0 : 1) }
    /// Nothing the person needs to hear about: no upgrade, no failure and no step left for them. Skips that repeat
    /// every run (pinned, an open app, MacPocket itself, no longer installed) do not count.
    public var isQuiet: Bool {
        problem == nil && !outcomes.contains { outcome in
            switch outcome.result {
            case .upgraded, .failed, .skipped(.needsPassword), .skipped(.busy): true
            case .skipped: false
            }
        }
    }

    public init(date: Date, outcomes: [HomebrewAutoUpdateOutcome], problem: String?) {
        self.date = date
        self.outcomes = outcomes
        self.problem = problem
    }
}

public struct HomebrewAutoUpdateState: DefaultedSettings, Equatable, Sendable {
    public static let key = "MacPocket.developer.homebrew.autoUpdateState"
    public static let historyLimit = 20

    /// When the last run started; the next is due one schedule interval later.
    public var lastAttempt: Date?
    /// Newest first.
    public var history: [HomebrewAutoUpdateRecord] = []

    public init() {}

    public static func load(from defaults: UserDefaults) -> Self { stored(in: defaults, key: key) }
    public func save(to defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    public mutating func record(_ record: HomebrewAutoUpdateRecord) {
        history.insert(record, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
    }
}

/// The decisions of an unattended run, apart from running anything.
public enum HomebrewAutoUpdatePolicy {
    /// The first run waits this long after MacPocket starts (usually at login), so it never competes with the
    /// person's first minutes or with other apps starting.
    public static let launchDelay: TimeInterval = 10 * 60

    /// Only the release app, packaged, runs unattended upgrades; the development build only with its override set.
    /// Tests and `swift run` (no app bundle) never do.
    public static func mayRun(bundleIdentifier: String?, isPackagedApp: Bool, developmentOverride: Bool) -> Bool {
        guard isPackagedApp, let bundleIdentifier else { return false }
        if bundleIdentifier == PocketIdentity.releaseBundleIdentifier { return true }
        return PocketIdentity.isDevelopment(bundleIdentifier: bundleIdentifier) && developmentOverride
    }

    public static func isDue(_ settings: HomebrewAutoUpdateSettings, state: HomebrewAutoUpdateState, now: Date, startedAt: Date) -> Bool {
        guard settings.isActive, now.timeIntervalSince(startedAt) >= launchDelay else { return false }
        guard let last = state.lastAttempt else { return true }
        // A clock set back makes the last attempt look like the future; that must not stop runs for good.
        return now.timeIntervalSince(last) >= settings.schedule.interval || last > now
    }

    public struct Plan: Equatable, Sendable {
        /// The chosen packages that are outdated and may be upgraded now, with the versions to record.
        public let upgrades: [HomebrewOutdatedItem]
        public let skipped: [HomebrewAutoUpdateOutcome]
    }

    /// Which chosen packages to upgrade now. `runningApps` are the file names of running apps (`Example Editor.app`),
    /// `ownApps` MacPocket's own; a cask that installs one of them is left alone.
    public static func plan(_ settings: HomebrewAutoUpdateSettings, inventory: HomebrewInventory,
                            runningApps: Set<String>, ownApps: Set<String>) -> Plan {
        var upgrades: [HomebrewOutdatedItem] = []
        var skipped: [HomebrewAutoUpdateOutcome] = []
        for id in settings.chosen {
            guard let package = inventory.packages.first(where: { $0.id == id }) else {
                skipped.append(.init(id, .skipped(.notInstalled)))
                continue
            }
            guard let item = inventory.outdatedItem(for: package) else { continue }
            let apps = Set(package.appNames)
            if package.kind == .cask, !apps.isDisjoint(with: ownApps) || package.name.lowercased().hasSuffix("macpocket") {
                skipped.append(.init(id, .skipped(.ownApp)))
            } else if package.pinned || item.pinned {
                skipped.append(.init(id, .skipped(.pinned)))
            } else if !apps.isDisjoint(with: runningApps) {
                skipped.append(.init(id, .skipped(.appRunning)))
            } else {
                upgrades.append(item)
            }
        }
        return Plan(upgrades: upgrades, skipped: skipped)
    }

    /// How one upgrade's error is recorded: a password or another running change is a skip, not a failure.
    public static func outcome(for id: HomebrewPackageID, error: HomebrewCommandError) -> HomebrewAutoUpdateOutcome {
        switch error {
        case .needsPassword: .init(id, .skipped(.needsPassword))
        case .busy, .locked: .init(id, .skipped(.busy))
        default: .init(id, .failed(error.localizedDescription))
        }
    }
}
