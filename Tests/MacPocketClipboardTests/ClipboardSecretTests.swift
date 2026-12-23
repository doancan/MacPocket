import XCTest
@testable import MacPocketClipboard

/// Fake credentials are assembled at run time so the source holds nothing that looks like a live key.
final class ClipboardSecretTests: XCTestCase {
    private func token(_ prefix: String, _ count: Int, tail: String = "a91f") -> String {
        prefix + String(repeating: "x", count: count - tail.count) + tail
    }

    func testRecognizesCommonCredentials() {
        let cases: [(String, ClipboardSecret.Kind, String)] = [
            (token("ghp_", 36), .githubToken, "ghp_…a91f"),
            (token("github_pat_", 82), .githubToken, "github_pat_…a91f"),
            (token("sk-ant-api03-", 40), .anthropicKey, "sk-ant-api03-…a91f"),
            (token("sk-proj-", 40), .openAIKey, "sk-proj-…a91f"),
            ("AKIA" + "ABCDEFGHIJKLA91F", .awsAccessKey, "AKIA…A91F"),
            (token("xoxb-", 30), .slackToken, "xoxb-…a91f"),
            ("eyJhbGciOiJIUzI1NiJ9" + ".eyJzdWIiOiIxMjM0In0" + ".c2lnbmF0dXJlYTkxZg", .webToken, "eyJ…kxZg"),
            ("-----BEGIN OPENSSH " + "PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----", .privateKey, "-----BEGIN…"),
            ("-----BEGIN " + "PRIVATE KEY-----\nAAAA", .privateKey, "-----BEGIN…"),
            ("DATABASE_PASSWORD=" + "hunter2hunter2a91f", .environmentSecret, "…a91f"),
            ("export STRIPE_API_KEY=\"" + "abcdefgh12a91f\"", .environmentSecret, "…a91f"),
        ]
        for (text, kind, masked) in cases {
            let secret = ClipboardSecretClassifier.classify(text)
            XCTAssertEqual(secret?.kind, kind, text)
            XCTAssertEqual(secret?.masked, masked, text)
        }
    }

    func testFindsACredentialInsideALongerCopy() {
        let text = "Deploy with:\n  curl -H \"Authorization: Bearer \(token("ghp_", 36))\" https://api.example.com\n"
        XCTAssertEqual(ClipboardSecretClassifier.classify(text)?.kind, .githubToken)
    }

    /// Ordinary text that resembles a credential must stay in the history.
    func testLeavesOrdinaryTextAlone() {
        let ordinary = [
            "git checkout -b feature/sk-login",
            "sk-short",
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", // a SHA-256, no prefix
            "PASSWORD_HINT=",
            "TOKEN_COUNT=12",
            "Bu bir şifre değil: parola kelimesi geçen düz bir cümle.",
            "AKIA too short",
            "ghp_short",
            "https://example.com/?token=abc",
            #"API_KEY = os.getenv("OPENAI_API_KEY")"#,
            "PASSWORD=${DB_PASSWORD}",
            "TOKEN=$GITHUB_TOKEN",
            "export SECRET_KEY=$(cat secret.txt)",
            "API_KEY = settings.openai_api_key",
            "PASSWORD = config[\"db_password\"]",
            "TOKEN=abc12345 && make deploy",
        ]
        for text in ordinary { XCTAssertNil(ClipboardSecretClassifier.classify(text), text) }
    }

    func testVeryLongCopiesAreNotScanned() {
        let long = String(repeating: "log line\n", count: 10_000) + token("ghp_", 36)
        XCTAssertNil(ClipboardSecretClassifier.classify(long))
    }
}

/// Copied credentials in the history: masked, memory only, gone after a few minutes.
final class ClipboardSecretHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let token = "ghp_" + String(repeating: "x", count: 32) + "a91f"

    func testACredentialIsMaskedNeverSavedAndExpires() throws {
        var history = ClipboardHistory()
        let settings = ClipboardSettings()
        _ = history.record(.text("ordinary note"), at: start, settings: settings)
        _ = history.record(.text(token), at: start + 1, settings: settings)
        XCTAssertEqual(history.items[0].title, "GitHub belirteci · ghp_…a91f")
        XCTAssertEqual(history.items[0].content, .text(token), "still pasteable")

        let saved = try JSONDecoder().decode(ClipboardHistory.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(saved.items.map(\.title), ["ordinary note"])
        let file = try XCTUnwrap(String(data: JSONEncoder().encode(history), encoding: .utf8))
        XCTAssertFalse(file.contains("a91f"))

        XCTAssertEqual(history.nextSecretExpiry, start + 1 + ClipboardSecret.lifetime)
        XCTAssertFalse(history.removeExpiredSecrets(now: start + ClipboardSecret.lifetime))
        XCTAssertTrue(history.removeExpiredSecrets(now: start + 1 + ClipboardSecret.lifetime))
        XCTAssertEqual(history.items.map(\.title), ["ordinary note"])
        XCTAssertNil(history.nextSecretExpiry)
    }

    func testACredentialCannotBePinnedAndCopyingAgainRenewsIt() {
        var history = ClipboardHistory()
        _ = history.record(.text(token), at: start, settings: ClipboardSettings())
        history.setPinned(true, for: history.items[0].id)
        XCTAssertFalse(history.items[0].pinned)
        _ = history.record(.text(token), at: start + 60, settings: ClipboardSettings())
        XCTAssertEqual(history.items.count, 1)
        XCTAssertEqual(history.nextSecretExpiry, start + 60 + ClipboardSecret.lifetime)
    }

    func testTurnedOffKeepsCredentialsLikeAnyText() throws {
        var settings = ClipboardSettings()
        settings.keepsSecretsBriefly = false
        var history = ClipboardHistory()
        _ = history.record(.text(token), at: start, settings: settings)
        XCTAssertNil(history.items[0].secret)
        XCTAssertEqual(try JSONDecoder().decode(ClipboardHistory.self, from: JSONEncoder().encode(history)).items.count, 1)
    }

    func testTheSettingIsOnByDefaultAndKeepsAChoiceToTurnItOff() throws {
        XCTAssertTrue(try JSONDecoder().decode(ClipboardSettings.self, from: Data("{}".utf8)).keepsSecretsBriefly)
        var settings = ClipboardSettings()
        settings.keepsSecretsBriefly = false
        XCTAssertFalse(try JSONDecoder().decode(ClipboardSettings.self, from: JSONEncoder().encode(settings)).keepsSecretsBriefly)
    }

    /// The arrow keys' announcement: an ordinary item by its title, a credential by its kind alone.
    func testVoiceOverHearsTheTitleOfANoteButNothingOfACredential() throws {
        var history = ClipboardHistory()
        _ = history.record(.text("ordinary note"), at: start, settings: ClipboardSettings())
        XCTAssertTrue(try XCTUnwrap(history.items.first).spokenSummary.hasPrefix("ordinary note, "))
        _ = history.record(.text(token), at: start + 1, settings: ClipboardSettings())
        let credential = try XCTUnwrap(history.items.first { $0.secret != nil }), secret = try XCTUnwrap(credential.secret?.secret)
        XCTAssertTrue(credential.spokenSummary.hasPrefix(secret.kind.title))
        XCTAssertFalse(credential.spokenSummary.contains(secret.masked))
        XCTAssertFalse(credential.spokenSummary.contains(token.prefix(4)))
    }
}
