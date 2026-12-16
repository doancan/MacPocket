import Foundation
import UsageCore

/// Where a limit's quota appears: the menu bar item, and the panels (the menu bar popover, the floating panel and
/// the AI Usage page's overview). The page lists the limits left out of the panels under Hidden Limits.
public enum AIUsageSurface: Sendable, CaseIterable {
    case menuBar, panel
}

/// One limit of one account: the account's id and the limit's id as the provider's reply names it (`session`,
/// `weekly_scoped#Opus`, `antigravity_5h#3p-5h`). Nothing is listed ahead of time, so a limit a provider starts
/// reporting gets its own key the first time it is read (ADR 0027).
public struct AIUsageLimitKey: Hashable, Sendable {
    public let accountID: UUID
    public let limitID: String

    public init(accountID: UUID, limitID: String) {
        self.accountID = accountID
        self.limitID = limitID
    }

    /// `<account UUID>|<limit id>`. A UUID has no `|`, so the first one separates the two.
    public var stored: String { accountID.uuidString + "|" + limitID }

    public init?(stored: String) {
        guard let separator = stored.firstIndex(of: "|"), let id = UUID(uuidString: String(stored[..<separator])) else {
            return nil
        }
        let limitID = String(stored[stored.index(after: separator)...])
        guard !limitID.isEmpty else { return nil }
        self.init(accountID: id, limitID: limitID)
    }
}

/// A limit's choice of surfaces. Only a limit taken off a surface is stored: a limit without an entry shows
/// everywhere, so a new limit is never hidden by default and an empty store shows what the app showed before.
public struct AIUsageLimitPlacement: Codable, Equatable, Sendable {
    public var menuBar: Bool
    public var panel: Bool
    /// The limit's last reported label, which names it while the provider does not report it (an Antigravity
    /// model group's title comes from this label).
    public var label: String

    public init(menuBar: Bool = true, panel: Bool = true, label: String = "") {
        self.menuBar = menuBar
        self.panel = panel
        self.label = label
    }

    /// Off both surfaces: the limit appears only under Hidden Limits, and alerts only with the opt-in.
    public var isHidden: Bool { !menuBar && !panel }
    public var isDefault: Bool { menuBar && panel }

    public func shows(on surface: AIUsageSurface) -> Bool {
        switch surface {
        case .menuBar: menuBar
        case .panel: panel
        }
    }

    private enum CodingKeys: String, CodingKey { case menuBar, panel, label }

    /// A missing value means shown, so a damaged entry never hides a limit.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        menuBar = (try? c.decodeIfPresent(Bool.self, forKey: .menuBar)) ?? true
        panel = (try? c.decodeIfPresent(Bool.self, forKey: .panel)) ?? true
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
    }
}

/// A limit as the customize list shows it: reported now, or remembered from a placement while the provider does
/// not report it.
public struct AIUsageLimitRow: Identifiable, Equatable, Sendable {
    public let key: AIUsageLimitKey
    /// The current reading, or a stand-in with the remembered label and no usage.
    public let limit: UsageLimit
    public let placement: AIUsageLimitPlacement
    public let reported: Bool
    /// Drives the account's menu bar value instead of the most used limit.
    public let pinned: Bool
    public var id: String { key.stored }
}

extension AIUsageSettings {
    /// Placements kept at most; each is a short key and label, far below the settings' 256 KB load limit.
    static let placementLimit = 512
    static let limitIDLimit = 256

    public func placement(_ key: AIUsageLimitKey) -> AIUsageLimitPlacement {
        limitPlacements[key.stored] ?? AIUsageLimitPlacement()
    }

    public func shows(_ limitID: String, of account: AIUsageAccount, on surface: AIUsageSurface) -> Bool {
        placement(AIUsageLimitKey(accountID: account.id, limitID: limitID)).shows(on: surface)
    }

    /// The reading with only the limits shown on the surface. The status and time stay, so a problem still shows.
    public func visibleSnapshot(_ snapshot: UsageSnapshot?, of account: AIUsageAccount,
                                on surface: AIUsageSurface) -> UsageSnapshot? {
        guard let snapshot else { return nil }
        let limits = snapshot.limits.filter { shows($0.id, of: account, on: surface) }
        guard limits.count != snapshot.limits.count else { return snapshot }
        return UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt, limits: limits, status: snapshot.status)
    }

    /// The account has nothing to show on the surface: it is taken off it, or it reports limits and every one is
    /// taken off. An account without limits yet (signing in, loading, an error) still shows, with its status.
    public func hidesAccount(_ account: AIUsageAccount, snapshot: UsageSnapshot?, on surface: AIUsageSurface) -> Bool {
        switch surface {
        case .menuBar: if !account.showInMenuBar { return true }
        case .panel: if !account.showInPanel { return true }
        }
        guard let limits = snapshot?.limits, !limits.isEmpty else { return false }
        return !limits.contains { shows($0.id, of: account, on: surface) }
    }

    /// The limit the account's menu bar value shows: the pinned limit while it is reported and on the menu bar,
    /// otherwise the headline (the most used provider-wide limit) of the limits on the menu bar.
    public func menuBarLimit(_ snapshot: UsageSnapshot?, of account: AIUsageAccount) -> UsageLimit? {
        guard let visible = visibleSnapshot(snapshot, of: account, on: .menuBar) else { return nil }
        if let pinned = account.menuBarLimitID, let limit = visible.limits.first(where: { $0.id == pinned }) { return limit }
        return visible.headlineLimit
    }

    /// The limit appears on neither surface, by its own placement or its account's.
    public func isHidden(_ limitID: String, of account: AIUsageAccount) -> Bool {
        let placement = placement(AIUsageLimitKey(accountID: account.id, limitID: limitID))
        return !(account.showInMenuBar && placement.menuBar) && !(account.showInPanel && placement.panel)
    }

    /// Hidden limits alert only when the user asked for it; a limit shown on one surface alerts.
    public func alertsAbout(_ limitID: String, of account: AIUsageAccount) -> Bool {
        alertsForHiddenLimits || !isHidden(limitID, of: account)
    }

    /// Every limit of the account the user can place: the reported ones in the provider's order, then the
    /// remembered ones the provider does not report now.
    public func limitRows(for account: AIUsageAccount, snapshot: UsageSnapshot?) -> [AIUsageLimitRow] {
        let reported = snapshot?.limits ?? []
        let reportedIDs = Set(reported.map(\.id))
        let remembered = limitPlacements.compactMap { stored, placement -> (AIUsageLimitKey, AIUsageLimitPlacement)? in
            guard let key = AIUsageLimitKey(stored: stored), key.accountID == account.id,
                  !reportedIDs.contains(key.limitID) else { return nil }
            return (key, placement)
        }.sorted { $0.0.limitID < $1.0.limitID }
        func row(_ key: AIUsageLimitKey, _ limit: UsageLimit, reported: Bool) -> AIUsageLimitRow {
            AIUsageLimitRow(key: key, limit: limit, placement: placement(key), reported: reported,
                            pinned: account.menuBarLimitID == key.limitID)
        }
        return reported.map { row(AIUsageLimitKey(accountID: account.id, limitID: $0.id), $0, reported: true) }
            + remembered.map { key, placement in
                row(key, UsageLimit(id: key.limitID, label: placement.label, percentUsed: 0, resetsAt: nil, severity: .normal),
                    reported: false)
            }
    }

    /// Sets a limit's surfaces and remembers its label. Taking the pinned limit off the menu bar unpins it, so the
    /// value falls back to the headline instead of pointing at a limit that is not shown.
    public func placing(_ limit: UsageLimit, of accountID: UUID, menuBar: Bool, panel: Bool) -> Self {
        var value = self
        let key = AIUsageLimitKey(accountID: accountID, limitID: limit.id)
        value.limitPlacements[key.stored] = AIUsageLimitPlacement(menuBar: menuBar, panel: panel, label: limit.label)
        if !menuBar, let index = value.accounts.firstIndex(where: { $0.id == accountID }),
           value.accounts[index].menuBarLimitID == limit.id {
            value.accounts[index].menuBarLimitID = nil
        }
        return value
    }

    /// Pins a limit to the account's menu bar value (and puts it on the menu bar), or unpins with `nil`.
    public func pinning(_ limit: UsageLimit?, of accountID: UUID) -> Self {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return self }
        var value = self
        if let limit {
            let current = placement(AIUsageLimitKey(accountID: accountID, limitID: limit.id))
            value = value.placing(limit, of: accountID, menuBar: true, panel: current.panel)
        }
        value.accounts[index].menuBarLimitID = limit?.id
        return value
    }

    /// The model group an Antigravity limit belongs to, as the server names it ("Claude and GPT models"); its
    /// five-hour and weekly limits share it. Other providers report one limit per model, so they have no group.
    public static func group(of limit: UsageLimit) -> String? {
        guard limit.id.hasPrefix(AntigravityQuota.idPrefix), !limit.label.isEmpty else { return nil }
        return limit.label
    }

    /// Placements of accounts that still exist, only those that differ from the default, bounded in number and
    /// size. Entries of limits the provider stopped reporting stay.
    func normalizedPlacements(accounts: Set<UUID>) -> [String: AIUsageLimitPlacement] {
        let kept = limitPlacements.compactMap { stored, placement -> (String, AIUsageLimitPlacement)? in
            guard !placement.isDefault, let key = AIUsageLimitKey(stored: stored), accounts.contains(key.accountID),
                  key.limitID.utf8.count <= Self.limitIDLimit else { return nil }
            var bounded = placement
            bounded.label = String(placement.label.prefix(80))
            return (key.stored, bounded)
        }.sorted { $0.0 < $1.0 }.prefix(Self.placementLimit)
        // Keys differing only in the UUID's letter case name the same limit; the first one is kept.
        return Dictionary(Array(kept), uniquingKeysWith: { first, _ in first })
    }
}
