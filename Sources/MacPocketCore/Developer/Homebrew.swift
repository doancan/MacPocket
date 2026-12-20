import Foundation

/// Where Homebrew's `brew` is: the two standard prefixes first (Apple silicon, then Intel), then the folders of
/// `PATH`. One place for every page that runs or detects it.
public enum HomebrewLocator {
    public static let standardPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    /// The official install command, shown to copy; MacPocket never runs it.
    public static let installCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#

    public static func locate(path: String? = ProcessInfo.processInfo.environment["PATH"],
                              isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        let folders = (path ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        let candidates = standardPaths + folders.map { ($0 as NSString).appendingPathComponent("brew") }
        return candidates.first(where: isExecutable)
    }
}

public enum HomebrewPackageKind: String, Sendable, Hashable, CaseIterable {
    case formula, cask

    /// The flag that keeps brew from guessing between a formula and a cask of the same name.
    public var flag: String { self == .formula ? "--formula" : "--cask" }
}

/// A formula by its full name (`node`, `owner/tap/tool`) or a cask by its token.
public struct HomebrewPackageID: Hashable, Sendable, CustomStringConvertible {
    public let kind: HomebrewPackageKind
    public let name: String

    public init(kind: HomebrewPackageKind, name: String) {
        self.kind = kind
        self.name = name
    }

    public var description: String { name }

    /// `formula:node`, `cask:example-editor`: how a chosen package is stored.
    public var storageKey: String { "\(kind.rawValue):\(name)" }

    public init?(storageKey: String) {
        let parts = storageKey.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let kind = HomebrewPackageKind(rawValue: parts[0]), HomebrewNames.isValid(parts[1]) else { return nil }
        self.init(kind: kind, name: parts[1])
    }
}

/// One formula or cask from `brew info --json=v2`: every installed one (`--installed`), or one looked up by name.
public struct HomebrewPackage: Identifiable, Equatable, Sendable {
    public let id: HomebrewPackageID
    /// The cask's display name; the formula's name.
    public let title: String
    public let summary: String?
    public let homepage: URL?
    public let installedVersion: String
    public let latestVersion: String
    /// Asked for by name; false for a formula installed only as another's dependency. Casks are always requested.
    public let installedOnRequest: Bool
    public let pinned: Bool
    public let outdated: Bool
    public let deprecated: Bool
    public let disabled: Bool
    /// Formulae this one needs at run time, by full name.
    public let dependencies: [String]
    public let caveats: String?
    public let hasService: Bool
    public let installedAt: Date?
    /// A cask that updates itself; brew lists it as outdated only with `--greedy-auto-updates`, which MacPocket passes.
    public let autoUpdates: Bool
    /// False for a package looked up in Discover that is not on this Mac.
    public let isInstalled: Bool
    /// `homebrew/core`, `homebrew/cask`, `owner/repo`.
    public let tap: String?
    /// The apps a cask puts in the Applications folder (`Example Editor.app`).
    public let appNames: [String]

    public var kind: HomebrewPackageKind { id.kind }
    public var name: String { id.name }
    public var isDependency: Bool { !installedOnRequest }
    /// A cask whose version is `latest`: it downloads whatever is current, so brew cannot tell whether it is outdated.
    public var hasUnversionedRelease: Bool { kind == .cask && latestVersion == HomebrewParsers.unversioned }

    public init(id: HomebrewPackageID, title: String, summary: String?, homepage: URL?, installedVersion: String, latestVersion: String,
                installedOnRequest: Bool, pinned: Bool, outdated: Bool, deprecated: Bool, disabled: Bool, dependencies: [String],
                caveats: String?, hasService: Bool, installedAt: Date?, autoUpdates: Bool, isInstalled: Bool = true, tap: String? = nil,
                appNames: [String] = []) {
        self.id = id
        self.title = title
        self.summary = summary
        self.homepage = homepage
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.installedOnRequest = installedOnRequest
        self.pinned = pinned
        self.outdated = outdated
        self.deprecated = deprecated
        self.disabled = disabled
        self.dependencies = dependencies
        self.caveats = caveats
        self.hasService = hasService
        self.installedAt = installedAt
        self.autoUpdates = autoUpdates
        self.isInstalled = isInstalled
        self.tap = tap
        self.appNames = appNames
    }
}

/// One package with a newer version, from `brew outdated --json=v2`.
public struct HomebrewOutdatedItem: Identifiable, Equatable, Sendable {
    public let id: HomebrewPackageID
    public let installedVersions: [String]
    public let latestVersion: String
    /// Pinned packages are listed but never upgraded until unpinned.
    public let pinned: Bool

    public var name: String { id.name }
    public var kind: HomebrewPackageKind { id.kind }

    public init(id: HomebrewPackageID, installedVersions: [String], latestVersion: String, pinned: Bool) {
        self.id = id
        self.installedVersions = installedVersions
        self.latestVersion = latestVersion
        self.pinned = pinned
    }
}

/// One `brew services` entry.
public struct HomebrewService: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case started, stopped, none, error, scheduled
        /// A state this version of MacPocket does not know; shown as brew wrote it.
        case other(String)

        init(_ text: String) {
            self = switch text {
            case "started": .started
            case "stopped": .stopped
            case "none": .none
            case "error": .error
            case "scheduled": .scheduled
            default: .other(text)
            }
        }
    }

    public let name: String
    public let status: Status
    /// The account it runs as; nil when it is not loaded.
    public let user: String?
    public let file: String?
    public let exitCode: Int?

    public var id: String { name }
    public var isRunning: Bool { status == .started }
    /// Loaded as a launch daemon: starting, stopping or restarting it needs `sudo`, which MacPocket never runs.
    public var runsAsRoot: Bool { user == "root" || (file?.hasPrefix("/Library/LaunchDaemons/") ?? false) }

    public init(name: String, status: Status, user: String?, file: String?, exitCode: Int?) {
        self.name = name
        self.status = status
        self.user = user
        self.file = file
        self.exitCode = exitCode
    }
}

/// Installed packages, what can be upgraded and the services, read together.
public struct HomebrewInventory: Equatable, Sendable {
    public let packages: [HomebrewPackage]
    public let outdated: [HomebrewOutdatedItem]
    public let services: [HomebrewService]

    public init(packages: [HomebrewPackage], outdated: [HomebrewOutdatedItem], services: [HomebrewService]) {
        self.packages = packages
        self.outdated = outdated
        self.services = services
    }

    public var formulaCount: Int { packages.count { $0.kind == .formula } }
    public var caskCount: Int { packages.count { $0.kind == .cask } }
    public var runningServiceCount: Int { services.count(where: \.isRunning) }
    /// Installed casks marked `version :latest`; never listed as outdated (see `HomebrewParsers.outdated`).
    public var unversionedCasks: [HomebrewPackage] { packages.filter(\.hasUnversionedRelease) }

    /// What Upgrade All upgrades: pinned packages are left alone.
    public var upgradable: [HomebrewOutdatedItem] { outdated.filter { !$0.pinned } }

    /// The newer version of an installed package, if there is one. `brew outdated` names a cask by its token,
    /// `brew info` by its full token, which carries the tap (`owner/tap/token`) for a cask from a third-party tap.
    public func outdatedItem(for package: HomebrewPackage) -> HomebrewOutdatedItem? {
        let token = package.kind == .cask ? package.name.split(separator: "/").last.map(String.init) : nil
        return outdated.first { $0.kind == package.kind && ($0.name == package.name || $0.name == token) }
    }

    /// Installed formulae no other installed formula needs (`brew leaves`): what was asked for, or what is left over
    /// from something removed; the place to look for what is no longer used.
    public var leaves: [HomebrewPackage] {
        let needed = Set(packages.filter { $0.kind == .formula }.flatMap(\.dependencies))
        return packages.filter { $0.kind == .formula && !needed.contains($0.name) }
    }

    /// Installed formulae that need `name` at run time, directly or through another, from the JSON already read.
    /// Shown in a package's details; removal asks brew itself at the moment it acts.
    public func dependents(of name: String) -> [String] {
        var users: [String: [String]] = [:]
        for package in packages where package.kind == .formula {
            for dependency in package.dependencies { users[dependency, default: []].append(package.name) }
        }
        var found: Set<String> = []
        var queue = users[name] ?? []
        while let next = queue.popLast() {
            guard found.insert(next).inserted else { continue }
            queue += users[next] ?? []
        }
        return found.sorted()
    }
}

/// Version, folders and the time of the last `brew update`.
public struct HomebrewSummary: Equatable, Sendable {
    public let executable: String
    public let version: String?
    public let prefix: String?
    public let cachePath: String?
    public let lastUpdate: Date?

    public init(executable: String, version: String?, prefix: String?, cachePath: String?, lastUpdate: Date?) {
        self.executable = executable
        self.version = version
        self.prefix = prefix
        self.cachePath = cachePath
        self.lastUpdate = lastUpdate
    }
}

/// `brew doctor`, split into its warnings.
public struct HomebrewDoctorReport: Equatable, Sendable {
    public struct Warning: Equatable, Sendable, Identifiable {
        /// The first line, without `Warning:`.
        public let title: String
        /// The lines after it, as brew wrote them.
        public let detail: String
        public let id: Int
    }

    public let warnings: [Warning]
    /// Everything brew printed, for the expandable raw view.
    public let raw: String

    public var isHealthy: Bool { warnings.isEmpty }
}

/// What `brew cleanup -n` would remove.
public struct HomebrewCleanupPreview: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public let path: String
        /// Brew's own text, e.g. `1,707 files, 34.6MB`.
        public let sizeText: String?
        public let bytes: Int64?
        public var id: String { path }
    }

    public let items: [Item]
    /// Brew's estimate of the total; the sum of the items when it gave none.
    public let totalBytes: Int64?
    public let raw: String

    public var isEmpty: Bool { items.isEmpty }
}

/// Parsers for brew's output. JSON is read leniently: an unknown field never fails a whole list, a package
/// without a name is skipped.
public enum HomebrewParsers {
    public enum ParseError: Error, Equatable { case malformed }

    /// The version brew gives a cask that always downloads the current release (`version :latest`).
    public static let unversioned = "latest"

    /// Reads `brew info --json=v2`, for the installed list and for one package looked up by name alike.
    public static func installed(_ data: Data) throws(ParseError) -> [HomebrewPackage] {
        let root = try object(data)
        let formulae = (root["formulae"] as? [[String: Any]] ?? []).compactMap(formula)
        let casks = (root["casks"] as? [[String: Any]] ?? []).compactMap(cask)
        return (formulae + casks).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func formula(_ item: [String: Any]) -> HomebrewPackage? {
        guard let name = (item["full_name"] as? String) ?? (item["name"] as? String), HomebrewNames.isValid(name) else { return nil }
        let kegs = item["installed"] as? [[String: Any]] ?? []
        // The linked keg is the one in use; without one (keg-only), the newest installed.
        let linked = item["linked_keg"] as? String
        let keg = kegs.first { ($0["version"] as? String) == linked } ?? kegs.last
        let versions = item["versions"] as? [String: Any]
        let installedVersion = (keg?["version"] as? String) ?? linked ?? "—"
        // What an installed keg was built against; for a formula not installed, what it would bring.
        let dependencies = keg.map { ($0["runtime_dependencies"] as? [[String: Any]] ?? []).compactMap { $0["full_name"] as? String } }
            ?? (item["dependencies"] as? [String] ?? [])
        return HomebrewPackage(
            id: .init(kind: .formula, name: name), title: name, summary: nonEmpty(item["desc"]),
            homepage: url(item["homepage"]), installedVersion: installedVersion,
            latestVersion: (versions?["stable"] as? String).map { stable in
                // A formula rebuilt without a new version installs as `<version>_<revision>`.
                let revision = (item["revision"] as? Int) ?? 0
                return revision > 0 ? "\(stable)_\(revision)" : stable
            } ?? installedVersion,
            installedOnRequest: kegs.contains { ($0["installed_on_request"] as? Bool) == true },
            pinned: item["pinned"] as? Bool ?? false, outdated: item["outdated"] as? Bool ?? false,
            deprecated: item["deprecated"] as? Bool ?? false, disabled: item["disabled"] as? Bool ?? false,
            dependencies: dependencies, caveats: nonEmpty(item["caveats"]), hasService: item["service"] is [String: Any],
            installedAt: (keg?["time"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }, autoUpdates: false,
            isInstalled: keg != nil, tap: nonEmpty(item["tap"]))
    }

    private static func cask(_ item: [String: Any]) -> HomebrewPackage? {
        guard let token = (item["full_token"] as? String) ?? (item["token"] as? String), HomebrewNames.isValid(token) else { return nil }
        let installedVersion = nonEmpty(item["installed"])
        let installed = installedVersion ?? "—"
        let dependsOn = item["depends_on"] as? [String: Any]
        let dependencies = (dependsOn?["formula"] as? [String] ?? []) + (dependsOn?["cask"] as? [String] ?? [])
        return HomebrewPackage(
            id: .init(kind: .cask, name: token), title: (item["name"] as? [String])?.first ?? token, summary: nonEmpty(item["desc"]),
            homepage: url(item["homepage"]), installedVersion: installed, latestVersion: (item["version"] as? String) ?? installed,
            installedOnRequest: true, pinned: item["pinned"] as? Bool ?? false, outdated: item["outdated"] as? Bool ?? false,
            deprecated: item["deprecated"] as? Bool ?? false, disabled: item["disabled"] as? Bool ?? false,
            dependencies: dependencies, caveats: nonEmpty(item["caveats"]), hasService: false,
            installedAt: (item["installed_time"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
            autoUpdates: item["auto_updates"] as? Bool ?? false, isInstalled: installedVersion != nil, tap: nonEmpty(item["tap"]),
            appNames: appNames(item["artifacts"]))
    }

    /// `"artifacts": [{"app": ["Example Editor.app"], …}, …]`; an entry can also be `["Name.app", {"target": …}]`.
    private static func appNames(_ value: Any?) -> [String] {
        let names = (value as? [[String: Any]] ?? []).flatMap { artifact -> [String] in
            let apps = (artifact["app"] as? [Any] ?? []).compactMap { $0 as? String }
            // A renamed app is installed under its target's name.
            let target = (artifact["target"] as? String).map { ($0 as NSString).lastPathComponent }
            return (apps + [target].compactMap { $0 }).filter { $0.hasSuffix(".app") }
        }
        return names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// A `version :latest` cask is dropped even when brew lists it (`HOMEBREW_UPGRADE_GREEDY` in a `brew.env` turns on
    /// `--greedy`): with no version to compare, it would read as outdated forever and every upgrade would reinstall it.
    public static func outdated(_ data: Data) throws(ParseError) -> [HomebrewOutdatedItem] {
        let root = try object(data)
        func items(_ key: String, _ kind: HomebrewPackageKind) -> [HomebrewOutdatedItem] {
            (root[key] as? [[String: Any]] ?? []).compactMap { item in
                guard let name = item["name"] as? String, HomebrewNames.isValid(name) else { return nil }
                if kind == .cask, (item["current_version"] as? String) == unversioned { return nil }
                return HomebrewOutdatedItem(id: .init(kind: kind, name: name), installedVersions: item["installed_versions"] as? [String] ?? [],
                                            latestVersion: (item["current_version"] as? String) ?? "—", pinned: item["pinned"] as? Bool ?? false)
            }
        }
        return (items("formulae", .formula) + items("casks", .cask)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func services(_ data: Data) throws(ParseError) -> [HomebrewService] {
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        // brew prints nothing at all when no installed formula has a service.
        guard !trimmed.isEmpty else { return [] }
        guard let list = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [[String: Any]] else { throw .malformed }
        return list.compactMap { item in
            guard let name = item["name"] as? String, HomebrewNames.isValid(name) else { return nil }
            return HomebrewService(name: name, status: .init((item["status"] as? String) ?? "none"), user: nonEmpty(item["user"]),
                                   file: nonEmpty(item["file"]), exitCode: (item["exit_code"] as? NSNumber)?.intValue)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// `Homebrew 7.0.21` → `7.0.21`.
    public static func version(_ text: String) -> String? {
        guard let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix("Homebrew ") else { return nil }
        let version = line.dropFirst("Homebrew ".count).trimmingCharacters(in: .whitespaces)
        return version.isEmpty ? nil : version
    }

    /// Splits doctor's text at each `Warning:` or `Error:` line; the note brew prints before them is dropped.
    public static func doctor(_ text: String) -> HomebrewDoctorReport {
        var warnings: [HomebrewDoctorReport.Warning] = []
        var title: String?
        var detail: [String] = []
        func close() {
            guard let current = title else { return }
            let body = detail.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            warnings.append(.init(title: current, detail: body, id: warnings.count))
        }
        for line in text.components(separatedBy: .newlines) {
            if let heading = ["Warning:", "Error:"].first(where: line.hasPrefix) {
                close()
                title = line.dropFirst(heading.count).trimmingCharacters(in: .whitespaces)
                detail = []
            } else if title != nil {
                detail.append(line)
            }
        }
        close()
        return HomebrewDoctorReport(warnings: warnings, raw: text)
    }

    /// Reads `brew cleanup -n`: `Would remove: <path> (<size>)` lines and the closing estimate.
    public static func cleanup(_ text: String) -> HomebrewCleanupPreview {
        var items: [HomebrewCleanupPreview.Item] = []
        var total: Int64?
        for line in text.components(separatedBy: .newlines) {
            if let range = line.range(of: "would free approximately ") {
                let rest = line[range.upperBound...].split(separator: " ").first.map(String.init) ?? ""
                total = bytes(rest)
                continue
            }
            guard line.hasPrefix("Would remove") , let colon = line.firstIndex(of: ":") else { continue }
            var entry = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            var sizeText: String?
            if entry.hasSuffix(")"), let open = entry.range(of: " (", options: .backwards) {
                sizeText = String(entry[open.upperBound..<entry.index(before: entry.endIndex)])
                entry = String(entry[..<open.lowerBound])
            }
            let size = sizeText.flatMap { $0.split(separator: ",").last.map { bytes($0.trimmingCharacters(in: .whitespaces)) } } ?? nil
            items.append(.init(path: entry, sizeText: sizeText, bytes: size))
        }
        let summed = items.compactMap(\.bytes).reduce(0, +)
        return HomebrewCleanupPreview(items: items, totalBytes: total ?? (summed > 0 ? summed : nil), raw: text)
    }

    /// Reads `brew autoremove -n`: the names after `Would autoremove N unneeded formulae:`.
    public static func autoremove(_ text: String) -> [String] {
        let lines = text.components(separatedBy: .newlines)
        guard let heading = lines.firstIndex(where: { $0.contains("Would autoremove") }) else { return [] }
        return lines[(heading + 1)...].map { $0.trimmingCharacters(in: .whitespaces) }.prefix { !$0.isEmpty }.filter(HomebrewNames.isValid)
    }

    /// Reads `brew uses`: names separated by line breaks or spaces.
    public static func names(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter(HomebrewNames.isValid)
    }

    /// Brew's sizes count in thousands: `34.6MB`, `64B`, `1.2GB`.
    public static func bytes(_ text: String) -> Int64? {
        let units: [(String, Double)] = [("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("B", 1)]
        guard let (unit, factor) = units.first(where: { text.hasSuffix($0.0) }),
              let value = Double(text.dropLast(unit.count)), value.isFinite, value >= 0 else { return nil }
        return Int64((value * factor).rounded())
    }

    private static func object(_ data: Data) throws(ParseError) -> [String: Any] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .malformed }
        return root
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func url(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text), ["https", "http"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}

/// Names that may reach brew's argument list or a command copied for the Terminal.
public enum HomebrewNames {
    /// `node`, `postgresql@18`, `owner/tap/tool`, `font-sf-mono`, `c++utilities`: letters, digits and `+_.@-`, with
    /// at most two `/` between tap parts. Never an option, never `..`.
    public static func isValid(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200, !name.contains(".."),
              name.range(of: #"^[A-Za-z0-9][A-Za-z0-9+_.@-]*(/[A-Za-z0-9][A-Za-z0-9+_.@-]*){0,2}$"#, options: .regularExpression) != nil
        else { return false }
        return true
    }
}
