import Foundation
import XCTest
import MacPocketCore
import UsageCore
@testable import MacPocketAIUsage
import MacPocketTestSupport

private func limit(_ id: String, _ used: Double, label: String = "Limit") -> UsageLimit {
    UsageLimit(id: id, label: label, percentUsed: used, resetsAt: Date(timeIntervalSince1970: 2_000_000_000), severity: .normal)
}

private func snapshot(_ limits: [UsageLimit], status: FetchStatus = .ok) -> UsageSnapshot {
    UsageSnapshot(provider: .claude, fetchedAt: Date(timeIntervalSince1970: 1_900_000_000), limits: limits, status: status)
}

private func claudeAccount(_ name: String = "Work") -> AIUsageAccount {
    AIUsageAccount(name: name, source: .claudeKeychain(service: "Claude Code-credentials-\(name)", account: "test"))
}

final class AIUsageLimitVisibilityTests: XCTestCase {
    func testTheKeyIsTheAccountAndTheReportedLimitID() throws {
        let account = claudeAccount()
        let key = AIUsageLimitKey(accountID: account.id, limitID: "weekly_scoped#Claude | Fable")
        XCTAssertEqual(AIUsageLimitKey(stored: key.stored), key)
        XCTAssertNil(AIUsageLimitKey(stored: "not-a-uuid|session"))
        XCTAssertNil(AIUsageLimitKey(stored: account.id.uuidString + "|"))
    }

    func testAPlacementFollowsItsLimitAcrossRefreshes() {
        let account = claudeAccount()
        var settings = AIUsageSettings()
        settings.accounts = [account]
        settings = settings.placing(limit("weekly_scoped#Fable", 10), of: account.id, menuBar: false, panel: false)
        // A later reading is a new value with other numbers; the limit is found by its id.
        let later = snapshot([limit("session", 40), limit("weekly_scoped#Fable", 95)])
        XCTAssertEqual(settings.visibleSnapshot(later, of: account, on: .panel)?.limits.map(\.id), ["session"])
        XCTAssertEqual(settings.visibleSnapshot(later, of: account, on: .menuBar)?.limits.map(\.id), ["session"])
    }

    func testALimitReportedForTheFirstTimeShowsEverywhere() {
        let account = claudeAccount()
        var settings = AIUsageSettings()
        settings.accounts = [account]
        settings = settings.placing(limit("weekly_scoped#Opus", 10), of: account.id, menuBar: false, panel: false)
        let reading = snapshot([limit("session", 10), limit("weekly_scoped#Fable", 20)])
        for surface in AIUsageSurface.allCases {
            XCTAssertEqual(settings.visibleSnapshot(reading, of: account, on: surface), reading)
        }
    }

    func testAHiddenLimitIsRememberedWhileItIsNotReported() {
        let account = claudeAccount()
        var settings = AIUsageSettings()
        settings.accounts = [account]
        settings = settings.placing(limit("antigravity_5h#3p-5h", 10, label: "Claude and GPT models"), of: account.id,
                                    menuBar: false, panel: false).normalized
        let rows = settings.limitRows(for: account, snapshot: snapshot([limit("session", 5)]))
        XCTAssertEqual(rows.map(\.key.limitID), ["session", "antigravity_5h#3p-5h"])
        XCTAssertEqual(rows.map(\.reported), [true, false])
        XCTAssertEqual(rows[1].limit.label, "Claude and GPT models")
        XCTAssertTrue(rows[1].placement.isHidden)
    }

    func testSettingsRoundTripAndPrunePlacements() throws {
        let defaults = temporaryDefaults()
        let kept = claudeAccount("Kept"), removed = claudeAccount("Removed")
        var settings = AIUsageSettings()
        settings.accounts = [kept, removed]
        settings = settings.placing(limit("weekly_all", 0, label: "Weekly"), of: kept.id, menuBar: false, panel: true)
            .placing(limit("session", 0), of: kept.id, menuBar: true, panel: true)
            .placing(limit("session", 0), of: removed.id, menuBar: false, panel: false)
            .pinning(limit("session", 0), of: kept.id)
        settings.alertsForHiddenLimits = true
        settings = settings.removing(removed.id)
        settings.save(to: defaults)
        let loaded = AIUsageSettings.load(from: defaults)
        XCTAssertEqual(loaded, settings.normalized)
        // Only exceptions are stored: the default entry and the removed account's entry are gone.
        XCTAssertEqual(Array(loaded.limitPlacements.keys), [AIUsageLimitKey(accountID: kept.id, limitID: "weekly_all").stored])
        XCTAssertEqual(loaded.limitPlacements.values.first?.label, "Weekly")
        XCTAssertEqual(loaded.accounts.first?.menuBarLimitID, "session")
        XCTAssertTrue(loaded.alertsForHiddenLimits)
    }

    func testSettingsWithoutTheOptionsShowEverything() throws {
        let account = claudeAccount()
        let accountJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(account)) as? [String: Any])
        let older = accountJSON.filter { $0.key != "showInPanel" && $0.key != "menuBarLimitID" }
        let data = try JSONSerialization.data(withJSONObject: ["accounts": [older]])
        let settings = try JSONDecoder().decode(AIUsageSettings.self, from: data)
        XCTAssertEqual(settings.accounts.first?.showInPanel, true)
        XCTAssertNil(settings.accounts.first?.menuBarLimitID)
        XCTAssertTrue(settings.limitPlacements.isEmpty)
        XCTAssertFalse(settings.alertsForHiddenLimits)
    }

    func testADamagedPlacementStoreKeepsTheAccounts() throws {
        let account = claudeAccount()
        let accounts = try JSONSerialization.jsonObject(with: JSONEncoder().encode([account]))
        let data = try JSONSerialization.data(withJSONObject: ["accounts": accounts, "limitPlacements": ["x": 3], "alertsForHiddenLimits": "yes"])
        let settings = try JSONDecoder().decode(AIUsageSettings.self, from: data)
        XCTAssertEqual(settings.accounts, [account])
        XCTAssertTrue(settings.limitPlacements.isEmpty)
        XCTAssertFalse(settings.alertsForHiddenLimits)
        let partial = try JSONDecoder().decode(AIUsageLimitPlacement.self, from: Data(#"{"panel":false}"#.utf8))
        XCTAssertEqual(partial, AIUsageLimitPlacement(menuBar: true, panel: false))
    }

    func testTheMenuBarShowsTheHeadlineOfTheLimitsOnIt() {
        let account = claudeAccount()
        var settings = AIUsageSettings()
        settings.accounts = [account]
        let reading = snapshot([limit("session", 80), limit("weekly_all", 30), limit("weekly_scoped#Fable", 99)])
        // An empty store shows what the item showed before: the most used provider-wide limit.
        XCTAssertEqual(settings.menuBarLimit(reading, of: account)?.id, reading.headlineLimit?.id)
        XCTAssertEqual(settings.menuBarLimit(reading, of: account)?.id, "session")
        settings = settings.placing(limit("session", 0), of: account.id, menuBar: false, panel: true)
        XCTAssertEqual(settings.menuBarLimit(reading, of: account)?.id, "weekly_all")
        settings = settings.placing(limit("weekly_all", 0), of: account.id, menuBar: false, panel: true)
        // A per-model limit counts once it is the only one left.
        XCTAssertEqual(settings.menuBarLimit(reading, of: account)?.id, "weekly_scoped#Fable")
        settings = settings.placing(limit("weekly_scoped#Fable", 0), of: account.id, menuBar: false, panel: true)
        XCTAssertNil(settings.menuBarLimit(reading, of: account))
        XCTAssertTrue(settings.hidesAccount(account, snapshot: reading, on: .menuBar))
        XCTAssertFalse(settings.hidesAccount(account, snapshot: reading, on: .panel))
        // An account without limits yet keeps its place to show its status.
        XCTAssertFalse(settings.hidesAccount(account, snapshot: snapshot([], status: .needsSignIn), on: .menuBar))
        XCTAssertFalse(settings.hidesAccount(account, snapshot: nil, on: .menuBar))
    }

    func testAPinnedLimitDrivesTheMenuBarUntilItIsTakenOff() {
        let account = claudeAccount()
        var settings = AIUsageSettings()
        settings.accounts = [account]
        let reading = snapshot([limit("session", 80), limit("weekly_scoped#Fable", 20)])
        settings = settings.placing(limit("weekly_scoped#Fable", 0), of: account.id, menuBar: false, panel: true)
        // Pinning puts the limit back on the menu bar.
        settings = settings.pinning(limit("weekly_scoped#Fable", 0), of: account.id)
        let pinned = settings.accounts[0]
        XCTAssertEqual(settings.menuBarLimit(reading, of: pinned)?.id, "weekly_scoped#Fable")
        // A pin the provider no longer reports falls back to the headline.
        XCTAssertEqual(settings.menuBarLimit(snapshot([limit("session", 80)]), of: pinned)?.id, "session")
        settings = settings.placing(limit("weekly_scoped#Fable", 0), of: account.id, menuBar: false, panel: true)
        XCTAssertNil(settings.accounts[0].menuBarLimitID)
        XCTAssertEqual(settings.menuBarLimit(reading, of: settings.accounts[0])?.id, "session")
    }

    func testAnAccountTakenOffThePanelsStaysOnTheMenuBar() {
        var account = claudeAccount()
        account.showInPanel = false
        let settings = AIUsageSettings()
        let reading = snapshot([limit("session", 10)])
        XCTAssertTrue(settings.hidesAccount(account, snapshot: reading, on: .panel))
        XCTAssertFalse(settings.hidesAccount(account, snapshot: reading, on: .menuBar))
    }

    func testKeysDifferingOnlyInLetterCaseCollapseInsteadOfFailing() {
        let account = claudeAccount()
        var settings = AIUsageSettings()
        settings.accounts = [account]
        settings.limitPlacements = [
            account.id.uuidString.lowercased() + "|session": AIUsageLimitPlacement(menuBar: false, panel: false),
            account.id.uuidString.uppercased() + "|session": AIUsageLimitPlacement(menuBar: false, panel: false),
        ]
        XCTAssertEqual(settings.normalized.limitPlacements.count, 1)
        XCTAssertFalse(settings.normalized.shows("session", of: account, on: .panel))
    }

    func testAnAccountOffBothSurfacesHidesItsLimitsFromAlerts() {
        var account = claudeAccount()
        var settings = AIUsageSettings()
        account.showInMenuBar = false
        XCTAssertTrue(settings.alertsAbout("session", of: account))
        account.showInPanel = false
        XCTAssertFalse(settings.alertsAbout("session", of: account))
        // Off the panels by the account, off the menu bar by the limit.
        account.showInMenuBar = true
        settings.accounts = [account]
        settings = settings.placing(limit("weekly_all", 0), of: account.id, menuBar: false, panel: true)
        XCTAssertTrue(settings.isHidden("weekly_all", of: account))
        XCTAssertFalse(settings.isHidden("session", of: account))
    }

    func testOnlyAntigravityLimitsHaveAModelGroup() {
        XCTAssertEqual(AIUsageSettings.group(of: limit("antigravity_weekly#3p-weekly", 0, label: "Claude and GPT models")),
                       "Claude and GPT models")
        XCTAssertNil(AIUsageSettings.group(of: limit("weekly_scoped#Fable", 0, label: "Weekly (Fable)")))
    }

    func testHiddenLimitsAlertOnlyWithTheOptIn() {
        let account = claudeAccount()
        var settings = AIUsageSettings()
        settings.accounts = [account]
        settings = settings.placing(limit("weekly_all", 0), of: account.id, menuBar: false, panel: false)
            .placing(limit("session", 0), of: account.id, menuBar: false, panel: true)
        XCTAssertFalse(settings.alertsAbout("weekly_all", of: account))
        XCTAssertTrue(settings.alertsAbout("session", of: account))
        XCTAssertTrue(settings.alertsAbout("weekly_scoped#Fable", of: account))
        settings.alertsForHiddenLimits = true
        XCTAssertTrue(settings.alertsAbout("weekly_all", of: account))
    }
}

/// Returns the same two limits on every fetch, with the given usage.
private final class TwoLimitProvider: UsageProvider, @unchecked Sendable {
    let id: ProviderID = .claude
    private let lock = NSLock()
    private var readings: [(session: Double, weekly: Double)]
    private let reset: Date
    init(_ readings: [(session: Double, weekly: Double)], reset: Date) {
        self.readings = readings
        self.reset = reset
    }
    func fetch() async throws -> FetchOutcome {
        let reading = lock.withLock { readings.count > 1 ? readings.removeFirst() : readings[0] }
        let limits = [UsageLimit(id: "session", label: "Session", percentUsed: reading.session, resetsAt: reset, severity: .normal),
                      UsageLimit(id: "weekly_all", label: "Weekly", percentUsed: reading.weekly, resetsAt: reset, severity: .normal)]
        return FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: .now, limits: limits, status: .ok), requestSent: true)
    }
}

@MainActor
final class AIUsageLimitVisibilityServiceTests: XCTestCase {
    private func service(_ provider: TwoLimitProvider) -> (AIUsageService, AIUsageAccount) {
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil) { _, _ in provider }
        let account = claudeAccount()
        _ = service.add(account)
        var settings = service.settings
        settings.alertsEnabled = true
        service.setSettings(settings)
        service.setEnabled(true)
        return (service, account)
    }

    func testTheMenuBarReadingSkipsHiddenLimits() async {
        let (service, account) = service(TwoLimitProvider([(session: 90, weekly: 40)], reset: .now.addingTimeInterval(3_600)))
        await service.refresh(manual: true)
        XCTAssertEqual(service.menuBarReading.lines, ["Cl \(AIUsageService.percent(10))"])
        XCTAssertEqual(service.menuBarReading.thresholdValue, 90)
        service.place(limit("session", 0), of: account, menuBar: false, panel: true)
        XCTAssertEqual(service.menuBarReading.lines, ["Cl \(AIUsageService.percent(60))"])
        XCTAssertEqual(service.menuBarReading.thresholdValue, 40)
        XCTAssertEqual(service.panelSnapshot(for: account)?.limits.count, 2)
        service.place(limit("weekly_all", 0), of: account, menuBar: false, panel: true)
        XCTAssertTrue(service.menuBarAccounts.isEmpty)
        XCTAssertEqual(service.panelAccounts.map(\.id), [account.id])
        service.stop()
    }

    func testAHiddenLimitDoesNotAlertAndStaysQuietWhenShownAgain() async {
        let now = Date()
        let (service, account) = service(TwoLimitProvider([(session: 10, weekly: 10), (session: 95, weekly: 95)],
                                                          reset: now.addingTimeInterval(3_600)))
        var received: [AIUsageNotice] = []
        service.onAlerts = { received += $0 }
        await service.refresh(now: now)
        service.place(limit("weekly_all", 0), of: account, menuBar: false, panel: false)
        await service.refresh(manual: true, now: now.addingTimeInterval(60))
        XCTAssertEqual(Set(received.map(\.limit.id)), ["session"])
        XCTAssertEqual(received.map(\.kind), [.threshold(.critical)])
        // Shown again within the same window: the crossing was already recorded, so nothing new is told.
        received = []
        service.place(limit("weekly_all", 0), of: account, menuBar: true, panel: true)
        await service.refresh(manual: true, now: now.addingTimeInterval(120))
        XCTAssertTrue(received.isEmpty)
        service.stop()
    }

    func testAHiddenLimitDoesNotTellItsReset() async {
        let now = Date()
        let reset = now.addingTimeInterval(3_600)
        let (service, account) = service(TwoLimitProvider([(session: 95, weekly: 10), (session: 3, weekly: 10)], reset: reset))
        var received: [AIUsageNotice] = []
        service.onAlerts = { received += $0 }
        await service.refresh(now: now)
        XCTAssertEqual(received.map(\.kind), [.threshold(.critical)])
        service.place(limit("session", 0), of: account, menuBar: false, panel: false)
        received = []
        await service.refresh(manual: true, now: reset.addingTimeInterval(60))
        XCTAssertTrue(received.isEmpty)
        service.stop()
    }

    func testAHiddenLimitAlertsWithTheOptIn() async {
        let now = Date()
        let (service, account) = service(TwoLimitProvider([(session: 10, weekly: 95)], reset: now.addingTimeInterval(3_600)))
        service.place(limit("weekly_all", 0), of: account, menuBar: false, panel: false)
        var settings = service.settings
        settings.alertsForHiddenLimits = true
        service.setSettings(settings)
        var received: [AIUsageNotice] = []
        service.onAlerts = { received += $0 }
        await service.refresh(manual: true, now: now)
        XCTAssertEqual(received.map(\.limit.id), ["weekly_all"])
        service.stop()
    }

    /// A quota is written like the other percentages: with the sign first in Turkish.
    func testAQuotaIsWrittenLikeEveryOtherPercentage() {
        for value in [0, 28, 99.6, 140] { XCTAssertEqual(AIUsageService.percent(value), MenuBarFormatter.percent(value, decimals: false)) }
    }
}
