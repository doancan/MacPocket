import Foundation

/// One package and how often it was installed, from Homebrew's public install analytics.
public struct HomebrewPopularity: Codable, Equatable, Sendable, Identifiable {
    public let kind: HomebrewPackageKind
    public let name: String
    /// Installs in the analytics period (`HomebrewAnalyticsPeriod`).
    public let installs: Int

    public var id: HomebrewPackageID { HomebrewPackageID(kind: kind, name: name) }

    public init(kind: HomebrewPackageKind, name: String, installs: Int) {
        self.kind = kind
        self.name = name
        self.installs = installs
    }
}

/// The most installed packages of one kind, most installed first, as read at `fetchedAt`.
public struct HomebrewPopularList: Codable, Equatable, Sendable {
    public let kind: HomebrewPackageKind
    public let items: [HomebrewPopularity]
    public let fetchedAt: Date

    public init(kind: HomebrewPackageKind, items: [HomebrewPopularity], fetchedAt: Date) {
        self.kind = kind
        self.items = items
        self.fetchedAt = fetchedAt
    }

    /// Only the names brew can install here (`brew formulae` / `brew casks`), in the same order.
    public func available(in names: Set<String>) -> [HomebrewPopularity] {
        items.filter { names.contains($0.name) }
    }
}

/// The span the install counts add up, as formulae.brew.sh publishes them.
public enum HomebrewAnalyticsPeriod: Int, CaseIterable, Identifiable, Sendable {
    case month = 30, quarter = 90, year = 365

    public var id: Int { rawValue }
    public var days: Int { rawValue }
}

/// Homebrew's public install analytics on formulae.brew.sh: anonymous totals for the last 30, 90 or 365 days, the same
/// numbers the website shows. Homebrew has no categories; the kind (formula or cask) is the only grouping it publishes.
public enum HomebrewAnalytics {
    /// Kept per kind: enough for any filter and for install counts next to search results, small on disk.
    public static let keptPerKind = 500

    /// Formulae count installs asked for by name (`install-on-request`), so dependencies pulled in by others do not
    /// crowd the list; casks are only ever installed by name.
    public static func url(for kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) -> URL {
        let folder = switch kind {
        case .formula: "install-on-request"
        case .cask: "cask-install"
        }
        return URL(string: "https://formulae.brew.sh/api/analytics/\(folder)/\(period.days)d.json")!
    }

    /// Reads `{"items": [{"number": 1, "formula": "gh", "count": "381,644", …}, …]}` (`"cask"` for casks).
    /// Names from a third-party tap (`owner/tap/tool`) are left out: installing one would add that tap, and several
    /// are Linux-only. Anything that is not a valid package name is dropped before it can reach brew's arguments.
    public static func parse(_ data: Data, kind: HomebrewPackageKind, fetchedAt: Date) throws(HomebrewParsers.ParseError) -> HomebrewPopularList {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = root["items"] as? [[String: Any]] else { throw .malformed }
        let key = kind == .formula ? "formula" : "cask"
        var seen = Set<String>()
        var items: [HomebrewPopularity] = []
        for entry in entries {
            guard let name = entry[key] as? String, !name.contains("/"), HomebrewNames.isValid(name),
                  let installs = installCount(entry["count"]), seen.insert(name).inserted else { continue }
            items.append(HomebrewPopularity(kind: kind, name: name, installs: installs))
            if items.count == keptPerKind { break }
        }
        // The file is already in rank order.
        return HomebrewPopularList(kind: kind, items: items, fetchedAt: fetchedAt)
    }

    /// `"381,644"` as the site prints it, or a plain number.
    static func installCount(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        guard let text = value as? String else { return nil }
        let digits = text.filter { $0 != "," && $0 != "." && $0 != " " }
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII) else { return nil }
        return Int(digits)
    }
}

/// Why the popular list could not be read.
public enum HomebrewPopularError: Error, Equatable, Sendable, LocalizedError {
    case unreachable
    case http(Int)
    case malformed
    /// The download was stopped (the section was left): not a failure to report or to fall back from.
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .cancelled: nil
        case .unreachable: String(localized: "formulae.brew.sh’e ulaşılamadı. İnternet bağlantını denetle.")
        case .http(let status): String(localized: "formulae.brew.sh yanıt vermedi (HTTP \(status)).")
        case .malformed: String(localized: "Homebrew’un analiz verisi okunamadı.")
        }
    }
}

/// Downloads one kind's analytics. A protocol so tests never touch the network.
public protocol HomebrewAnalyticsFetching: Sendable {
    func data(for kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) async throws(HomebrewPopularError) -> Data
}

/// A plain HTTPS GET with no cookies, credentials or URL cache; nothing about the person or the Mac is sent.
public struct HomebrewAnalyticsHTTP: HomebrewAnalyticsFetching {
    /// The formulae file is about 1.7 MB; a response far beyond that is not the analytics.
    static let sizeLimit = 16 * 1_024 * 1_024

    public init() {}

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    public func data(for kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) async throws(HomebrewPopularError) -> Data {
        var request = URLRequest(url: HomebrewAnalytics.url(for: kind, period: period))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MacPocket", forHTTPHeaderField: "User-Agent")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await BoundedDownload.data(for: request, session: Self.session, limit: Self.sizeLimit)
        } catch let error as URLError where error.code == .cancelled {
            throw .cancelled
        } catch is BoundedDownload.TooLarge {
            throw .malformed
        } catch {
            throw Task.isCancelled ? .cancelled : .unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw .malformed }
        guard (200..<300).contains(http.statusCode) else { throw .http(http.statusCode) }
        return data
    }
}

/// The last list of each kind and period, kept in the Caches folder so Discover opens at once and still has a list offline.
public struct HomebrewPopularCache: Sendable {
    /// The analytics are totals over 30 days or more; a day-old list is still the same list.
    public static let maximumAge: TimeInterval = 24 * 60 * 60

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    private func file(_ kind: HomebrewPackageKind, _ period: HomebrewAnalyticsPeriod) -> URL {
        directory.appending(path: "homebrew-popular-\(kind.rawValue)-\(period.days)d.json", directoryHint: .notDirectory)
    }

    public func read(_ kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) -> HomebrewPopularList? {
        guard let data = try? Data(contentsOf: file(kind, period)),
              let list = try? JSONDecoder().decode(HomebrewPopularList.self, from: data), list.kind == kind else { return nil }
        // The file is outside the app: its names become `brew` arguments, so they pass the same check as downloaded ones.
        return HomebrewPopularList(kind: kind, items: list.items.filter { HomebrewNames.isValid($0.name) }, fetchedAt: list.fetchedAt)
    }

    public func write(_ list: HomebrewPopularList, period: HomebrewAnalyticsPeriod) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: file(list.kind, period), options: .atomic)
    }

    /// Fresh for a day; a list dated in the future (the clock was changed) is read again.
    public static func isFresh(_ list: HomebrewPopularList, now: Date) -> Bool {
        let age = now.timeIntervalSince(list.fetchedAt)
        return age >= 0 && age < maximumAge
    }
}

/// The popular list of one kind: from the cache while it is fresh, otherwise downloaded; when the download fails, the
/// cached list is shown and marked as old.
public struct HomebrewPopularLoader: Sendable {
    public struct Result: Equatable, Sendable {
        public let list: HomebrewPopularList
        /// The download failed and this is the list read before.
        public let isStale: Bool
    }

    private let source: any HomebrewAnalyticsFetching
    private let cache: HomebrewPopularCache?
    private let now: @Sendable () -> Date

    public init(source: any HomebrewAnalyticsFetching, cache: HomebrewPopularCache?, now: @escaping @Sendable () -> Date = Date.init) {
        self.source = source
        self.cache = cache
        self.now = now
    }

    /// `force` downloads even when the cached list is fresh (Refresh).
    public func load(_ kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod, force: Bool = false) async throws(HomebrewPopularError) -> Result {
        let cached = cache?.read(kind, period: period)
        if !force, let cached, HomebrewPopularCache.isFresh(cached, now: now()) {
            return Result(list: cached, isStale: false)
        }
        do throws(HomebrewPopularError) {
            let data = try await source.data(for: kind, period: period)
            let list: HomebrewPopularList
            do { list = try HomebrewAnalytics.parse(data, kind: kind, fetchedAt: now()) } catch { throw .malformed }
            // Only a cache: a list that cannot be saved is still shown, and downloaded again next time.
            try? cache?.write(list, period: period)
            return Result(list: list, isStale: false)
        } catch {
            guard error != .cancelled, let cached else { throw error }
            return Result(list: cached, isStale: true)
        }
    }
}

// MARK: - Discover rows

/// Discover's kind filter. Homebrew publishes no categories, so formula or cask is the only grouping offered.
public enum HomebrewKindFilter: String, CaseIterable, Identifiable, Sendable {
    case all, formulae, casks

    public var id: String { rawValue }

    public func includes(_ kind: HomebrewPackageKind) -> Bool {
        switch self {
        case .all: true
        case .formulae: kind == .formula
        case .casks: kind == .cask
        }
    }
}

/// A Discover package measured against what is installed now.
public enum HomebrewDiscoverState: Equatable, Sendable {
    case notInstalled
    case installed
    /// Installed, and brew has a newer version.
    case updateAvailable(HomebrewOutdatedItem)
}

/// One row of Discover: a popular package or a search hit, with what `brew info` and the installed list say about it.
public struct HomebrewDiscoverRow: Identifiable, Equatable, Sendable {
    public let id: HomebrewPackageID
    /// A cask's display name ("Visual Studio Code"); a formula's name.
    public let title: String
    public let summary: String?
    public let homepage: URL?
    /// Installs in the analytics period; nil when the package is not among the counted ones.
    public let installs: Int?
    public let state: HomebrewDiscoverState

    public var name: String { id.name }
    public var kind: HomebrewPackageKind { id.kind }
    /// Disabled or deprecated by Homebrew, as far as the details tell.
    public let disabled: Bool

    public init(id: HomebrewPackageID, title: String, summary: String?, homepage: URL?, installs: Int?, state: HomebrewDiscoverState,
                disabled: Bool = false) {
        self.id = id
        self.title = title
        self.summary = summary
        self.homepage = homepage
        self.installs = installs
        self.state = state
        self.disabled = disabled
    }
}

public enum HomebrewDiscover {
    /// Packages per kind on the popular list: a screenful or two, read with one `brew info` per kind.
    public static let popularPerKind = 50

    /// The popular packages the filter keeps, most installed first. With both kinds, formulae and casks are merged by
    /// their install counts.
    public static func popular(formulae: [HomebrewPopularity], casks: [HomebrewPopularity], filter: HomebrewKindFilter) -> [HomebrewPopularity] {
        let shown = (filter.includes(.formula) ? Array(formulae.prefix(popularPerKind)) : [])
            + (filter.includes(.cask) ? Array(casks.prefix(popularPerKind)) : [])
        // Stable: equal counts keep the kind order (formulae first).
        return shown.enumerated().sorted { ($0.element.installs, -$0.offset) > ($1.element.installs, -$1.offset) }.map(\.element)
    }

    /// Rows for `ids` in their order. Titles and descriptions come from `details` or, for what is installed, from the
    /// installed list; the state is worked out from `inventory` each time, so a row changes as soon as the lists do.
    public static func rows(_ ids: [HomebrewPackageID], installs: [HomebrewPackageID: Int], details: [HomebrewPackageID: HomebrewPackage],
                            inventory: HomebrewInventory?, filter: HomebrewKindFilter) -> [HomebrewDiscoverRow] {
        let installed = Dictionary((inventory?.packages ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.filter { filter.includes($0.kind) }.map { id in
            let package = installed[id]
            let known = details[id] ?? package
            let state: HomebrewDiscoverState = if let package {
                inventory?.outdatedItem(for: package).map(HomebrewDiscoverState.updateAvailable) ?? .installed
            } else {
                .notInstalled
            }
            return HomebrewDiscoverRow(id: id, title: known?.title ?? id.name, summary: known?.summary, homepage: known?.homepage,
                                       installs: installs[id], state: state, disabled: known?.disabled ?? false)
        }
    }

    /// The command that installs the package in a terminal, with the kind spelled out.
    public static func installCommand(_ id: HomebrewPackageID) -> String {
        "brew install \(id.kind.flag) \(id.name)"
    }

    /// The package's page on formulae.brew.sh.
    public static func webPage(_ id: HomebrewPackageID) -> URL? {
        guard HomebrewNames.isValid(id.name), !id.name.contains("/") else { return nil }
        return URL(string: "https://formulae.brew.sh/\(id.kind == .formula ? "formula" : "cask")/\(id.name)")
    }
}
