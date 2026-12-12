import Foundation
import XCTest
@testable import MacPocketAIUsage

final class AIUsageDiscoveryTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "AIUsageDiscovery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    @discardableResult
    private func folder(_ path: String, file: String? = nil) throws -> URL {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let file { try Data("{}".utf8).write(to: url.appending(path: file)) }
        return url
    }

    private func entry(for folder: URL) -> ClaudeKeychainEntry {
        ClaudeKeychainEntry(service: AIUsageCredentials.claudeServiceCandidate(directory: folder.path), account: "test")
    }

    func testFindsEverySignedInClaudeProfileAndCodexHome() throws {
        let standard = try folder(".claude", file: "settings.json")
        let work = try folder(".claude-t1", file: "settings.json")
        try folder(".claude-never-signed-in", file: "settings.json")
        let codex = try folder(".codex", file: "auth.json")
        let codexWork = try folder(".codex-work", file: "auth.json")
        try folder(".codex-empty")
        let entries = [ClaudeKeychainEntry(service: "Claude Code-credentials", account: "test"), entry(for: work)]

        let found = AIUsageDiscovery.signedInAccounts(home: home, environment: [:], claudeEntries: entries, username: "test")

        XCTAssertEqual(found.map(\.name), ["Claude", "Claude (t1)", "Codex", "Codex (work)"])
        XCTAssertEqual(found.map(\.source), [
            .claudeKeychain(service: "Claude Code-credentials", account: "test"),
            .claudeProfile(directory: work.path, service: entry(for: work).service),
            .codexFile(path: codex.appending(path: "auth.json").path),
            .codexFile(path: codexWork.appending(path: "auth.json").path)
        ])
        XCTAssertFalse(found.contains { $0.source.location.hasPrefix(standard.path + "-never") })
    }

    func testAProfileWithOnlyACredentialFileCountsAsSignedIn() throws {
        let profile = try folder(".claude-files", file: ".credentials.json")
        let found = AIUsageDiscovery.signedInAccounts(home: home, environment: [:], claudeEntries: [], username: "test")
        XCTAssertEqual(found.map(\.source), [.claudeProfile(directory: profile.path, service: nil)])
    }

    func testTheDefaultFolderWithoutItsKeychainEntryIsNotAdded() throws {
        try folder(".claude", file: "settings.json")
        XCTAssertTrue(AIUsageDiscovery.signedInAccounts(home: home, environment: [:], claudeEntries: [], username: "test").isEmpty)
    }

    func testACodexHomeLinkedTwiceIsFoundOnce() throws {
        let codex = try folder(".codex", file: "auth.json")
        try FileManager.default.createSymbolicLink(at: home.appending(path: ".codex-link"), withDestinationURL: codex)
        let found = AIUsageDiscovery.signedInAccounts(home: home, environment: ["CODEX_HOME": codex.path],
                                                      claudeEntries: [], username: "test")
        XCTAssertEqual(found.map(\.name), ["Codex"])
    }

    func testLabelsKeepTurkishAndUnicodeNames() {
        XCTAssertEqual(AIUsageDiscovery.label("Claude", folder: URL(fileURLWithPath: "/h/.claude_İş"), prefix: ".claude"), "Claude (İş)")
        XCTAssertEqual(AIUsageDiscovery.label("Claude", folder: URL(fileURLWithPath: "/h/agency"), prefix: ".claude"), "Claude (agency)")
        XCTAssertEqual(AIUsageDiscovery.label("Codex", folder: URL(fileURLWithPath: "/h/.codex-"), prefix: ".codex"), "Codex")
    }
}

final class AIUsageFoundAccountsTests: XCTestCase {
    private let work = AIUsageAccount(name: "Work", source: .claudeProfile(directory: "/tmp/work", service: nil))
    private let codex = AIUsageAccount(name: "Codex", source: .codexFile(path: "/tmp/codex/auth.json"))

    func testFoundAccountsAreAddedOnceAndKeepTheExistingName() {
        var settings = AIUsageSettings()
        settings.accounts = [work]
        let renamed = AIUsageAccount(name: "Claude (work)", source: work.source)
        let updated = settings.addingDiscovered([renamed, codex, codex])
        XCTAssertEqual(updated.accounts.map(\.name), ["Work", "Codex"])
    }

    func testARemovedAccountIsNotAddedAgainUntilAddedByHand() {
        var settings = AIUsageSettings()
        settings.accounts = [work, codex]
        let removed = settings.removing(work.id)
        XCTAssertEqual(removed.dismissedSources, [work.source.identity])
        XCTAssertEqual(removed.addingDiscovered([work]).accounts.map(\.id), [codex.id])
        let readded = removed.adding(AIUsageAccount(name: "Work", source: work.source))
        XCTAssertTrue(readded.dismissedSources.isEmpty)
    }

    func testRemovedSourcesSurviveSavingAndOlderSettingsHaveNone() throws {
        var settings = AIUsageSettings()
        settings.accounts = [work]
        let removed = settings.removing(work.id)
        let decoded = try JSONDecoder().decode(AIUsageSettings.self, from: JSONEncoder().encode(removed))
        XCTAssertEqual(decoded.normalized.dismissedSources, [work.source.identity])
        XCTAssertTrue(decoded.renewsExpiredSessions)
        let older = try JSONDecoder().decode(AIUsageSettings.self, from: Data(#"{"accounts":[]}"#.utf8))
        XCTAssertTrue(older.dismissedSources.isEmpty)
        XCTAssertTrue(older.renewsExpiredSessions)
    }

    func testFoundAccountsStopAtTheAccountLimit() {
        let many = (0..<40).map { AIUsageAccount(name: "C\($0)", source: .codexFile(path: "/tmp/c\($0)/auth.json")) }
        XCTAssertEqual(AIUsageSettings().addingDiscovered(many).accounts.count, AIUsageSettings.accountLimit)
    }
}

final class ClaudeSessionRenewalTests: XCTestCase {
    private let base = ["HOME": "/Users/test", "CLAUDE_CONFIG_DIR": "/Users/test/.claude-other",
                        "ANTHROPIC_API_KEY": "fixture", "ANTHROPIC_AUTH_TOKEN": "fixture", "CLAUDE_CODE_OAUTH_TOKEN": "fixture",
                        "ANTHROPIC_BASE_URL": "https://proxy.invalid", "CLAUDECODE": "1"]

    func testTheDefaultSignInRunsWithoutAnInheritedProfileOrKey() throws {
        let environment = try XCTUnwrap(ClaudeSessionRenewal.environment(
            for: .claudeKeychain(service: "Claude Code-credentials", account: "test"), base: base))
        XCTAssertEqual(environment, ["HOME": "/Users/test"])
    }

    func testAProfileRunsWithItsFolderExactlyAsWritten() throws {
        let directory = "/Users/test/.claude-t1"
        let service = AIUsageCredentials.claudeServiceCandidate(directory: directory)
        let environment = try XCTUnwrap(ClaudeSessionRenewal.environment(
            for: .claudeProfile(directory: directory, service: service), base: base))
        XCTAssertEqual(environment, ["HOME": "/Users/test", "CLAUDE_CONFIG_DIR": directory])
    }

    func testNothingRunsWhenTheKeychainEntryBelongsToAnotherFolder() {
        XCTAssertNil(ClaudeSessionRenewal.environment(
            for: .claudeProfile(directory: "/Users/test/.claude-t1", service: "Claude Code-credentials-other"), base: base))
        XCTAssertNil(ClaudeSessionRenewal.environment(
            for: .claudeProfile(directory: "/Users/test/.claude-t1", service: nil), base: base))
        XCTAssertNil(ClaudeSessionRenewal.environment(
            for: .claudeKeychain(service: "Claude Code-credentials-picked", account: "test"), base: base))
        XCTAssertNil(ClaudeSessionRenewal.environment(for: .codexFile(path: "/tmp/auth.json"), base: base))
    }

    func testTheRenewalFindsNodeNextToAnNpmInstalledClaude() {
        let environment = ClaudeSessionRenewal.withSearchPath(["PATH": "/usr/bin:/bin"],
                                                              for: URL(fileURLWithPath: "/Users/test/.nvm/versions/node/v22/bin/claude"))
        XCTAssertEqual(environment["PATH"], "/Users/test/.nvm/versions/node/v22/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
    }

    func testRebuiltProvidersShareTheHourlyGap() {
        let source = AIUsageSource.claudeProfile(directory: "/Users/test/.claude-gap", service: nil)
        XCTAssertTrue(ClaudeSessionRenewal.attempts(for: source) === ClaudeSessionRenewal.attempts(for: source))
    }
}
