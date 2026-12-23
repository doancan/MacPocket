import Combine
import Foundation
import MacPocketCore
import UsageCore
import MacPocketShared

public struct AIUsageNotice: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// The limit crossed the warning or critical threshold.
        case threshold(AlertLevel)
        /// The limit had reached the critical threshold and has reset since.
        case reset
    }
    public let accountID: UUID
    public let accountName: String
    public let limit: UsageLimit
    public let kind: Kind
}

/// Each account has its own board, request timestamps, backoff and alert window. ProviderID alone
/// is never used as the account key: two Claude accounts cannot replace one another's readings.
@MainActor
public final class AIUsageService: ObservableObject {
    public static let shared: AIUsageService = {
        #if DEBUG
        if AIUsageFixtures.requested { return AIUsageFixtures.makeService() }
        #endif
        return AIUsageService(discover: AIUsageDiscovery.signedInAccountsOnThisMac)
    }()
    public typealias ProviderFactory = @Sendable (AIUsageAccount, AIUsageSettings) -> any UsageProvider
    public typealias Discoverer = @Sendable () -> [AIUsageAccount]
    /// Looking for new sign-ins lists a few folders and Keychain attributes; this keeps it off the 30 s tick.
    static let discoveryInterval: TimeInterval = 10 * 60
    @Published public private(set) var settings: AIUsageSettings { didSet { cachedMenuBarReading = nil } }
    @Published public private(set) var boards: [UUID: UsageBoard] { didSet { cachedMenuBarReading = nil } }
    /// The menu bar asks for the reading on every refresh, and building it formats and localizes every account,
    /// while it changes only with the settings or a new reading.
    private var cachedMenuBarReading: MenuBarReading?
    @Published public private(set) var refreshing: Set<UUID> = []
    @Published public private(set) var active = false
    @Published public private(set) var storageError: String?
    public var onAlerts: (([AIUsageNotice]) -> Void)?
    private let defaults: UserDefaults
    private let cacheURL: URL?
    private let factory: ProviderFactory
    private let discover: Discoverer
    private let secrets: any AIUsageSecrets
    private var lastDiscovery: Date?
    private var providers: [UUID: any UsageProvider] = [:]
    /// When each account's last reading was applied; a reading thrown away by a restart does not count.
    private var attempts: [UUID: Date] = [:]
    /// Network failures in a row per account, which shorten the wait before the next try.
    private var networkFailures: [UUID: Int] = [:]
    private var alertStates: [UUID: NotificationState] = [:]
    private var generation = UUID()
    private var inFlight: Task<Void, Never>?
    private var inFlightID: UUID?
    private var polling: Task<Void, Never>?
    private var defaultsObserver: AnyCancellable?
    /// The stored settings as last read, so a write to any other key (a window frame, a slider) skips the decode.
    private var storedSettings: Data?

    public init(defaults: UserDefaults = .standard,
                cacheURL: URL? = FileManager.default.homeDirectoryForCurrentUser.appending(path: PocketIdentity.supportPathInHome)
                    .appending(path: "AIUsage/accounts.json"),
                factory: @escaping ProviderFactory = { AIUsageProviderFactory.make($0, settings: $1) },
                discover: @escaping Discoverer = { [] },
                secrets: any AIUsageSecrets = AIUsageKeyStore()) {
        self.defaults = defaults
        self.secrets = secrets
        self.cacheURL = cacheURL
        self.discover = discover
        self.factory = factory
        let loaded = AIUsageSettings.load(from: defaults)
        settings = loaded
        let cache = cacheURL.flatMap { url -> Cache? in
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4 * 1024 * 1024,
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Cache.self, from: data)
        }
        let sourceIDs = Dictionary(uniqueKeysWithValues: loaded.accounts.map { ($0.id, $0.source.cacheIdentity) })
        boards = cache?.boards.filter { cache?.sources[$0.key] == sourceIDs[$0.key] && sourceIDs[$0.key] != nil } ?? [:]
        alertStates = cache?.alerts.filter { cache?.sources[$0.key] == sourceIDs[$0.key] && sourceIDs[$0.key] != nil } ?? [:]
        storedSettings = defaults.data(forKey: AIUsageSettings.key)
        defaultsObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadSettingsIfStoredChanged() }
            }
    }

    public var enabledAccounts: [AIUsageAccount] { settings.accounts.filter(\.enabled) }
    public func snapshot(for account: AIUsageAccount) -> UsageSnapshot? { boards[account.id]?.snapshot(for: account.provider.providerID) }
    public func snapshot(for id: UUID) -> UsageSnapshot? {
        settings.accounts.first { $0.id == id }.flatMap(snapshot(for:))
    }

    /// The accounts the popover, the floating panel and the page's overview show (ADR 0027).
    public var panelAccounts: [AIUsageAccount] {
        enabledAccounts.filter { !settings.hidesAccount($0, snapshot: snapshot(for: $0), on: .panel) }
    }

    /// Enabled accounts the panels leave out, which the page lists under Hidden Limits with the limits taken off.
    public var accountsWithHiddenLimits: [AIUsageAccount] {
        enabledAccounts.filter { account in
            !account.showInPanel || settings.limitRows(for: account, snapshot: snapshot(for: account)).contains { !$0.placement.panel }
        }
    }

    /// The account's reading with only the limits shown in the panels.
    public func panelSnapshot(for account: AIUsageAccount) -> UsageSnapshot? {
        settings.visibleSnapshot(snapshot(for: account), of: account, on: .panel)
    }

    /// The limit the account's menu bar value shows.
    public func menuBarLimit(for account: AIUsageAccount) -> UsageLimit? {
        settings.menuBarLimit(snapshot(for: account), of: account)
    }

    /// Puts a limit on or takes it off the menu bar and the panels.
    public func place(_ limit: UsageLimit, of account: AIUsageAccount, menuBar: Bool, panel: Bool) {
        setSettings(settings.placing(limit, of: account.id, menuBar: menuBar, panel: panel))
    }

    /// Hides or shows every reported limit of the account's model group (an Antigravity group's five-hour and
    /// weekly limits) on both surfaces.
    public func setGroup(_ group: String, of account: AIUsageAccount, shown: Bool) {
        let limits = snapshot(for: account)?.limits.filter { AIUsageSettings.group(of: $0) == group } ?? []
        setSettings(limits.reduce(settings) { $0.placing($1, of: account.id, menuBar: shown, panel: shown) })
    }

    /// Pins the limit the account's menu bar value shows; `nil` returns to the most used limit.
    public func pinMenuBarLimit(_ limit: UsageLimit?, of account: AIUsageAccount) {
        setSettings(settings.pinning(limit, of: account.id))
    }

    public func setEnabled(_ value: Bool) {
        guard active != value else { return }
        active = value
        restart()
    }

    public func stop() { setEnabled(false) }

    /// Stops polling and drops the per-account providers (their sessions and caches); they are made again on the next
    /// refresh. Boards, settings and alert state stay, so the menu bar shows the last quotas when switched on again.
    public func releaseForModuleStop() {
        setEnabled(false)
        providers = [:]
    }

    public func setSettings(_ proposed: AIUsageSettings) {
        let value = proposed.normalized
        guard value != settings else { return }
        let old = settings
        settings = value
        settings.save(to: defaults)
        storedSettings = defaults.data(forKey: AIUsageSettings.key)
        reconcile(old: old)
    }

    public func add(_ account: AIUsageAccount) -> Bool {
        guard canAdd(account) else { return false }
        setSettings(settings.adding(account))
        return true
    }

    private func canAdd(_ account: AIUsageAccount) -> Bool {
        account.source.isValid && !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && settings.accounts.count < AIUsageSettings.accountLimit
            && !settings.accounts.contains { $0.source.identity == account.source.identity || $0.id == account.id }
    }

    /// Adds an account whose API key the user typed in. Nothing is stored for an account that cannot be added, so an
    /// existing account's key is never overwritten, and a key whose account then fails to save is taken out again.
    public func add(_ account: AIUsageAccount, key: String) throws -> Bool {
        guard case .zaiKey(let reference, _) = account.source, canAdd(account) else { return false }
        try secrets.save(key, for: reference)
        guard add(account) else { secrets.delete(reference); return false }
        return true
    }

    public func update(_ account: AIUsageAccount) {
        guard let index = settings.accounts.firstIndex(where: { $0.id == account.id }), account.source.isValid,
              !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !settings.accounts.contains(where: { $0.id != account.id && $0.source.identity == account.source.identity }) else { return }
        var updated = settings
        updated.accounts[index] = account
        setSettings(updated)
    }

    public func remove(_ id: UUID) {
        let source = settings.accounts.first { $0.id == id }?.source
        setSettings(settings.removing(id))
        if case .zaiKey(let reference, _) = source { secrets.delete(reference) }
    }

    private func reloadSettingsIfStoredChanged() {
        let stored = defaults.data(forKey: AIUsageSettings.key)
        guard stored != storedSettings else { return }
        storedSettings = stored
        let value = AIUsageSettings.load(from: defaults)
        guard value != settings else { return }
        let old = settings
        settings = value
        reconcile(old: old)
    }

    private func reconcile(old: AIUsageSettings) {
        let current = Dictionary(uniqueKeysWithValues: settings.accounts.map { ($0.id, $0) })
        for previous in old.accounts where current[previous.id]?.source != previous.source {
            boards[previous.id] = nil
            attempts[previous.id] = nil
            networkFailures[previous.id] = nil
            alertStates[previous.id] = nil
        }
        let previous = Dictionary(uniqueKeysWithValues: old.accounts.map { ($0.id, $0) })
        let accountsChanged = previous.count != current.count || settings.accounts.contains { account in
            guard let before = previous[account.id] else { return true }
            return before.source != account.source || before.enabled != account.enabled
        }
        let requestsChanged = accountsChanged || old.refreshMinutes != settings.refreshMinutes
            || old.renewsExpiredSessions != settings.renewsExpiredSessions
        // The cache holds readings per account source; names, thresholds and display settings are not in it.
        if old.accounts.map(\.source.cacheIdentity) != settings.accounts.map(\.source.cacheIdentity)
            || old.accounts.map(\.id) != settings.accounts.map(\.id) {
            persist()
        }
        if requestsChanged {
            providers = [:]
            restart()
        } else if old.warning != settings.warning || old.critical != settings.critical {
            // The providers grade limits with the thresholds; the next reading uses the new ones, and the one in
            // flight still lands, since the colours and alerts read the thresholds from the settings.
            providers = [:]
        }
    }

    private func restart() {
        generation = UUID()
        inFlight?.cancel()
        inFlight = nil
        inFlightID = nil
        refreshing = []
        polling?.cancel()
        polling = nil
        guard active else { return }
        polling = Task { @MainActor [weak self] in
            await self?.discoverAccounts()
            await self?.refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                guard let self, active else { break }
                await discoverAccounts()
                await refresh()
            }
        }
    }

    /// Adds accounts that the CLIs on this Mac signed in to since the last look, at most every ten minutes.
    public func discoverAccounts(now: Date = .now) async {
        if let lastDiscovery, !lastDiscovery.hasPassed(Self.discoveryInterval, now: now) { return }
        lastDiscovery = now
        let discover = self.discover
        let found = await Task.detached(priority: .utility) { discover() }.value
        guard active else {
            // Nothing was added, so the next start looks again.
            lastDiscovery = nil
            return
        }
        setSettings(settings.addingDiscovered(found))
    }

    private func provider(for account: AIUsageAccount) -> any UsageProvider {
        if let provider = providers[account.id] { return provider }
        let provider = factory(account, settings)
        providers[account.id] = provider
        return provider
    }

    /// The first retry after a network failure; each further failure doubles it, up to the refresh interval.
    static let networkRetryDelay: TimeInterval = 30
    /// Time after a limit's reset before it is read again, so the provider reports the new window.
    static let resetGrace: TimeInterval = 30

    public func nextRefresh(for account: AIUsageAccount, manual: Bool = false, now: Date = .now) -> Date {
        let source = provider(for: account)
        let board = boards[account.id] ?? UsageBoard()
        let minimum = UsageRefresher.nextRequestDate(board, provider: source, now: now, manual: manual)
        guard !manual, let attempt = attempts[account.id], !attempt.predatesClockChange(now: now) else { return minimum }
        let interval = Double(settings.refreshMinutes * 60)
        var next = attempt.addingTimeInterval(interval)
        if let failures = networkFailures[account.id], failures > 0 {
            let backoff = Self.networkRetryDelay * pow(2, Double(min(failures - 1, 10)))
            next = attempt.addingTimeInterval(min(interval, backoff))
        }
        // A limit that resets before the next regular reading is read again right after its reset, so the bar
        // doesn't show the old window's value as current. Only resets after the last reading count: a reset that
        // already passed is read once, not on every tick.
        let snapshot = board.snapshot(for: account.provider.providerID)
        if let reset = snapshot?.limits.compactMap(\.resetsAt).filter({ $0 > attempt }).min() {
            next = min(next, reset.addingTimeInterval(Self.resetGrace))
        }
        return max(minimum, next)
    }

    /// When Refresh can next send a request, or nil when it would send one now: the providers' minimum gap
    /// between requests and their rate limits make an earlier press do nothing.
    public func nextManualRefresh(now: Date = .now) -> Date? {
        let next = enabledAccounts.map { nextRefresh(for: $0, manual: true, now: now) }.min()
        guard let next, next > now else { return nil }
        return next
    }

    public func refresh(manual: Bool = false, only id: UUID? = nil, now: Date = .now) async {
        guard active else { return }
        if let inFlight { await inFlight.value; return }
        let due = enabledAccounts.filter { (id == nil || $0.id == id) && nextRefresh(for: $0, manual: manual, now: now) <= now }
        guard !due.isEmpty else { return }
        let requests = due.map { account in (account, boards[account.id] ?? UsageBoard(), provider(for: account)) }
        let currentGeneration = generation, token = UUID()
        inFlightID = token
        refreshing = Set(due.map(\.id))
        let task = Task { @MainActor [weak self] in
            // Each account's reading shows as soon as it arrives, so a slow one holds back only itself.
            await withTaskGroup(of: (AIUsageAccount, UsageBoard).self) { group in
                for (account, board, provider) in requests {
                    group.addTask {
                        (account, await UsageRefresher.refresh(board, providers: [provider], now: now, manual: manual))
                    }
                }
                for await (account, board) in group {
                    self?.apply(board, to: account, now: now, generation: currentGeneration)
                }
            }
            guard let self, !Task.isCancelled, self.active, self.generation == currentGeneration else { return }
            self.persist()
            if self.inFlightID == token { self.inFlight = nil; self.inFlightID = nil; self.refreshing = [] }
        }
        inFlight = task
        await task.value
    }

    private func apply(_ board: UsageBoard, to account: AIUsageAccount, now: Date, generation expected: UUID) {
        guard !Task.isCancelled, active, generation == expected else { return }
        boards[account.id] = board
        attempts[account.id] = now
        if case .stale(let reason)? = board.snapshot(for: account.provider.providerID)?.status,
           AIUsageText.isNetworkProblem(reason) {
            networkFailures[account.id, default: 0] += 1
        } else {
            networkFailures[account.id] = nil
        }
        refreshing.remove(account.id)
        evaluateAlerts([account.id], now: now)
    }

    private func evaluateAlerts(_ ids: [UUID], now: Date) {
        guard settings.alertsEnabled else { return }
        var notices: [AIUsageNotice] = []
        for account in enabledAccounts where ids.contains(account.id) {
            guard let snapshot = snapshot(for: account), snapshot.status == .ok else { continue }
            var state = alertStates[account.id] ?? NotificationState()
            // Hidden limits are still evaluated, so their flags follow the windows; only their notices are dropped.
            // Showing such a limit again does not alert for a crossing it already passed in this window.
            let alerts = { (limit: UsageLimit) in self.settings.alertsAbout(limit.id, of: account) }
            // Before the thresholds: a new window that is critical again replaces the flag this reads.
            if settings.resetAlertsEnabled {
                notices += AIUsageResetEvaluator.evaluate(snapshot, state: &state, critical: settings.critical, now: now)
                    .filter(alerts).map {
                    AIUsageNotice(accountID: account.id, accountName: account.name, limit: $0, kind: .reset)
                }
            }
            let crossed = ThresholdEvaluator.evaluate(snapshot, state: &state, warning: settings.warning, critical: settings.critical)
            alertStates[account.id] = state
            // Critical supersedes warning when a reading crosses both at once.
            let criticalIDs = Set(crossed.filter { $0.level == .critical }.map { $0.limit.id })
            notices += crossed.filter { ($0.level == .critical || !criticalIDs.contains($0.limit.id)) && alerts($0.limit) }.map {
                AIUsageNotice(accountID: account.id, accountName: account.name, limit: $0.limit, kind: .threshold($0.level))
            }
        }
        if !notices.isEmpty { onAlerts?(notices) }
    }

    private struct Cache: Codable { var boards: [UUID: UsageBoard]; var alerts: [UUID: NotificationState]; var sources: [UUID: String] }
    private func persist() {
        guard let cacheURL else { return }
        do {
            let root = cacheURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(Cache(boards: boards, alerts: alertStates,
                sources: Dictionary(uniqueKeysWithValues: settings.accounts.map { ($0.id, $0.source.cacheIdentity) })))
            try data.write(to: cacheURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
            storageError = nil
        } catch { storageError = String(localized: "Kota önbelleği kaydedilemedi; mevcut oturumdaki değerler korunuyor.") }
    }

    /// Accounts the menu bar item shows side by side; the rest are counted as "+N".
    public static let menuBarAccountLimit = 3

    /// The accounts pinned to the menu bar item, in order, without those whose every limit is off the menu bar.
    public var menuBarAccounts: [AIUsageAccount] {
        enabledAccounts.filter { !settings.hidesAccount($0, snapshot: snapshot(for: $0), on: .menuBar) }
    }

    /// Short labels for the menu bar accounts that share a provider with another one (`AIUsageAccountLabel`).
    public var menuBarLabels: [UUID: String] {
        AIUsageAccountLabel.labels(for: menuBarAccounts,
                                   defaultLabel: String(localized: "AIUsage.menuBar.defaultAccount", defaultValue: "Ana"))
    }

    public var menuBarReading: MenuBarReading {
        if let cachedMenuBarReading { return cachedMenuBarReading }
        let reading = makeMenuBarReading()
        cachedMenuBarReading = reading
        return reading
    }

    private func makeMenuBarReading() -> MenuBarReading {
        let accounts = menuBarAccounts
        let selected = Array(accounts.prefix(Self.menuBarAccountLimit))
        let labels = menuBarLabels
        let pieces: [(String, String)] = selected.map { account in
            let prefix = account.provider.shortName + (labels[account.id].map { ":" + $0 } ?? "")
            guard let snapshot = snapshot(for: account), let limit = menuBarLimit(for: account) else { return (prefix + " —", prefix + " " + Self.percent(100)) }
            let percent = Self.percent(settings.mode.percent(limit.percentUsed))
            return (prefix + " " + percent + (AIUsageText.needsAttention(snapshot) ? "!" : ""), prefix + " " + Self.percent(100) + "!")
        }
        let hidden = accounts.count - Self.menuBarAccountLimit
        let suffix = hidden > 0 ? " +\(hidden)" : ""
        let used = accounts.compactMap { menuBarLimit(for: $0)?.percentUsed }.max()
        let text = pieces.isEmpty ? String(localized: "AI Kullanımı") : pieces.map(\.0).joined(separator: " · ") + suffix
        let descriptions = enabledAccounts.map(spokenQuota)
        return MenuBarReading(lines: [text], reserve: [pieces.isEmpty ? text : pieces.map(\.1).joined(separator: " · ") + suffix],
            fraction: used.map { min(1, max(0, $0 / 100)) }, magnitude: used,
            accessibility: String(localized: "AI Kullanımı") + ": " + descriptions.joined(separator: "; "), thresholdValue: used)
    }

    /// One account for VoiceOver: "Claude (t): Kalan kota 60%", followed by the problem when it needs attention.
    public func spokenQuota(_ account: AIUsageAccount) -> String {
        let snapshot = snapshot(for: account)
        guard let limit = menuBarLimit(for: account) else { return account.name + ": " + AIUsageText.status(snapshot) }
        let quota = account.name + ": " + settings.mode.localizedTitle + " " + Self.percent(settings.mode.percent(limit.percentUsed))
        return AIUsageText.needsAttention(snapshot) ? quota + ", " + AIUsageText.status(snapshot) : quota
    }

    /// What the menu bar item's image shows, for VoiceOver: every pinned account with its quota.
    public var menuBarImageDescription: String {
        String(localized: "AI Kullanımı") + ": " + menuBarAccounts.map(spokenQuota).joined(separator: "; ")
    }

    /// "%28" or "28%": written like every other percentage of the app and of macOS in this language and region.
    public static func percent(_ value: Double) -> String {
        MenuBarFormatter.percent(value, decimals: false)
    }

    public func diagnostics() -> String {
        settings.accounts.map { account in
            let count = snapshot(for: account)?.limits.count ?? 0
            return account.provider.localizedTitle + " [" + account.id.uuidString.prefix(8) + "]: "
                + AIUsageText.status(snapshot(for: account)) + " (\(count))"
        }.joined(separator: "\n")
    }

    #if DEBUG
    public func setFixtureBoards(_ fixtures: [UUID: UsageBoard]) { boards = fixtures }
    #endif
}
