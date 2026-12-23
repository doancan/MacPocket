import Foundation
import MacPocketCore
import MacPocketTestSupport
import UsageCore
import XCTest
@testable import MacPocketAIUsage
@testable import MacPocketApp

/// Settings › Reset and Import delete the API keys of the accounts they remove, and no other key.
@MainActor
final class SettingsResetAPIKeyTests: XCTestCase {
    /// Keeps keys in memory, so no test touches the real Keychain.
    private final class MemorySecrets: AIUsageSecrets, @unchecked Sendable {
        // Guarded by `lock`.
        private var keys: [UUID: String] = [:]
        private let lock = NSLock()
        var references: Set<UUID> { lock.withLock { Set(keys.keys) } }
        func save(_ key: String, for reference: UUID) throws { lock.withLock { keys[reference] = key } }
        func read(_ reference: UUID) throws -> String {
            guard let key = lock.withLock({ keys[reference] }) else { throw TokenReaderError.notFound }
            return key
        }
        func delete(_ reference: UUID) { lock.withLock { keys[reference] = nil } }
    }

    private let secrets = MemorySecrets()

    private func glm() -> AIUsageAccount {
        AIUsageAccount(name: "GLM", source: .zaiKey(reference: UUID(), region: .global))
    }

    private func reference(_ account: AIUsageAccount) throws -> UUID {
        guard case .zaiKey(let reference, _) = account.source else { throw TokenReaderError.malformed }
        return reference
    }

    private func store(_ accounts: [AIUsageAccount], in defaults: UserDefaults) throws {
        var settings = AIUsageSettings()
        settings.accounts = accounts
        settings.save(to: defaults)
        for account in accounts { try secrets.save("zai-test-key.0123456789", for: reference(account)) }
    }

    private func file(_ values: [String: Any]) throws -> Data {
        try SettingsTransfer.exportData(from: values, policy: .app)
    }

    func testResetDeletesTheKeysOfTheRemovedAccounts() throws {
        let target = temporaryDefaultsStore()
        try store([glm(), glm()], in: target.defaults)
        SettingsTransfer.resetApp(target.defaults, domain: target.suiteName, secrets: secrets)
        XCTAssertEqual(secrets.references, [])
    }

    func testImportKeepsTheKeysOfTheAccountsInTheFile() throws {
        let target = temporaryDefaultsStore(), kept = glm(), removed = glm()
        try store([kept, removed], in: target.defaults)
        var settings = AIUsageSettings()
        settings.accounts = [kept]
        try SettingsTransfer.importApp(file([AIUsageSettings.key: JSONEncoder().encode(settings)]), to: target.defaults,
                                       domain: target.suiteName, secrets: secrets)
        XCTAssertEqual(secrets.references, [try reference(kept)])
    }

    func testImportOfAFileWithoutAccountsDeletesTheirKeys() throws {
        let target = temporaryDefaultsStore()
        try store([glm()], in: target.defaults)
        try SettingsTransfer.importApp(file(["MacPocket.appearance": "dark"]), to: target.defaults, domain: target.suiteName, secrets: secrets)
        XCTAssertEqual(secrets.references, [])
    }

    func testARejectedImportKeepsTheKeys() throws {
        let target = temporaryDefaultsStore(), account = glm()
        try store([account], in: target.defaults)
        XCTAssertThrowsError(try SettingsTransfer.importApp(Data("{}".utf8), to: target.defaults, domain: target.suiteName, secrets: secrets))
        XCTAssertEqual(secrets.references, [try reference(account)])
    }

    func testAccountsThatCannotBeReadKeepTheirKeys() throws {
        let account = glm(), id = try reference(account)
        let newerAccount = #"{"accounts":[{"id":"\#(UUID())","newSource":{"key":"\#(id.uuidString.lowercased())"}}]}"#
        let unreadable: [Any] = [Data("not json".utf8), "text", Data(newerAccount.utf8)]
        for value in unreadable {
            let target = temporaryDefaultsStore()
            try store([account], in: target.defaults)
            try SettingsTransfer.importApp(file([AIUsageSettings.key: value]), to: target.defaults, domain: target.suiteName, secrets: secrets)
            XCTAssertEqual(secrets.references, [id])
        }
    }

    /// The service follows the stored settings; a value that vanished or broke there is not a request to delete keys.
    func testSettingsThatChangeOnTheirOwnKeepTheKeys() async throws {
        let target = temporaryDefaultsStore(), account = glm()
        try store([account], in: target.defaults)
        let service = AIUsageService(defaults: target.defaults, cacheURL: nil, secrets: secrets)
        XCTAssertEqual(service.settings.accounts, [account])
        target.defaults.set(Data("not json".utf8), forKey: AIUsageSettings.key)
        for _ in 0..<200 where !service.settings.accounts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.settings.accounts, [])
        XCTAssertEqual(secrets.references, [try reference(account)])
    }
}
