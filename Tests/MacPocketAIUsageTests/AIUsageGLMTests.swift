import Foundation
import MacPocketTestSupport
import UsageCore
import XCTest
@testable import MacPocketAIUsage

/// Keeps keys in memory, so no test touches the real Keychain.
final class MemorySecrets: AIUsageSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UUID: String] = [:]
    var failsToSave = false
    var stored: [UUID: String] { lock.withLock { keys } }
    func save(_ key: String, for reference: UUID) throws {
        if failsToSave { throw TokenReaderError.accessDenied }
        lock.withLock { keys[reference] = key }
    }
    func read(_ reference: UUID) throws -> String {
        guard let key = lock.withLock({ keys[reference] }) else { throw TokenReaderError.notFound }
        return key
    }
    func delete(_ reference: UUID) { lock.withLock { keys[reference] = nil } }
}

final class AIUsageGLMAccountTests: XCTestCase {
    private let key = "zai-test-key.0123456789"

    func testTheSettingsHoldOnlyTheReferenceNeverTheKey() throws {
        let id = UUID()
        var settings = AIUsageSettings()
        settings.accounts = [AIUsageAccount(id: id, name: "GLM", source: .zaiKey(reference: id, region: .china))]
        let data = try JSONEncoder().encode(settings)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(key))
        let decoded = try JSONDecoder().decode(AIUsageSettings.self, from: data)
        XCTAssertEqual(decoded.normalized.accounts.first?.source, .zaiKey(reference: id, region: .china))
        XCTAssertEqual(decoded.accounts.first?.provider, .glm)
    }

    func testEachKeyedAccountIsItsOwnSource() {
        let one = AIUsageSource.zaiKey(reference: UUID(), region: .global)
        let two = AIUsageSource.zaiKey(reference: UUID(), region: .global)
        XCTAssertNotEqual(one.identity, two.identity)
        XCTAssertTrue(one.isValid)
    }

    func testKeyValidation() {
        XCTAssertEqual(AIUsageKeyStore.validated("  \(key)\n"), key)
        XCTAssertNil(AIUsageKeyStore.validated(""))
        XCTAssertNil(AIUsageKeyStore.validated("short"))
        XCTAssertNil(AIUsageKeyStore.validated("two words-0123456789"))
        XCTAssertNil(AIUsageKeyStore.validated("anahtar-çok-0123456789"))
        XCTAssertNil(AIUsageKeyStore.validated(String(repeating: "a", count: 513)))
    }

    func testOnlyTheTwoQuotaAddressesAreAllowed() {
        XCTAssertTrue(AIUsageHTTPClient.allowedURLs.contains("https://api.z.ai/api/monitor/usage/quota/limit"))
        XCTAssertTrue(AIUsageHTTPClient.allowedURLs.contains("https://open.bigmodel.cn/api/monitor/usage/quota/limit"))
    }

    func testTheFactoryBuildsTheZAIProvider() {
        let id = UUID()
        let provider = AIUsageProviderFactory.make(AIUsageAccount(id: id, name: "GLM", source: .zaiKey(reference: id, region: .global)),
                                                   settings: AIUsageSettings())
        XCTAssertEqual(provider.id, .zai)
    }

    func testARejectedKeyExplainsWhatToDo() {
        let snapshot = UsageSnapshot(provider: .zai, fetchedAt: .now, limits: [], status: .needsSignIn)
        XCTAssertNotEqual(AIUsageText.status(snapshot), AIUsageText.status(UsageSnapshot(provider: .claude, fetchedAt: .now,
                                                                                          limits: [], status: .needsSignIn)))
    }
}

@MainActor
final class AIUsageGLMServiceTests: XCTestCase {
    private let key = "zai-test-key.0123456789"

    private func account() -> AIUsageAccount {
        let id = UUID()
        return AIUsageAccount(id: id, name: "GLM", source: .zaiKey(reference: id, region: .global))
    }

    func testAddingStoresTheKeyAndRemovingDeletesIt() throws {
        let secrets = MemorySecrets()
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: secrets)
        let glm = account()
        XCTAssertTrue(try service.add(glm, key: key))
        XCTAssertEqual(secrets.stored[glm.id], key)
        service.remove(glm.id)
        XCTAssertTrue(secrets.stored.isEmpty)
    }

    func testAnAccountThatCannotBeAddedLeavesNoKeyBehind() throws {
        let secrets = MemorySecrets()
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: secrets)
        let glm = account()
        XCTAssertTrue(try service.add(glm, key: key))
        let duplicate = AIUsageAccount(id: glm.id, name: "Again", source: .zaiKey(reference: UUID(), region: .global))
        XCTAssertFalse(try service.add(duplicate, key: key))
        XCTAssertEqual(Array(secrets.stored.keys), [glm.id])
    }

    func testAddingTheSameReferenceAgainKeepsTheTrackedKey() throws {
        let secrets = MemorySecrets()
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: secrets)
        let glm = account()
        XCTAssertTrue(try service.add(glm, key: key))
        let again = AIUsageAccount(name: "Again", source: glm.source)
        XCTAssertFalse(try service.add(again, key: "another-key-0123456789"))
        XCTAssertEqual(secrets.stored[glm.id], key)
    }

    func testAKeyThatCannotBeSavedAddsNoAccount() {
        let secrets = MemorySecrets()
        secrets.failsToSave = true
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: secrets)
        XCTAssertThrowsError(try service.add(account(), key: key))
        XCTAssertTrue(service.settings.accounts.isEmpty)
    }

    func testRemovingAnotherKindOfAccountLeavesKeysAlone() throws {
        let secrets = MemorySecrets()
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: secrets)
        let glm = account(), codex = AIUsageAccount(name: "Codex", source: .codexFile(path: "/tmp/c/auth.json"))
        XCTAssertTrue(try service.add(glm, key: key))
        XCTAssertTrue(service.add(codex))
        service.remove(codex.id)
        XCTAssertEqual(secrets.stored[glm.id], key)
    }
}

/// Writes, reads and deletes a throwaway item in the login Keychain. Opt-in, as it touches the real Keychain.
final class AIUsageKeyStoreIntegrationTests: XCTestCase {
    func testRoundTripInTheLoginKeychain() throws {
        guard ProcessInfo.processInfo.environment["RUN_KEYCHAIN_INTEGRATION_TESTS"] != nil else {
            throw XCTSkip("Set RUN_KEYCHAIN_INTEGRATION_TESTS=1 to exercise the real keychain")
        }
        let store = AIUsageKeyStore(), reference = UUID()
        addTeardownBlock { store.delete(reference) }
        XCTAssertThrowsError(try store.read(reference)) { XCTAssertEqual($0 as? TokenReaderError, .notFound) }
        try store.save("zai-integration-0123456789", for: reference)
        XCTAssertEqual(try store.read(reference), "zai-integration-0123456789")
        try store.save("zai-integration-replaced-0123", for: reference)
        XCTAssertEqual(try store.read(reference), "zai-integration-replaced-0123")
        store.delete(reference)
        XCTAssertThrowsError(try store.read(reference)) { XCTAssertEqual($0 as? TokenReaderError, .notFound) }
    }
}

final class ClaudeProfileRoutingTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "AIUsageRouting-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func profile(_ name: String, baseURL: String?) throws -> URL {
        let url = home.appending(path: name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let env = baseURL.map { #"{"env":{"ANTHROPIC_BASE_URL":"\#($0)","ANTHROPIC_AUTH_TOKEN":"secret-token-marker"}}"# } ?? "{}"
        try Data(env.utf8).write(to: url.appending(path: "settings.json"))
        try Data("{}".utf8).write(to: url.appending(path: ".credentials.json"))
        return url
    }

    func testRecognizesTheZAIAndBigModelEndpoints() {
        XCTAssertTrue(ClaudeProfileRouting.isOtherProvider("https://api.z.ai/api/anthropic"))
        XCTAssertTrue(ClaudeProfileRouting.isOtherProvider("https://open.bigmodel.cn/api/anthropic"))
        XCTAssertFalse(ClaudeProfileRouting.isOtherProvider("https://api.anthropic.com"))
        XCTAssertFalse(ClaudeProfileRouting.isOtherProvider("https://notz.ai.example.com"))
        XCTAssertFalse(ClaudeProfileRouting.isOtherProvider("not a url"))
    }

    func testAProfileRoutedToZAIIsNotFoundAsAClaudeAccount() throws {
        let routed = try profile(".claude-glm", baseURL: "https://api.z.ai/api/anthropic")
        let plain = try profile(".claude-work", baseURL: nil)
        let found = AIUsageDiscovery.signedInAccounts(home: home, environment: [:], claudeEntries: [], username: "test")
        XCTAssertEqual(found.map(\.source), [.claudeProfile(directory: plain.path, service: nil)])
        XCTAssertFalse(found.contains { $0.source.location == routed.path })
    }

    func testAnAlreadyTrackedProfileRoutedToZAISendsNothing() async throws {
        let routed = try profile(".claude-glm", baseURL: "https://api.z.ai/api/anthropic")
        let account = AIUsageAccount(name: "GLM via Claude Code", source: .claudeProfile(directory: routed.path, service: nil))
        let outcome = try await AIUsageProviderFactory.make(account, settings: AIUsageSettings(), home: home).fetch()
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(AIUsageText.needsAttention(outcome.snapshot))
        XCTAssertTrue(AIUsageText.status(outcome.snapshot).contains("Z.ai"))
    }

    func testAProfileRoutedToZAIIsNeverRenewed() throws {
        let routed = try profile(".claude-glm", baseURL: "https://open.bigmodel.cn/api/anthropic")
        let plain = try profile(".claude-work", baseURL: nil)
        func source(_ url: URL) -> AIUsageSource {
            .claudeProfile(directory: url.path, service: AIUsageCredentials.claudeServiceCandidate(directory: url.path))
        }
        XCTAssertNil(ClaudeSessionRenewal.renewer(for: source(routed), home: home))
        XCTAssertNotNil(ClaudeSessionRenewal.renewer(for: source(plain), home: home))
    }
}
