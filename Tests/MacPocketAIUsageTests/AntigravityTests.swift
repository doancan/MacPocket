import Foundation
import XCTest
import UsageCore
@testable import MacPocketAIUsage
import MacPocketTestSupport

/// Secret-shaped values are assembled at run time, so the repository holds nothing that looks like a credential.
private func fixtureSecret(_ letter: Character) -> String { "GOCSPX" + "-" + String(repeating: letter, count: 28) }

private func keychainValue(access: String? = "fixture-access", refresh: String? = "fixture-refresh",
                           expiry: String = "2026-12-12T07:14:37.468814+03:00", email: String = "user@example.com") -> Data {
    var token: [String: Any] = ["token_type": "Bearer", "expiry": expiry, "expires_in": 3599]
    token["access_token"] = access
    token["refresh_token"] = refresh
    let json = try! JSONSerialization.data(withJSONObject: ["token": token, "auth_method": "consumer",
                                                            "id_token_email": email, "writer_id": "fixture"])
    return Data((AntigravityCredential.valuePrefix + json.base64EncodedString() + "\n").utf8)
}

final class AntigravityCredentialTests: XCTestCase {
    func testKeychainValueIsDecodedWithGoFractionalSeconds() throws {
        let credential = try AntigravityCredential.parse(keychainValue())
        XCTAssertEqual(credential.refreshToken, "fixture-refresh")
        XCTAssertEqual(credential.accessToken, "fixture-access")
        XCTAssertEqual(credential.expiresAt, ISO8601DateFormatter().date(from: "2026-12-12T04:14:37Z"))
        XCTAssertFalse(String(describing: credential).contains("fixture"))
    }

    func testAnExpiredAccessTokenIsNotOffered() throws {
        let credential = try AntigravityCredential.parse(keychainValue(expiry: "2026-11-29T10:00:00Z"))
        XCTAssertNil(credential.accessToken(validAt: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z")!))
        XCTAssertEqual(credential.accessToken(validAt: ISO8601DateFormatter().date(from: "2026-11-29T09:00:00Z")!), "fixture-access")
    }

    func testAnotherGoogleAccountChangesTheFingerprint() throws {
        let first = try AntigravityCredential.parse(keychainValue(email: "a@example.com"))
        let second = try AntigravityCredential.parse(keychainValue(email: "b@example.com"))
        XCTAssertNotEqual(first.accountFingerprint, second.accountFingerprint)
        XCTAssertEqual(first.accountFingerprint, try AntigravityCredential.parse(keychainValue(email: "A@example.com")).accountFingerprint)
    }

    func testMalformedValuesAreRejected() {
        let missingPrefix = Data(keychainValue().dropFirst(AntigravityCredential.valuePrefix.count))
        for value in [missingPrefix, Data((AntigravityCredential.valuePrefix + "%%%").utf8), keychainValue(refresh: nil),
                      keychainValue(refresh: "has space")] {
            XCTAssertThrowsError(try AntigravityCredential.parse(value)) { XCTAssertEqual($0 as? TokenReaderError, .malformed) }
        }
    }

    func testKeychainReaderMapsSecurityToolResults() throws {
        func reader(_ status: Int32) -> AntigravityKeychainReader {
            AntigravityKeychainReader { _, arguments in
                XCTAssertEqual(arguments, ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"])
                return (status, status == 0 ? keychainValue() : Data())
            }
        }
        XCTAssertEqual(try reader(0).read().refreshToken, "fixture-refresh")
        XCTAssertThrowsError(try reader(44).read()) { XCTAssertEqual($0 as? TokenReaderError, .notFound) }
        XCTAssertThrowsError(try reader(36).read()) { XCTAssertEqual($0 as? TokenReaderError, .accessDenied) }
    }
}

final class AntigravityClientDiscoveryTests: XCTestCase {
    private func artifact(_ parts: [String]) -> Data {
        Data(parts.joined(separator: "\u{0}junk\u{1}").utf8)
    }

    func testSecretsBesideTheConsumerIDAreCandidatesInOrderWithoutDuplicates() {
        let data = artifact(["884354919052-other.apps.googleusercontent.com", fixtureSecret("a"),
                             AntigravityOAuthClient.consumerClientID, fixtureSecret("b"), fixtureSecret("a")])
        let client = AntigravityClientDiscovery.parse(data)
        XCTAssertEqual(client?.clientID, AntigravityOAuthClient.consumerClientID)
        XCTAssertEqual(client?.secretCandidates, [fixtureSecret("a"), fixtureSecret("b")])
        XCTAssertFalse(String(describing: client!).contains("GOCSPX"))
    }

    func testAnArtifactWithoutTheConsumerClientOrASecretGivesNothing() {
        XCTAssertNil(AntigravityClientDiscovery.parse(artifact(["884354919052-other.apps.googleusercontent.com", fixtureSecret("a")])))
        XCTAssertNil(AntigravityClientDiscovery.parse(artifact([AntigravityOAuthClient.consumerClientID])))
    }

    func testTruncatedSecretsAreIgnoredAndPackedOnesEndAtTheirFixedLength() {
        let data = artifact([AntigravityOAuthClient.consumerClientID, String(fixtureSecret("a").dropLast()),
                             fixtureSecret("b") + "nextGoString", fixtureSecret("c")])
        XCTAssertEqual(AntigravityClientDiscovery.parse(data)?.secretCandidates, [fixtureSecret("b"), fixtureSecret("c")])
    }

    func testTheFirstInstalledBinaryWithAClientIsUsedAndRememberedByPathSizeAndDate() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AntigravityDiscovery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let empty = folder.appending(path: "language_server"), cli = folder.appending(path: "antigravity")
        try artifact(["nothing"]).write(to: empty)
        try artifact([AntigravityOAuthClient.consumerClientID, fixtureSecret("d")]).write(to: cli)

        func binary(_ url: URL, version: String = "1.5.29") -> AntigravityArtifact {
            AntigravityArtifact(url: url, product: url == empty ? "hub" : "cli", version: version)
        }
        let found = AntigravityClientDiscovery.discover(artifacts: [binary(empty), binary(folder.appending(path: "missing")), binary(cli)])
        XCTAssertEqual(found?.client.secretCandidates, [fixtureSecret("d")])
        XCTAssertTrue(found?.cacheKey.hasPrefix(cli.path + "|") == true)
        XCTAssertTrue(found?.userAgent.hasPrefix("antigravity/cli/1.5.29 darwin/") == true)
        XCTAssertNil(AntigravityClientDiscovery.discover(artifacts: [binary(cli, version: "")]))

        try artifact([AntigravityOAuthClient.consumerClientID, fixtureSecret("e")]).write(to: cli)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: cli.path)
        XCTAssertEqual(AntigravityClientDiscovery.discover(artifacts: [binary(cli)])?.client.secretCandidates, [fixtureSecret("e")])
    }

    func testTheUserAgentNamesTheProductAndAPlainVersion() {
        let url = URL(fileURLWithPath: "/tmp/antigravity")
        XCTAssertTrue(AntigravityArtifact(url: url, product: "hub", version: "2.39.0").userAgent?.hasPrefix("antigravity/hub/2.39.0 darwin/") == true)
        for version in ["", "2.39.0 beta", "2.39.0\nx", String(repeating: "1", count: 33)] {
            XCTAssertNil(AntigravityArtifact(url: url, product: "cli", version: version).userAgent, version)
        }
    }
}

final class AntigravityQuotaTests: XCTestCase {
    /// The shape Cloud Code returned on a real account: the fraction sits on the bucket, without a reset time.
    static let liveShape = Data("""
    {"groups":[{"displayName":"Claude and GPT models","description":"Models within this group",
      "buckets":[{"bucketId":"3p-weekly","displayName":"Weekly Limit Remaining","window":"weekly","remainingFraction":1},
                 {"bucketId":"3p-5h","displayName":"Five Hour Limit Remaining","window":"5h","remainingFraction":0.4}]}],
     "description":"Within each group, models share a weekly limit and a 5-hour limit."}
    """.utf8)

    func testLiveShapeMapsToOneLimitPerBucket() throws {
        let limits = try AntigravityQuota.limits(from: Self.liveShape, warning: 50, critical: 90)
        XCTAssertEqual(limits.map(\.id), ["antigravity_weekly#3p-weekly", "antigravity_5h#3p-5h"])
        XCTAssertEqual(limits.map(\.percentUsed), [0, 60])
        XCTAssertEqual(limits.map(\.severity), [.normal, .warning])
        XCTAssertEqual(limits.map(\.label), ["Claude and GPT models", "Claude and GPT models"])
        XCTAssertNil(limits[0].resetsAt)
    }

    func testNestedFractionResetTimeAndWindowFromTheIDAreRead() throws {
        let data = Data("""
        {"groups":[{"displayName":"Gemini models","buckets":[
          {"bucketId":"gemini-5h","remaining":{"remainingFraction":0.25},"resetTime":"2026-12-12T10:00:00.123456Z"},
          {"bucketId":"gemini-daily","remainingFraction":0.5}]}]}
        """.utf8)
        let limits = try AntigravityQuota.limits(from: data, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(\.id), ["antigravity_5h#gemini-5h", "antigravity_other#gemini-daily"])
        XCTAssertEqual(limits[0].percentUsed, 75)
        XCTAssertEqual(limits[0].resetsAt, ISO8601DateFormatter().date(from: "2026-12-12T10:00:00Z"))
    }

    func testUnknownOrDisabledBucketsAreLeftOutRatherThanShownAsFullOrEmpty() throws {
        let data = Data("""
        {"groups":[{"displayName":"G","buckets":[{"bucketId":"g-5h","window":"5h"},
          {"bucketId":"g-weekly","window":"weekly","remainingFraction":0.2,"disabled":true}, {"remainingFraction":0.3}]}]}
        """.utf8)
        XCTAssertEqual(try AntigravityQuota.limits(from: data, warning: 80, critical: 95), [])
        XCTAssertEqual(try AntigravityQuota.limits(from: Data("{}".utf8), warning: 80, critical: 95), [])
        XCTAssertThrowsError(try AntigravityQuota.limits(from: Data("[]".utf8), warning: 80, critical: 95))
    }

    func testTitlesNameTheWindowAndTheServersGroup() throws {
        let limits = try AntigravityQuota.limits(from: Self.liveShape, warning: 80, critical: 95)
        XCTAssertEqual(limits.map(AIUsageText.limitTitle), ["Haftalık (Claude and GPT models)", "Oturum (Claude and GPT models)"])
    }

    func testTokenRepliesAreClassified() {
        let now = Date(timeIntervalSince1970: 1_000)
        func result(_ status: Int, _ body: String) -> AntigravityQuota.TokenResult {
            AntigravityQuota.tokenResult(status: status, data: Data(body.utf8), now: now)
        }
        XCTAssertEqual(result(200, #"{"access_token":"fresh","expires_in":3599}"#), .token("fresh", expiresAt: now.addingTimeInterval(3599)))
        XCTAssertEqual(result(401, #"{"error":"invalid_client"}"#), .wrongClient)
        XCTAssertEqual(result(400, #"{"error":"invalid_grant"}"#), .signedOut)
        XCTAssertEqual(result(200, #"{}"#), .failed(status: 200))
        XCTAssertEqual(result(500, "oops"), .failed(status: 500))
    }

    func testProjectIsReadAsTextOrObject() {
        XCTAssertEqual(AntigravityQuota.project(from: Data(#"{"cloudaicompanionProject":"p-1"}"#.utf8)), "p-1")
        XCTAssertEqual(AntigravityQuota.project(from: Data(#"{"cloudaicompanionProject":{"id":"p-2"}}"#.utf8)), "p-2")
        XCTAssertNil(AntigravityQuota.project(from: Data(#"{"currentTier":{}}"#.utf8)))
    }
}

private final class RecordingPostClient: AIUsagePostClient, @unchecked Sendable {
    typealias Reply = (status: Int, body: String)
    private let lock = NSLock()
    private var replies: [String: [Reply]]
    private(set) var requests: [(url: String, body: String, headers: [String: String])] = []

    init(_ replies: [URL: [Reply]]) {
        self.replies = Dictionary(uniqueKeysWithValues: replies.map { ($0.key.absoluteString, $0.value) })
    }

    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply = lock.withLock {
            requests.append((url.absoluteString, String(decoding: body, as: UTF8.self), headers))
            guard var queue = replies[url.absoluteString], !queue.isEmpty else { return (599, "") }
            let next = queue.removeFirst()
            if !queue.isEmpty { replies[url.absoluteString] = queue }
            return next
        }
        return (Data(reply.body.utf8), HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil)!)
    }

    func count(_ url: URL) -> Int { lock.withLock { requests.filter { $0.url == url.absoluteString }.count } }
}

final class AntigravityUsageProviderTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-12T00:00:00Z")!
    private let project: RecordingPostClient.Reply = (200, #"{"cloudaicompanionProject":"p-1","currentTier":{"id":"free-tier"}}"#)
    private let summary: RecordingPostClient.Reply = (200, String(decoding: AntigravityQuotaTests.liveShape, as: UTF8.self))
    private let client = AntigravityOAuthClient(clientID: AntigravityOAuthClient.consumerClientID,
                                                secretCandidates: [fixtureSecret("a"), fixtureSecret("b")])

    private func provider(_ http: RecordingPostClient, value: Data? = nil, status: Int32 = 0,
                          installed: Bool = true, secrets: LockedCache<String> = .init(),
                          refusals: LockedCache<Bool> = .init()) -> AntigravityUsageProvider {
        let stored = value ?? keychainValue(expiry: "2026-11-29T10:00:00Z")
        let reader = AntigravityKeychainReader { _, _ in (status, status == 0 ? stored : Data()) }
        let client = self.client
        let install = AntigravityInstall(client: client, cacheKey: "fixture-artifact", userAgent: "antigravity/cli/1.5.29 darwin/arm64")
        var provider = AntigravityUsageProvider(readCredential: { try reader.read() },
            discoverInstall: { installed ? install : nil }, http: http, sessionKey: "fixture")
        provider.sessions = LockedCache()
        provider.confirmedSecrets = secrets
        provider.refusals = refusals
        provider.now = { [now] in now }
        return provider
    }

    func testAStillValidKeychainTokenIsUsedWithoutRenewing() async throws {
        let http = RecordingPostClient([AntigravityUsageProvider.loadCodeAssistURL: [project], AntigravityUsageProvider.quotaSummaryURL: [summary]])
        let outcome = try await provider(http, value: keychainValue(expiry: "2026-12-12T07:14:37.468814+03:00")).fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(outcome.snapshot.provider, .antigravity)
        XCTAssertEqual(outcome.snapshot.limits.map(\.percentUsed), [0, 60])
        XCTAssertEqual(http.count(AntigravityUsageProvider.tokenURL), 0)
        XCTAssertEqual(http.requests.last?.body, #"{"project":"p-1"}"#)
        XCTAssertEqual(http.requests.last?.headers["Authorization"], "Bearer fixture-access")
        XCTAssertEqual(http.requests.last?.headers["User-Agent"], "antigravity/cli/1.5.29 darwin/arm64")
    }

    func testAnExpiredTokenIsRenewedWithTheSecretGoogleAcceptsAndKeptInMemory() async throws {
        let http = RecordingPostClient([
            AntigravityUsageProvider.tokenURL: [(401, #"{"error":"invalid_client"}"#), (200, #"{"access_token":"renewed","expires_in":3599}"#)],
            AntigravityUsageProvider.loadCodeAssistURL: [project], AntigravityUsageProvider.quotaSummaryURL: [summary, summary]])
        let secrets = LockedCache<String>()
        let source = provider(http, secrets: secrets)

        let first = try await source.fetch()
        XCTAssertEqual(first.snapshot.status, .ok)
        XCTAssertEqual(secrets.value(for: "fixture-artifact"), fixtureSecret("b"))
        let tokenRequest = try XCTUnwrap(http.requests.first { $0.url == AntigravityUsageProvider.tokenURL.absoluteString })
        XCTAssertTrue(tokenRequest.body.contains("grant_type=refresh_token"))
        XCTAssertTrue(tokenRequest.body.contains("refresh_token=fixture-refresh"))
        XCTAssertEqual(http.requests.last?.headers["Authorization"], "Bearer renewed")

        let second = try await source.fetch()
        XCTAssertEqual(second.snapshot.status, .ok)
        XCTAssertEqual(http.count(AntigravityUsageProvider.tokenURL), 2, "the renewed token and project are reused")
        XCTAssertEqual(http.count(AntigravityUsageProvider.loadCodeAssistURL), 1)
    }

    func testARevokedSignInAsksForSignIn() async throws {
        let http = RecordingPostClient([AntigravityUsageProvider.tokenURL: [(400, #"{"error":"invalid_grant"}"#)]])
        let outcome = try await provider(http).fetch()
        XCTAssertEqual(outcome.snapshot.status, .needsSignIn)
        XCTAssertTrue(outcome.requestSent)
    }

    func testARevokedSignInIsNotSentAgainUntilTheKeychainChanges() async throws {
        let http = RecordingPostClient([AntigravityUsageProvider.tokenURL: [(400, #"{"error":"invalid_grant"}"#)]])
        let refusals = LockedCache<Bool>()
        _ = try await provider(http, refusals: refusals).fetch()
        let again = try await provider(http, refusals: refusals).fetch()
        XCTAssertEqual(again.snapshot.status, .needsSignIn)
        XCTAssertFalse(again.requestSent)
        XCTAssertEqual(http.count(AntigravityUsageProvider.tokenURL), 1)
    }

    func testAClientGoogleRefusesIsNotTriedAgainForTheSameInstall() async throws {
        let http = RecordingPostClient([AntigravityUsageProvider.tokenURL: [(401, #"{"error":"invalid_client"}"#)]])
        let refusals = LockedCache<Bool>()
        _ = try await provider(http, refusals: refusals).fetch()
        let again = try await provider(http, refusals: refusals).fetch()
        guard case .error = again.snapshot.status else { return XCTFail("\(again.snapshot.status)") }
        XCTAssertFalse(again.requestSent)
        XCTAssertEqual(http.count(AntigravityUsageProvider.tokenURL), 2, "both candidates once, then nothing")
    }

    func testNoAcceptedSecretOrNoInstalledAppIsAnError() async throws {
        let rejected = RecordingPostClient([AntigravityUsageProvider.tokenURL: [(401, #"{"error":"invalid_client"}"#), (401, #"{"error":"invalid_client"}"#)]])
        let outcome = try await provider(rejected).fetch()
        guard case .error = outcome.snapshot.status else { return XCTFail("\(outcome.snapshot.status)") }

        let missing = RecordingPostClient([:])
        let notInstalled = try await provider(missing, installed: false).fetch()
        guard case .error = notInstalled.snapshot.status else { return XCTFail("\(notInstalled.snapshot.status)") }
        XCTAssertFalse(notInstalled.requestSent)
        XCTAssertTrue(missing.requests.isEmpty)
    }

    func testASummaryWithoutUsageIsAnErrorNotZeroPercent() async throws {
        let http = RecordingPostClient([AntigravityUsageProvider.loadCodeAssistURL: [project],
                                        AntigravityUsageProvider.quotaSummaryURL: [(200, #"{"groups":[]}"#)]])
        let outcome = try await provider(http, value: keychainValue(expiry: "2026-12-13T00:00:00Z")).fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "Antigravity returned no usage"))
        XCTAssertTrue(outcome.snapshot.limits.isEmpty)
    }

    func testARejectedKeychainTokenIsRenewedOnce() async throws {
        let http = RecordingPostClient([
            AntigravityUsageProvider.tokenURL: [(200, #"{"access_token":"renewed","expires_in":3599}"#)],
            AntigravityUsageProvider.loadCodeAssistURL: [(401, "{}"), project], AntigravityUsageProvider.quotaSummaryURL: [summary]])
        let outcome = try await provider(http, value: keychainValue(expiry: "2026-12-13T00:00:00Z")).fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(http.count(AntigravityUsageProvider.tokenURL), 1)
    }

    func testMissingOrLockedKeychainItemSendsNothing() async throws {
        let http = RecordingPostClient([:])
        let missing = try await provider(http, status: 44).fetch()
        XCTAssertEqual(missing.snapshot.status, .needsSignIn)
        XCTAssertFalse(missing.requestSent)
        let locked = try await provider(http, status: 51).fetch()
        XCTAssertEqual(locked.snapshot.status, .keychainDenied)
        XCTAssertTrue(http.requests.isEmpty)
    }

    func testARateLimitedSummaryWaits() async throws {
        let limited = RecordingPostClient([AntigravityUsageProvider.loadCodeAssistURL: [project],
                                           AntigravityUsageProvider.quotaSummaryURL: [(429, "{}")]])
        let outcome = try await provider(limited, value: keychainValue(expiry: "2026-12-13T00:00:00Z")).fetch()
        guard case .rateLimited = outcome.snapshot.status else { return XCTFail("\(outcome.snapshot.status)") }
    }
}

@MainActor
final class AntigravityServiceTests: XCTestCase {
    func testTheServiceKeepsAnAntigravityReadingUnderItsAccount() async throws {
        let defaults = temporaryDefaults()
        let http = RecordingPostClient([AntigravityUsageProvider.loadCodeAssistURL: [(200, "{}")],
                                        AntigravityUsageProvider.quotaSummaryURL: [(200, String(decoding: AntigravityQuotaTests.liveShape, as: UTF8.self))]])
        let value = keychainValue(expiry: "2100-01-01T00:00:00Z")
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { account, _ in
            var provider = AntigravityUsageProvider(readCredential: { try AntigravityCredential.parse(value) },
                discoverInstall: { AntigravityInstall(client: AntigravityOAuthClient(clientID: "id", secretCandidates: []),
                                                      cacheKey: "fixture", userAgent: "antigravity/cli/1.0 darwin/arm64") },
                http: http, sessionKey: account.source.identity)
            provider.sessions = LockedCache()
            return provider
        }
        let account = AIUsageAccount(name: "Antigravity", source: .antigravityKeychain)
        XCTAssertTrue(service.add(account))
        service.setEnabled(true)
        await service.refresh(manual: true)
        service.stop()
        let snapshot = try XCTUnwrap(service.snapshot(for: account.id))
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.headlineLimit?.id, "antigravity_5h#3p-5h")
        XCTAssertEqual(http.requests.last?.body, "{}", "an account without a Cloud project asks with an empty request")
    }
}

final class AntigravityAccountTests: XCTestCase {
    func testTheSignedInKeychainItemIsFoundAsOneAccount() {
        let home = FileManager.default.temporaryDirectory.appending(path: "AntigravityHome-" + UUID().uuidString)
        let found = AIUsageDiscovery.signedInAccounts(home: home, environment: [:], claudeEntries: [], antigravitySignedIn: true,
                                                      username: "test")
        XCTAssertEqual(found.map(\.source), [.antigravityKeychain])
        XCTAssertEqual(found.first?.provider, .antigravity)
        XCTAssertTrue(AIUsageDiscovery.signedInAccounts(home: home, environment: [:], claudeEntries: [], username: "test").isEmpty)
    }

    func testTheSourceSurvivesSavingAndARemovedOneStaysAway() throws {
        var settings = AIUsageSettings()
        settings.accounts = [AIUsageAccount(name: "Antigravity", source: .antigravityKeychain)]
        let decoded = try JSONDecoder().decode(AIUsageSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.normalized.accounts, settings.accounts)
        let removed = decoded.removing(settings.accounts[0].id)
        XCTAssertTrue(removed.addingDiscovered([AIUsageAccount(name: "Antigravity", source: .antigravityKeychain)]).accounts.isEmpty)
    }

    func testOnlyTheAntigravityEndpointsAreAddedToTheAllowlist() async {
        XCTAssertTrue(AIUsageHTTPClient.allowedURLs.isSuperset(of: [AntigravityUsageProvider.tokenURL.absoluteString,
            AntigravityUsageProvider.loadCodeAssistURL.absoluteString, AntigravityUsageProvider.quotaSummaryURL.absoluteString]))
        do {
            _ = try await AIUsageHTTPClient().post(URL(string: "https://oauth2.googleapis.com/revoke")!, headers: [:], body: Data())
            XCTFail("An unlisted URL must not receive a request")
        } catch let error as URLError { XCTAssertEqual(error.code, .unsupportedURL) }
        catch { XCTFail("Unexpected error: \(error)") }
        do {
            _ = try await AIUsageHTTPClient().post(AntigravityUsageProvider.tokenURL, headers: [:],
                                                   body: Data(count: AIUsageHTTPClient.maximumBodySize + 1))
            XCTFail("An oversized body must not be sent")
        } catch let error as URLError { XCTAssertEqual(error.code, .dataLengthExceedsMaximum) }
        catch { XCTFail("Unexpected error: \(error)") }
    }
}
