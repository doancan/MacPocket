import Foundation
import UsageCore

public enum AIUsageProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, codex, grok, antigravity, glm
    public var id: String { rawValue }
    public var localizedTitle: String {
        switch self {
        case .claude: String(localized: "Claude")
        case .codex: String(localized: "Codex / ChatGPT")
        case .grok: String(localized: "Grok")
        case .antigravity: String(localized: "Antigravity")
        case .glm: String(localized: "GLM (Z.ai)")
        }
    }
    public var shortName: String {
        switch self {
        case .claude: String(localized: "Cl"); case .codex: String(localized: "Cdx"); case .grok: String(localized: "Gr")
        case .antigravity: String(localized: "Ag")
        case .glm: String(localized: "GLM")
        }
    }
    public var providerID: ProviderID {
        switch self {
        case .claude: .claude; case .codex: .openai; case .grok: .xai; case .antigravity: .antigravity; case .glm: .zai
        }
    }
    public var symbol: String {
        switch self {
        case .claude: "sparkle"; case .codex: "terminal"; case .grok: "xmark"; case .antigravity: "chevron.up.circle"
        case .glm: "z.square"
        }
    }
    public var loginHelp: String {
        switch self {
        case .claude: String(localized: "Claude Code’da bu profile giriş yap, sonra yenile.")
        case .codex: String(localized: "Bu hesabın CODEX_HOME klasöründe codex login çalıştır, sonra auth.json dosyasını seç.")
        case .grok: String(localized: "Bu hesabın Grok CLI oturumunu aç, sonra auth.json dosyasını seç.")
        case .antigravity: String(localized: "Terminal’de agy login çalıştır veya Antigravity uygulamasında giriş yap, sonra yenile.")
        case .glm: String(localized: "Z.ai hesabındaki API anahtarını gir. Anahtar yalnız bu Mac’in Anahtar Zinciri’nde saklanır.")
        }
    }
}

public enum AIUsageSource: Codable, Equatable, Sendable {
    case claudeKeychain(service: String, account: String)
    case claudeProfile(directory: String, service: String?)
    case codexFile(path: String)
    case grokFile(path: String)
    /// Antigravity's single Google sign-in in the login Keychain (service "gemini", account "antigravity").
    case antigravityKeychain
    /// An API key that MacPocket keeps in its own Keychain item, named by `reference`; the key is never stored here.
    case zaiKey(reference: UUID, region: ZAIRegion)

    public var provider: AIUsageProvider {
        switch self {
        case .claudeKeychain, .claudeProfile: .claude
        case .codexFile: .codex
        case .grokFile: .grok
        case .antigravityKeychain: .antigravity
        case .zaiKey: .glm
        }
    }
    public var location: String {
        switch self {
        case .claudeKeychain(let service, _): service
        case .claudeProfile(let directory, _): directory
        case .codexFile(let path), .grokFile(let path): path
        case .antigravityKeychain: AntigravityCredential.keychainService
        case .zaiKey(_, let region): AIUsageKeyStore.service + " · " + (region.quotaURL.host ?? "")
        }
    }
    public var identity: String {
        switch self {
        case .claudeKeychain(let service, let account): "claude-keychain:\(service):\(account)"
        case .claudeProfile(let directory, _): "claude-profile:\(URL(fileURLWithPath: directory).standardizedFileURL.path)"
        case .codexFile(let path): "codex:\(URL(fileURLWithPath: path).standardizedFileURL.path)"
        case .grokFile(let path): "grok:\(URL(fileURLWithPath: path).standardizedFileURL.path)"
        case .antigravityKeychain: "antigravity-keychain:\(AntigravityCredential.keychainService):\(AntigravityCredential.keychainAccount)"
        case .zaiKey(let reference, _): "zai-key:\(reference.uuidString)"
        }
    }
    var cacheIdentity: String {
        if case .claudeProfile(_, let service) = self { return identity + "|" + (service ?? "") }
        if case .zaiKey(_, let region) = self { return identity + "|" + region.rawValue }
        return identity
    }
    public var isValid: Bool {
        switch self {
        case .claudeKeychain(let service, let account):
            service.hasPrefix("Claude Code-credentials") && !account.isEmpty && service.utf8.count < 1024
        case .claudeProfile(let directory, let service):
            Self.validPath(directory) && (service == nil || service!.hasPrefix("Claude Code-credentials"))
        case .codexFile(let path), .grokFile(let path): Self.validPath(path)
        case .antigravityKeychain, .zaiKey: true
        }
    }
    private static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count < 4096 && !path.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }
}

public struct AIUsageAccount: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var source: AIUsageSource
    public var enabled: Bool
    public var showInMenuBar: Bool
    /// Shown in the popover, the floating panel and the page's overview. Off keeps the account tracked and listed
    /// under Hidden Limits; `enabled` off pauses it instead.
    public var showInPanel: Bool
    /// The limit the menu bar value shows; `nil` shows the most used provider-wide limit (ADR 0027).
    public var menuBarLimitID: String?
    public var provider: AIUsageProvider { source.provider }
    public init(id: UUID = UUID(), name: String, source: AIUsageSource, enabled: Bool = true, showInMenuBar: Bool = true,
                showInPanel: Bool = true, menuBarLimitID: String? = nil) {
        self.id = id
        self.name = name
        self.source = source
        self.enabled = enabled
        self.showInMenuBar = showInMenuBar
        self.showInPanel = showInPanel
        self.menuBarLimitID = menuBarLimitID
    }
    private enum CodingKeys: String, CodingKey { case id, name, source, enabled, showInMenuBar, showInPanel, menuBarLimitID }
    /// Accounts saved before the panel and pin options keep showing everywhere with the headline limit.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        source = try c.decode(AIUsageSource.self, forKey: .source)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        showInMenuBar = try c.decode(Bool.self, forKey: .showInMenuBar)
        showInPanel = (try? c.decodeIfPresent(Bool.self, forKey: .showInPanel)) ?? true
        menuBarLimitID = try? c.decodeIfPresent(String.self, forKey: .menuBarLimitID)
    }
}

public enum AIUsageDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case remaining, used
    public var id: String { rawValue }
    public var localizedTitle: String {
        switch self { case .remaining: String(localized: "Kalan kota"); case .used: String(localized: "Kullanılan kota") }
    }
    public func percent(_ used: Double) -> Double {
        let safe = used.isFinite ? min(100, max(0, used)) : 0
        return self == .remaining ? 100 - safe : safe
    }
}

public struct AIUsageSettings: Codable, Equatable, Sendable {
    public static let key = "MacPocket.aiUsage.settings.v1"
    public var accounts: [AIUsageAccount] = []
    public var mode = AIUsageDisplayMode.remaining
    public var refreshMinutes = 5
    public var warning = 65.0
    public var critical = 85.0
    public var alertsEnabled = false
    /// With alerts on, also tells when a limit that reached the critical level has reset.
    public var resetAlertsEnabled = true
    public var floatingPanel = false
    public var floatingHorizontal = false
    /// Runs the signed-in CLI briefly when a Claude token has expired, so idle accounts stay current.
    public var renewsExpiredSessions = true
    /// Identities of found accounts the user removed; finding them again never brings them back.
    public var dismissedSources: [String] = []
    /// Limits taken off the menu bar or the panels, keyed by `AIUsageLimitKey.stored`; a limit without an entry
    /// shows everywhere (ADR 0027).
    public var limitPlacements: [String: AIUsageLimitPlacement] = [:]
    /// Alerts also for limits hidden from both the menu bar and the panels.
    public var alertsForHiddenLimits = false
    /// Stored accounts this build cannot read, written back after `accounts` so that no save drops them.
    var unreadAccounts: [AIUsageUnreadAccount] = []
    static let dismissedLimit = 128
    static let storedLimit = 256 * 1024
    /// Stored settings that could not be read at all, kept here before new settings first replace them.
    package static let unreadableKey = key + ".unreadable"
    public static let accountLimit = 32
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case accounts, mode, refreshMinutes, warning, critical, alertsEnabled, resetAlertsEnabled, floatingPanel, floatingHorizontal
        case renewsExpiredSessions, dismissedSources, limitPlacements, alertsForHiddenLimits
    }
    /// Each value is read on its own: one written by a newer version, or a damaged one, falls back to its default
    /// instead of losing every other setting with it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        (accounts, unreadAccounts) = try Self.decodeAccounts(c)
        mode = (try? c.decodeIfPresent(AIUsageDisplayMode.self, forKey: .mode)) ?? .remaining
        refreshMinutes = (try? c.decodeIfPresent(Int.self, forKey: .refreshMinutes)) ?? 5
        warning = (try? c.decodeIfPresent(Double.self, forKey: .warning)) ?? 65
        critical = (try? c.decodeIfPresent(Double.self, forKey: .critical)) ?? 85
        alertsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .alertsEnabled)) ?? false
        resetAlertsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .resetAlertsEnabled)) ?? true
        floatingPanel = (try? c.decodeIfPresent(Bool.self, forKey: .floatingPanel)) ?? false
        floatingHorizontal = (try? c.decodeIfPresent(Bool.self, forKey: .floatingHorizontal)) ?? false
        renewsExpiredSessions = (try? c.decodeIfPresent(Bool.self, forKey: .renewsExpiredSessions)) ?? true
        dismissedSources = (try? c.decodeIfPresent([String].self, forKey: .dismissedSources)) ?? []
        limitPlacements = (try? c.decodeIfPresent([String: AIUsageLimitPlacement].self, forKey: .limitPlacements)) ?? [:]
        alertsForHiddenLimits = (try? c.decodeIfPresent(Bool.self, forKey: .alertsForHiddenLimits)) ?? false
    }

    /// Reads the accounts one by one; one this build cannot read is kept as stored rather than failing the others.
    /// Accounts that are not a list fail the whole value, so it is kept as unreadable instead of saved without them.
    private static func decodeAccounts(_ c: KeyedDecodingContainer<CodingKeys>) throws -> ([AIUsageAccount], [AIUsageUnreadAccount]) {
        guard c.contains(.accounts), try !c.decodeNil(forKey: .accounts) else { return ([], []) }
        var list = try c.nestedUnkeyedContainer(forKey: .accounts)
        var accounts: [AIUsageAccount] = [], unread: [AIUsageUnreadAccount] = []
        while !list.isAtEnd {
            // A failed decode does not move past the element, so the same element is then kept as stored.
            if let account = try? list.decode(AIUsageAccount.self) { accounts.append(account) }
            else if let account = try? list.decode(AIUsageUnreadAccount.self) { unread.append(account) }
            else { break }
        }
        return (accounts, unread)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var list = c.nestedUnkeyedContainer(forKey: .accounts)
        try list.encode(contentsOf: accounts)
        try list.encode(contentsOf: unreadAccounts)
        try c.encode(mode, forKey: .mode)
        try c.encode(refreshMinutes, forKey: .refreshMinutes)
        try c.encode(warning, forKey: .warning)
        try c.encode(critical, forKey: .critical)
        try c.encode(alertsEnabled, forKey: .alertsEnabled)
        try c.encode(resetAlertsEnabled, forKey: .resetAlertsEnabled)
        try c.encode(floatingPanel, forKey: .floatingPanel)
        try c.encode(floatingHorizontal, forKey: .floatingHorizontal)
        try c.encode(renewsExpiredSessions, forKey: .renewsExpiredSessions)
        try c.encode(dismissedSources, forKey: .dismissedSources)
        try c.encode(limitPlacements, forKey: .limitPlacements)
        try c.encode(alertsForHiddenLimits, forKey: .alertsForHiddenLimits)
    }
    public var normalized: Self {
        var value = self
        var ids = Set<UUID>(), sources = Set<String>()
        value.accounts = Array(accounts.filter {
            $0.source.isValid && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && ids.insert($0.id).inserted && sources.insert($0.source.identity).inserted
        }.prefix(Self.accountLimit)).map { account in
            var a = account
            a.name = String(a.name.prefix(80))
            if let pinned = a.menuBarLimitID, pinned.isEmpty || pinned.utf8.count > Self.limitIDLimit { a.menuBarLimitID = nil }
            return a
        }
        value.refreshMinutes = min(60, max(5, refreshMinutes))
        value.warning = warning.isFinite ? min(98, max(1, warning)) : 65
        value.critical = critical.isFinite ? min(100, max(value.warning + 1, critical)) : max(value.warning + 1, 85)
        let tracked = Set(value.accounts.map(\.source.identity))
        var dismissed = Set<String>()
        value.dismissedSources = Array(dismissedSources.filter { !tracked.contains($0) && dismissed.insert($0).inserted }
            .suffix(Self.dismissedLimit))
        let accountIDs = Set(value.accounts.map(\.id))
        value.unreadAccounts = Array(unreadAccounts.filter { $0.id.map { !accountIDs.contains($0) } ?? true }
            .prefix(Self.accountLimit))
        value.limitPlacements = normalizedPlacements(accounts: accountIDs.union(value.unreadAccounts.compactMap(\.id)))
        return value
    }

    /// Adds the found accounts that are neither tracked nor removed by the user, up to the account limit.
    public func addingDiscovered(_ found: [AIUsageAccount]) -> Self {
        var value = self
        var known = Set(accounts.map(\.source.identity)).union(dismissedSources)
        for account in found where account.source.isValid && known.insert(account.source.identity).inserted {
            guard value.accounts.count < Self.accountLimit else { break }
            value.accounts.append(account)
        }
        return value
    }

    /// Removes an account; one the user removes is remembered so that finding it again does not bring it back.
    public func removing(_ id: UUID) -> Self {
        var value = self
        guard let index = value.accounts.firstIndex(where: { $0.id == id }) else { return value }
        value.dismissedSources.append(value.accounts.remove(at: index).source.identity)
        return value
    }

    /// Adding an account by hand takes it off the removed list.
    public func adding(_ account: AIUsageAccount) -> Self {
        var value = self
        value.accounts.append(account)
        value.dismissedSources.removeAll { $0 == account.source.identity }
        return value
    }
    public static func load(from defaults: UserDefaults) -> Self {
        decoded(defaults.data(forKey: key))?.normalized ?? Self()
    }
    public func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(normalized) else { return }
        let stored = defaults.data(forKey: Self.key)
        guard data != stored else { return }
        // Only the first unreadable value is kept; a later one must not replace it.
        if let stored, Self.decoded(stored) == nil, defaults.object(forKey: Self.unreadableKey) == nil {
            defaults.set(stored, forKey: Self.unreadableKey)
        }
        defaults.set(data, forKey: Self.key)
    }
    fileprivate static func decoded(_ data: Data?) -> Self? {
        guard let data, data.count <= storedLimit else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

package enum AIUsageSettingsTransfer {
    /// The copy of unreadable settings belongs to this Mac, so settings export leaves it out and Reset and import
    /// keep it.
    package static let localStateKeys: Set<String> = [AIUsageSettings.unreadableKey]

    /// Runs a reset or import the person asked for, then deletes the API keys of the accounts it removed: nothing
    /// else knows their references afterwards. Only for those two; a key cannot be brought back, so settings that
    /// changed in any other way never delete one.
    package static func replacingSettings(in defaults: UserDefaults, secrets: any AIUsageSecrets, _ replace: () throws -> Void) rethrows {
        let before = keyReferences(in: defaults)
        try replace()
        for reference in before where isGone(reference, from: defaults) { secrets.delete(reference) }
    }

    private static func keyReferences(in defaults: UserDefaults) -> [UUID] {
        AIUsageSettings.load(from: defaults).accounts.compactMap { account in
            if case .zaiKey(let reference, _) = account.source { reference } else { nil }
        }
    }

    /// Settings that cannot be read may still name the account, and so may one account in them this build cannot read:
    /// the reference has to be missing from the stored text itself.
    private static func isGone(_ reference: UUID, from defaults: UserDefaults) -> Bool {
        guard let stored = defaults.object(forKey: AIUsageSettings.key) else { return true }
        guard let data = stored as? Data, AIUsageSettings.decoded(data) != nil else { return false }
        return !String(decoding: data, as: UTF8.self).uppercased().contains(reference.uuidString)
    }
}

public enum AIUsageText {
    public static func limitTitle(_ limit: UsageLimit) -> String {
        if limit.id == "session" { return String(localized: "Oturum") }
        if limit.id == "monthly" { return String(localized: "Aylık") }
        if limit.id == "weekly_all" { return String(localized: "Haftalık") }
        if limit.id.hasPrefix("weekly_scoped#") {
            let model = String(limit.id.dropFirst("weekly_scoped#".count))
            return String(localized: "Haftalık (\(model))")
        }
        if limit.id == "weekly_scoped" { return String(localized: "Modele özel haftalık") }
        if limit.id.hasPrefix(AntigravityQuota.idPrefix) {
            // The group name comes from the server, as Antigravity shows it (for example "Claude and GPT models").
            let group = limit.label
            if limit.id.hasPrefix(AntigravityQuota.idPrefix + "5h#") { return String(localized: "Oturum (\(group))") }
            if limit.id.hasPrefix(AntigravityQuota.idPrefix + "weekly#") { return String(localized: "Haftalık (\(group))") }
            return String(localized: "Diğer limit (\(group))")
        }
        if limit.id == "tools_monthly" { return String(localized: "Aylık araç çağrısı") }
        if limit.id == "credits" { return String(localized: "Kredi") }
        // A limit the app does not know yet keeps the provider's own name, so several new ones stay apart.
        return limit.label.isEmpty ? String(localized: "Diğer limit") : limit.label
    }
    /// "17:05": a time of day on the 24-hour clock, whatever the language.
    public static func clockTime(_ date: Date) -> String {
        date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                 timeZone: .current, calendar: .current))
    }
    /// "2 sa 14 dk", "3 gün 4 sa", or seconds in the last minute: at most two units, in the given locale.
    public static func duration(from start: Date, to end: Date, locale: Locale) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = end.timeIntervalSince(start) < 60 ? [.second] : [.day, .hour, .minute]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: start, to: end) ?? end.formatted(date: .omitted, time: .shortened)
    }
    /// The reading failed because the network was down or did not answer, which passes by itself.
    static func isNetworkProblem(_ reason: String) -> Bool { reason.lowercased().contains("network") }
    /// What to do about a reading that could not be renewed. The reasons are the providers' own fixed texts.
    static func staleStatus(_ reason: String, provider: ProviderID) -> String {
        if isNetworkProblem(reason) { return String(localized: "Bağlantı sorunu; son değerler gösteriliyor.") }
        if reason.hasPrefix("Couldn't renew") {
            return String(localized: "Oturum kendiliğinden yenilenemedi; saatte bir yeniden denenir. Hemen düzeltmek için Claude Code’u bu profille bir kez aç. Son değerler gösteriliyor.")
        }
        switch provider {
        case .claude:
            return String(localized: "Claude oturumunun süresi doldu. Claude Code’u bu profille bir kez aç. Son değerler gösteriliyor.")
        case .openai:
            return String(localized: "Codex oturumu yenilenmeli: Codex’i bu hesapla bir kez çalıştır. Son değerler gösteriliyor.")
        case .xai:
            return String(localized: "Grok CLI oturumu yenilenmeli: Grok CLI’ı bir kez aç. Son değerler gösteriliyor.")
        case .antigravity:
            return String(localized: "Antigravity oturumu yenilenemedi: Antigravity uygulamasını veya agy’yi bir kez aç. Son değerler gösteriliyor.")
        case .zai:
            return String(localized: "Kota okunamadı; bir sonraki yenilemede yeniden denenir. Son değerler gösteriliyor.")
        }
    }
    /// A problem the user can act on, as opposed to a reading that is current or only waiting.
    public static func needsAttention(_ snapshot: UsageSnapshot?) -> Bool {
        switch snapshot?.status {
        case .stale, .error, .needsSignIn, .keychainDenied, .sourceMissing: true
        case .ok, .rateLimited, nil: false
        }
    }
    public static func status(_ snapshot: UsageSnapshot?) -> String {
        guard let snapshot else { return String(localized: "Henüz güncellenmedi") }
        switch snapshot.status {
        case .ok: return snapshot.limits.isEmpty ? String(localized: "Bu hesap için kota verisi sunulmadı.") : String(localized: "Güncel")
        case .needsSignIn:
            switch snapshot.provider {
            case .zai: return String(localized: "API anahtarı kabul edilmedi. Hesabı kaldırıp geçerli bir anahtarla yeniden ekle.")
            case .claude: return String(localized: "Giriş gerekli: Claude Code’da bu profille /login çalıştır ya da Hesaplar’da Profile Giriş Yap’ı kullan.")
            case .openai: return String(localized: "Giriş gerekli: bu hesabın CODEX_HOME klasöründe codex login çalıştır.")
            case .xai: return String(localized: "Giriş gerekli: Grok CLI’da grok login çalıştır.")
            case .antigravity: return String(localized: "Giriş gerekli: Terminal’de agy login çalıştır veya Antigravity uygulamasında giriş yap.")
            }
        case .sourceMissing: return String(localized: "Profil klasörü bulunamadı")
        case .keychainDenied: return String(localized: "Anahtar Zinciri erişimine izin verilmeli.")
        case .rateLimited(let until, _):
            return String(localized: "İstek sınırı nedeniyle bekleniyor; yeniden deneme: \(clockTime(until))")
        case .stale(let reason):
            return staleStatus(reason, provider: snapshot.provider)
        case .error(let message):
            if message == ClaudeProfileRouting.message {
                return String(localized: "Bu profil Claude Code’u Z.ai’ye yönlendiriyor; Claude hesabı olarak okunmaz. Kaldırıp GLM hesabı olarak API anahtarıyla ekle.")
            }
            if message == "Z.ai refused the request" { return String(localized: "Z.ai isteği reddetti. Anahtarın bir GLM Coding planına ait olduğunu kontrol et.") }
            if message == "Z.ai returned no usage" { return String(localized: "Z.ai bu anahtar için kota verisi döndürmedi.") }
            if message == AntigravityUsageProvider.clientNotRecognized || message.hasPrefix("Antigravity is not installed") {
                return String(localized: "Antigravity kurulumu okunamadı. Antigravity uygulamasını veya agy’yi güncelleyip yeniden dene.")
            }
            if message.hasPrefix("HTTP "), let code = Int(message.dropFirst(5)) { return String(localized: "Kota sorgusu başarısız (HTTP \(code)).") }
            return String(localized: "Kota verisi okunamadı. Oturumu ve bağlantıyı kontrol et.")
        }
    }
}
