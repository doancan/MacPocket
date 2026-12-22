import Foundation
import XCTest
import UsageCore
@testable import MacPocketAIUsage
import MacPocketTestSupport

/// Settings written by another version: a downgrade, or an import of settings exported by a newer build.
@MainActor
final class AIUsageSettingsCompatibilityTests: XCTestCase {
    private let known = AIUsageAccount(name: "Work", source: .codexFile(path: "/tmp/work/auth.json"))
    private let futureID = UUID()
    private lazy var futureAccount: [String: Any] = [
        "id": futureID.uuidString, "name": "Future", "source": ["futureSource": ["token": "ref"]],
        "enabled": true, "showInMenuBar": false
    ]
    /// A source kind this build knows, with a value only a newer build has.
    private let futureRegionAccount: [String: Any] = [
        "id": UUID().uuidString, "name": "GLM", "source": ["zaiKey": ["reference": UUID().uuidString, "region": "mars"]],
        "enabled": true, "showInMenuBar": true
    ]

    /// Stored settings with one account this build can read, two it cannot, and changed settings.
    private func storedSettings(mode: String = "used") throws -> Data {
        let knownJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(known))
        let settings: [String: Any] = [
            "accounts": [knownJSON, futureAccount, futureRegionAccount],
            "mode": mode, "warning": 50.0, "renewsExpiredSessions": false, "dismissedSources": ["codex:/tmp/old/auth.json"],
            "limitPlacements": [futureID.uuidString + "|session": ["menuBar": false, "panel": true, "label": "Session"]]
        ]
        return try JSONSerialization.data(withJSONObject: settings)
    }

    private func storedObject(_ defaults: UserDefaults) throws -> [String: Any] {
        let data = try XCTUnwrap(defaults.data(forKey: AIUsageSettings.key))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func storedAccounts(_ defaults: UserDefaults) throws -> [NSDictionary] {
        try XCTUnwrap(storedObject(defaults)["accounts"] as? [NSDictionary])
    }

    func testLoadKeepsTheReadableAccountsAndSettingsWhenOneAccountHasAnUnknownSource() throws {
        let defaults = temporaryDefaults()
        defaults.set(try storedSettings(), forKey: AIUsageSettings.key)
        let settings = AIUsageSettings.load(from: defaults)
        XCTAssertEqual(settings.accounts, [known])
        XCTAssertEqual(settings.mode, .used)
        XCTAssertEqual(settings.warning, 50)
        XCTAssertFalse(settings.renewsExpiredSessions)
        XCTAssertEqual(settings.dismissedSources, ["codex:/tmp/old/auth.json"])
    }

    func testSavingKeepsTheAccountsThisVersionCannotRead() throws {
        let defaults = temporaryDefaults()
        defaults.set(try storedSettings(), forKey: AIUsageSettings.key)
        var settings = AIUsageSettings.load(from: defaults)
        var work = try XCTUnwrap(settings.accounts.first)
        work.name = "Renamed"
        settings.accounts = [work]
        settings.save(to: defaults)
        let accounts = try storedAccounts(defaults)
        XCTAssertEqual(accounts.count, 3)
        XCTAssertEqual(accounts[0]["name"] as? String, "Renamed")
        XCTAssertTrue(accounts.contains(futureAccount as NSDictionary))
        XCTAssertTrue(accounts.contains(futureRegionAccount as NSDictionary))
        let placements = try XCTUnwrap(storedObject(defaults)["limitPlacements"] as? [String: Any])
        XCTAssertNotNil(placements[futureID.uuidString + "|session"], "The unread account keeps its limit placements")
    }

    func testAnUnknownDisplayModeKeepsTheAccounts() throws {
        let defaults = temporaryDefaults()
        defaults.set(try storedSettings(mode: "futureMode"), forKey: AIUsageSettings.key)
        let settings = AIUsageSettings.load(from: defaults)
        XCTAssertEqual(settings.accounts, [known])
        XCTAssertEqual(settings.mode, .remaining)
        XCTAssertFalse(settings.renewsExpiredSessions)
    }

    func testFindingAccountsDoesNotReplaceSettingsWithAnUnknownSource() async throws {
        let defaults = temporaryDefaults()
        defaults.set(try storedSettings(), forKey: AIUsageSettings.key)
        let found = AIUsageAccount(name: "Personal", source: .codexFile(path: "/tmp/personal/auth.json"))
        let service = AIUsageService(defaults: defaults, cacheURL: nil, factory: { _, _ in EmptyProvider() },
                                     discover: { [found] })
        service.setEnabled(true)
        await service.discoverAccounts()
        service.stop()
        let reloaded = AIUsageSettings.load(from: defaults)
        XCTAssertEqual(reloaded.accounts.map(\.name), ["Work", "Personal"])
        XCTAssertFalse(reloaded.renewsExpiredSessions)
        XCTAssertEqual(reloaded.warning, 50)
        XCTAssertEqual(try storedAccounts(defaults).count, 4)
    }

    func testUnreadableStoredSettingsAreKeptBeforeBeingReplaced() {
        let defaults = temporaryDefaults()
        let unreadable = Data("not settings".utf8)
        defaults.set(unreadable, forKey: AIUsageSettings.key)
        var settings = AIUsageSettings.load(from: defaults)
        settings.accounts = [known]
        settings.save(to: defaults)
        XCTAssertEqual(AIUsageSettings.load(from: defaults).accounts, [known])
        XCTAssertEqual(defaults.data(forKey: "MacPocket.aiUsage.settings.v1.unreadable"), unreadable)
    }

    func testAccountsThatAreNotAListMakeTheStoredSettingsUnreadable() throws {
        let defaults = temporaryDefaults()
        let damaged = try JSONSerialization.data(withJSONObject: ["accounts": ["Work": "codex"], "warning": 50.0])
        defaults.set(damaged, forKey: AIUsageSettings.key)
        var settings = AIUsageSettings.load(from: defaults)
        XCTAssertEqual(settings.warning, 65, "Damaged settings are not read in part")
        settings.accounts = [known]
        settings.save(to: defaults)
        XCTAssertEqual(defaults.data(forKey: "MacPocket.aiUsage.settings.v1.unreadable"), damaged)
    }

    func testALaterUnreadableValueDoesNotReplaceTheFirstBackup() {
        let defaults = temporaryDefaults()
        let first = Data("first".utf8)
        defaults.set(first, forKey: AIUsageSettings.key)
        var settings = AIUsageSettings()
        settings.accounts = [known]
        settings.save(to: defaults)
        defaults.set(Data("second".utf8), forKey: AIUsageSettings.key)
        settings.warning = 50
        settings.save(to: defaults)
        XCTAssertEqual(AIUsageSettings.load(from: defaults).warning, 50)
        XCTAssertEqual(defaults.data(forKey: "MacPocket.aiUsage.settings.v1.unreadable"), first)
    }

    /// Earlier builds read the accounts as one strict list, so readable accounts must still be written that way.
    func testReadableAccountsAreWrittenAsEarlierBuildsReadThem() throws {
        let defaults = temporaryDefaults()
        var settings = AIUsageSettings()
        settings.accounts = [
            known, AIUsageAccount(name: "Claude", source: .claudeProfile(directory: "/tmp/claude", service: nil)),
            AIUsageAccount(name: "GLM", source: .zaiKey(reference: UUID(), region: .global), menuBarLimitID: "monthly")
        ]
        settings.save(to: defaults)
        let accounts = try XCTUnwrap(storedObject(defaults)["accounts"])
        let strict = try JSONDecoder().decode([AIUsageAccount].self, from: JSONSerialization.data(withJSONObject: accounts))
        XCTAssertEqual(strict, settings.accounts)
    }
}

private struct EmptyProvider: UsageProvider {
    let id: ProviderID = .openai
    func fetch() async throws -> FetchOutcome {
        FetchOutcome(snapshot: .init(provider: .openai, fetchedAt: .now, limits: [], status: .ok), requestSent: false)
    }
}
