import Foundation

public enum ZAIRegion: String, Codable, CaseIterable, Sendable {
    case global, china

    public var quotaURL: URL {
        switch self {
        case .global: URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!
        case .china: URL(string: "https://open.bigmodel.cn/api/monitor/usage/quota/limit")!
        }
    }
}

/// Supplies the API key; throws `TokenReaderError.notFound` when none is stored.
public protocol ZAIKeyReader: Sendable {
    func readZAIKey() throws -> String
}

/// Reads the GLM coding plan's quota with the user's API key.
public struct ZAIUsageProvider: UsageProvider {
    public let id: ProviderID = .zai
    /// The header the key goes in; the endpoint is undocumented, so this is the one place to change it.
    static func authorization(_ key: String) -> String { "Bearer \(key)" }

    private let keyReader: ZAIKeyReader
    private let httpClient: UsageHTTPClient
    private let region: ZAIRegion
    private let warningThreshold: Double
    private let criticalThreshold: Double

    public init(keyReader: ZAIKeyReader, httpClient: UsageHTTPClient, region: ZAIRegion,
                warningThreshold: Double = 80, criticalThreshold: Double = 95) {
        self.keyReader = keyReader
        self.httpClient = httpClient
        self.region = region
        self.warningThreshold = warningThreshold
        self.criticalThreshold = criticalThreshold
    }

    public func fetch() async throws -> FetchOutcome {
        let now = Date()
        let key: String
        do {
            key = try keyReader.readZAIKey()
        } catch TokenReaderError.notFound {
            return outcome(now, .needsSignIn, requestSent: false)
        } catch TokenReaderError.accessDenied {
            return outcome(now, .keychainDenied, requestSent: false)
        } catch {
            return outcome(now, .error(message: "Can't read Z.ai API key"), requestSent: false)
        }
        let headers = ["Authorization": Self.authorization(key), "Accept": "application/json",
                       "Accept-Language": "en-US,en"]
        do {
            let (data, response) = try await httpClient.get(region.quotaURL, headers: headers)
            UsageLog.response(.zai, response, data: data)
            switch response.statusCode {
            case 401, 403: return outcome(now, .needsSignIn)
            case 429:
                let retryAfter = RetryAfter.seconds(from: response, now: now)
                return outcome(now, .rateLimited(until: now.addingTimeInterval(retryAfter), wait: retryAfter))
            case 200..<300: break
            default: return outcome(now, .error(message: "HTTP \(response.statusCode)"))
            }
            let decoded = try JSONDecoder().decode(ZAIQuotaResponse.self, from: data)
            // The service answers a refused key with HTTP 200 and its own code in the body.
            guard decoded.success != false, decoded.code.map({ $0 == 200 || $0 == 0 }) ?? true else {
                return outcome(now, .error(message: "Z.ai refused the request"))
            }
            let limits = ZAIUsageMapper.map(decoded.data?.limits ?? [], warning: warningThreshold, critical: criticalThreshold)
            guard !limits.isEmpty else { return outcome(now, .error(message: "Z.ai returned no usage")) }
            return FetchOutcome(snapshot: UsageSnapshot(provider: .zai, fetchedAt: now, limits: limits, status: .ok),
                                requestSent: true)
        } catch let error as URLError {
            UsageLog.networkError(.zai, error)
            return outcome(now, .stale(reason: "Network unavailable — retrying"), requestSent: error.code != .notConnectedToInternet)
        } catch is DecodingError {
            return outcome(now, .error(message: "Couldn't read usage data"))
        } catch {
            return outcome(now, .error(message: "Unexpected error"))
        }
    }

    private func outcome(_ now: Date, _ status: FetchStatus, requestSent: Bool = true) -> FetchOutcome {
        FetchOutcome(snapshot: UsageSnapshot(provider: .zai, fetchedAt: now, limits: [], status: status), requestSent: requestSent)
    }
}
