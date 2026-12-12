import XCTest
import Foundation
@testable import UsageCore

final class ZAIUsageProviderTests: XCTestCase {
    private let key = "SECRET-ZAI-KEY-MARKER"

    private func provider(_ client: UsageHTTPClient, region: ZAIRegion = .global,
                          key: Result<String, Error>? = nil) -> ZAIUsageProvider {
        ZAIUsageProvider(keyReader: StubZAIKeyReader(result: key ?? .success(self.key)), httpClient: client, region: region,
                         warningThreshold: 65, criticalThreshold: 85)
    }

    private func body(_ text: String) -> Data { Data(text.utf8) }

    func testReadsTheFiveHourWeeklyAndMonthlyToolLimits() async throws {
        let client = SpyHTTPClient(data: try Fixtures.data("zai_quota_response"))
        let outcome = try await provider(client).fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertTrue(outcome.requestSent)
        let limits = outcome.snapshot.limits
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all", "tools_monthly"])
        XCTAssertEqual(limits.map(\.percentUsed), [37, 12, 5])
        XCTAssertEqual(limits[0].resetsAt, Date(timeIntervalSince1970: 1_767_603_600))
        XCTAssertEqual(outcome.snapshot.provider, .zai)
    }

    func testSendsTheKeyOnlyToTheRegionsQuotaAddress() async throws {
        for region in ZAIRegion.allCases {
            let client = SpyHTTPClient(data: try Fixtures.data("zai_quota_response"))
            _ = try await provider(client, region: region).fetch()
            XCTAssertEqual(client.calls.map(\.url), [region.quotaURL])
            XCTAssertEqual(client.calls.first?.headers["Authorization"], "Bearer \(key)")
        }
        XCTAssertEqual(ZAIRegion.china.quotaURL.host, "open.bigmodel.cn")
        XCTAssertEqual(ZAIRegion.global.quotaURL.host, "api.z.ai")
    }

    func testAWindowNotStartedYetHasNoResetTime() async throws {
        let client = SpyHTTPClient(data: body(#"{"code":200,"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":0}]}}"#))
        let limits = try await provider(client).fetch().snapshot.limits
        XCTAssertEqual(limits.map(\.percentUsed), [0])
        XCTAssertNil(limits.first?.resetsAt)
    }

    func testUnknownOrIncompleteEntriesAreAnErrorNotZero() async throws {
        let bodies = [
            #"{"code":200,"success":true,"data":{"limits":[]}}"#,
            #"{"code":200,"success":true,"data":{}}"#,
            #"{"code":200,"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","unit":9,"number":2,"percentage":40}]}}"#,
            #"{"code":200,"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5}]}}"#,
        ]
        for text in bodies {
            let snapshot = try await provider(SpyHTTPClient(data: body(text))).fetch().snapshot
            XCTAssertEqual(snapshot.status, .error(message: "Z.ai returned no usage"), text)
            XCTAssertTrue(snapshot.limits.isEmpty, text)
        }
    }

    func testARefusalInsideA200IsAnError() async throws {
        let client = SpyHTTPClient(data: body(#"{"code":1001,"msg":"Authentication failed","success":false}"#))
        let status = try await provider(client).fetch().snapshot.status
        XCTAssertEqual(status, .error(message: "Z.ai refused the request"))
    }

    func testARejectedKeyAsksForANewOne() async throws {
        for code in [401, 403] {
            let snapshot = try await provider(SpyHTTPClient(statusCode: code)).fetch().snapshot
            XCTAssertEqual(snapshot.status, .needsSignIn)
        }
    }

    func testAKeyRefusedWithBearerIsTriedOnceAsTheBareKey() async throws {
        let client = SequenceHTTPClient(statuses: [401, 401])
        let snapshot = try await provider(client).fetch().snapshot
        XCTAssertEqual(snapshot.status, .needsSignIn)
        XCTAssertEqual(client.authorizations, ["Bearer \(key)", key])
    }

    func testTheBareKeyIsUsedWhenOnlyItIsAccepted() async throws {
        let client = SequenceHTTPClient(statuses: [401, 200], data: try Fixtures.data("zai_quota_response"))
        let snapshot = try await provider(client).fetch().snapshot
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(client.authorizations, ["Bearer \(key)", key])
    }

    func testAMissingKeySendsNothing() async throws {
        let client = SpyHTTPClient()
        let outcome = try await provider(client, key: .failure(TokenReaderError.notFound)).fetch()
        XCTAssertEqual(outcome.snapshot.status, .needsSignIn)
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(client.calls.isEmpty)
    }

    func testAKeyTheKeychainWithholdsSaysSo() async throws {
        let client = SpyHTTPClient()
        let outcome = try await provider(client, key: .failure(TokenReaderError.accessDenied)).fetch()
        XCTAssertEqual(outcome.snapshot.status, .keychainDenied)
        XCTAssertTrue(client.calls.isEmpty)
    }

    func testRateLimitAndServerErrors() async throws {
        let limited = try await provider(SpyHTTPClient(statusCode: 429, responseHeaders: ["Retry-After": "120"])).fetch().snapshot
        guard case .rateLimited(_, let wait) = limited.status else { return XCTFail("expected a rate limit") }
        XCTAssertEqual(wait, 120, accuracy: 1)
        let failed = try await provider(SpyHTTPClient(statusCode: 502)).fetch().snapshot.status
        XCTAssertEqual(failed, .error(message: "HTTP 502"))
        let unreadable = try await provider(SpyHTTPClient(data: body("not json"))).fetch().snapshot.status
        XCTAssertEqual(unreadable, .error(message: "Couldn't read usage data"))
    }

    func testPercentagesAreClampedAndDuplicatesKeepTheFirst() async throws {
        let text = #"{"code":200,"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":140},{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":10}]}}"#
        let limits = try await provider(SpyHTTPClient(data: body(text))).fetch().snapshot.limits
        XCTAssertEqual(limits.map(\.percentUsed), [100])
        XCTAssertEqual(limits.first?.severity, .critical)
    }
}
