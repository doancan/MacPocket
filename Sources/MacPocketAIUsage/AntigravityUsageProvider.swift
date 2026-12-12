import Foundation
import UsageCore

/// Reads Antigravity's quota summary with the Google sign-in that Antigravity keeps in the Keychain. An expired
/// access token is renewed with Antigravity's own OAuth client and kept in memory only; Google keeps the refresh
/// token, so nothing is ever written back (ADR 0018).
struct AntigravityUsageProvider: UsageProvider {
    let id: ProviderID = .antigravity

    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static let loadCodeAssistURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
    static let quotaSummaryURL = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")!
    static let expiryMargin: TimeInterval = 60
    static let networkReason = "Network unavailable — retrying"

    /// What one sign-in needs between refreshes; shared by every provider instance of the same account.
    struct Session: Sendable {
        let accountFingerprint: String
        let accessToken: String
        let expiresAt: Date
        var project: String?
    }

    let readCredential: @Sendable () throws -> AntigravityCredential
    let discoverInstall: @Sendable () -> AntigravityInstall?
    let http: any AIUsagePostClient
    let sessionKey: String
    var sessions = AntigravityUsageProvider.sharedSessions
    var confirmedSecrets = AntigravityUsageProvider.sharedSecrets
    /// Answers from Google that stay true until something on this Mac changes: a refused client until Antigravity is
    /// updated, a revoked sign-in until the Keychain item changes. Neither is asked again before that.
    var refusals = AntigravityUsageProvider.sharedRefusals
    var now: @Sendable () -> Date = { Date() }
    var warningThreshold = 80.0
    var criticalThreshold = 95.0

    static let sharedSessions = LockedCache<Session>()
    static let sharedSecrets = LockedCache<String>()
    static let sharedRefusals = LockedCache<Bool>()
    static let clientNotRecognized = "Antigravity sign-in client not recognized"

    func credentialFingerprint() -> String? { (try? readCredential())?.accountFingerprint }

    func fetch() async throws -> FetchOutcome {
        let start = now()
        let credential: AntigravityCredential
        do {
            credential = try readCredential()
        } catch TokenReaderError.notFound {
            return outcome(start, .needsSignIn, sent: false)
        } catch TokenReaderError.accessDenied {
            return outcome(start, .keychainDenied, sent: false)
        } catch {
            return outcome(start, .error(message: "Can't read Antigravity sign-in"), sent: false)
        }
        guard let install = discoverInstall() else {
            return outcome(start, .error(message: "Antigravity is not installed"), sent: false)
        }
        let result = await read(credential, install: install, start: start, renewed: false)
        return FetchOutcome(snapshot: result.snapshot, requestSent: result.requestSent,
                            credentialFingerprint: credential.accountFingerprint)
    }

    private func read(_ credential: AntigravityCredential, install: AntigravityInstall, start: Date,
                      renewed: Bool) async -> FetchOutcome {
        var session: Session
        switch await currentSession(credential, install: install, start: start, forceRefresh: renewed) {
        case .success(let value): session = value
        case .failure(let failure): return failure.outcome
        }
        do {
            if session.project == nil {
                let (data, response) = try await post(Self.loadCodeAssistURL, token: session.accessToken, install: install,
                    body: #"{"metadata":{"ideType":"ANTIGRAVITY","platform":"PLATFORM_UNSPECIFIED","pluginType":"GEMINI"}}"#)
                if let failure = failure(for: response, start: start) {
                    return try await retryUnauthorized(failure, response, credential, install: install, start: start,
                                                       renewed: renewed)
                }
                // An account without a Cloud project still gets its summary from an empty request.
                session.project = AntigravityQuota.project(from: data) ?? ""
                sessions.set(session, for: sessionKey)
            }
            let body = (session.project ?? "").isEmpty ? Data("{}".utf8)
                : try JSONSerialization.data(withJSONObject: ["project": session.project ?? ""])
            let (data, response) = try await post(Self.quotaSummaryURL, token: session.accessToken, install: install, body: body)
            if let failure = failure(for: response, start: start) {
                return try await retryUnauthorized(failure, response, credential, install: install, start: start, renewed: renewed)
            }
            let limits = try AntigravityQuota.limits(from: data, warning: warningThreshold, critical: criticalThreshold)
            guard !limits.isEmpty else { return outcome(start, .error(message: "Antigravity returned no usage")) }
            return outcome(start, .ok, limits: limits)
        } catch let error as URLError {
            return networkOutcome(error, start: start)
        } catch {
            return outcome(start, .error(message: "Couldn't read usage data"))
        }
    }

    /// A 401 gets one renewal; a 401 after that renewal means the sign-in is gone.
    private func retryUnauthorized(_ failure: FetchOutcome, _ response: HTTPURLResponse, _ credential: AntigravityCredential,
                                   install: AntigravityInstall, start: Date, renewed: Bool) async throws -> FetchOutcome {
        guard response.statusCode == 401 else { return failure }
        sessions.remove(sessionKey)
        return renewed ? outcome(start, .needsSignIn) : await read(credential, install: install, start: start, renewed: true)
    }

    private func failure(for response: HTTPURLResponse, start: Date) -> FetchOutcome? {
        UsageLog.note("antigravity HTTP \(response.statusCode)")
        switch response.statusCode {
        case 200..<300: return nil
        case 401: return outcome(start, .needsSignIn)
        case 403: return outcome(start, .error(message: "Antigravity denied access"))
        case 429:
            let wait = RetryAfter.seconds(from: response, now: start)
            return outcome(start, .rateLimited(until: start.addingTimeInterval(wait), wait: wait))
        default: return outcome(start, .error(message: "HTTP \(response.statusCode)"))
        }
    }

    // MARK: Access token

    private struct Failure: Error { let outcome: FetchOutcome }

    private func currentSession(_ credential: AntigravityCredential, install: AntigravityInstall, start: Date,
                                forceRefresh: Bool) async -> Result<Session, Failure> {
        let usableAfter = start.addingTimeInterval(Self.expiryMargin)
        if !forceRefresh, let cached = sessions.value(for: sessionKey),
           cached.accountFingerprint == credential.accountFingerprint, cached.expiresAt > usableAfter {
            return .success(cached)
        }
        if !forceRefresh, let token = credential.accessToken(validAt: usableAfter), let expiresAt = credential.expiresAt {
            let session = Session(accountFingerprint: credential.accountFingerprint, accessToken: token, expiresAt: expiresAt)
            sessions.set(session, for: sessionKey)
            return .success(session)
        }
        let (client, artifact) = (install.client, install.cacheKey)
        let revokedKey = "signed-out|" + credential.refreshTokenFingerprint, refusedKey = "client|" + artifact
        if refusals.value(for: revokedKey) == true {
            return .failure(Failure(outcome: outcome(start, .needsSignIn, sent: false)))
        }
        if refusals.value(for: refusedKey) == true {
            return .failure(Failure(outcome: outcome(start, .error(message: Self.clientNotRecognized), sent: false)))
        }
        let confirmed = confirmedSecrets.value(for: artifact)
        let secrets = (confirmed.map { [$0] } ?? []) + client.secretCandidates.filter { $0 != confirmed }
        var sent = false
        do {
            for secret in secrets {
                let form = Self.form(["client_id": client.clientID, "client_secret": secret,
                                      "refresh_token": credential.refreshToken, "grant_type": "refresh_token"])
                let (data, response) = try await http.post(Self.tokenURL,
                    headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"], body: form)
                sent = true
                UsageLog.note("antigravity token HTTP \(response.statusCode)")
                switch AntigravityQuota.tokenResult(status: response.statusCode, data: data, now: start) {
                case .token(let token, let expiresAt):
                    confirmedSecrets.set(secret, for: artifact)
                    let session = Session(accountFingerprint: credential.accountFingerprint, accessToken: token, expiresAt: expiresAt)
                    sessions.set(session, for: sessionKey)
                    return .success(session)
                case .wrongClient:
                    continue
                case .signedOut:
                    confirmedSecrets.set(secret, for: artifact)
                    refusals.set(true, for: revokedKey)
                    return .failure(Failure(outcome: outcome(start, .needsSignIn)))
                case .failed(let status):
                    if status == 429 {
                        let wait = RetryAfter.seconds(from: response, now: start)
                        return .failure(Failure(outcome: outcome(start, .rateLimited(until: start.addingTimeInterval(wait), wait: wait))))
                    }
                    return .failure(Failure(outcome: outcome(start, .error(message: "HTTP \(status)"))))
                }
            }
        } catch let error as URLError {
            return .failure(Failure(outcome: networkOutcome(error, start: start)))
        } catch {
            return .failure(Failure(outcome: outcome(start, .error(message: "Unexpected error"), sent: sent)))
        }
        refusals.set(true, for: refusedKey)
        return .failure(Failure(outcome: outcome(start, .error(message: Self.clientNotRecognized), sent: sent)))
    }

    // MARK: Helpers

    private func post(_ url: URL, token: String, install: AntigravityInstall, body: String) async throws -> (Data, HTTPURLResponse) {
        try await post(url, token: token, install: install, body: Data(body.utf8))
    }

    private func post(_ url: URL, token: String, install: AntigravityInstall, body: Data) async throws -> (Data, HTTPURLResponse) {
        try await http.post(url, headers: ["Authorization": "Bearer \(token)", "Content-Type": "application/json",
                                           "Accept": "application/json", "User-Agent": install.userAgent], body: body)
    }

    static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let pairs = fields.sorted { $0.key < $1.key }.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        return Data(pairs.joined(separator: "&").utf8)
    }

    private func networkOutcome(_ error: URLError, start: Date) -> FetchOutcome {
        UsageLog.note("antigravity network error \(error.code.rawValue)")
        return outcome(start, .stale(reason: Self.networkReason), sent: error.code != .notConnectedToInternet)
    }

    private func outcome(_ start: Date, _ status: FetchStatus, limits: [UsageLimit] = [], sent: Bool = true) -> FetchOutcome {
        FetchOutcome(snapshot: UsageSnapshot(provider: .antigravity, fetchedAt: start, limits: limits, status: status),
                     requestSent: sent)
    }
}

/// Decoding of Google's token and Cloud Code replies, kept free of I/O.
enum AntigravityQuota {
    enum TokenResult: Equatable {
        case token(String, expiresAt: Date)
        /// The secret does not belong to the client id (`invalid_client`); the next candidate is tried.
        case wrongClient
        /// The client is right but Google no longer accepts the sign-in (`invalid_grant`).
        case signedOut
        case failed(status: Int)
    }

    static func tokenResult(status: Int, data: Data, now: Date) -> TokenResult {
        struct Reply: Decodable { let access_token: String?; let expires_in: Double?; let error: String? }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        if (200..<300).contains(status) {
            guard let token = reply?.access_token, AntigravityCredential.isHeaderSafe(token) else { return .failed(status: status) }
            let lifetime = min(max(reply?.expires_in ?? 3_600, 0), 24 * 3_600)
            return .token(token, expiresAt: now.addingTimeInterval(lifetime))
        }
        switch reply?.error {
        case "invalid_client", "unauthorized_client": return .wrongClient
        case "invalid_grant": return .signedOut
        default: return .failed(status: status)
        }
    }

    /// `cloudaicompanionProject` arrives as a plain id or as an object with an `id`.
    static func project(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let value = object["cloudaicompanionProject"]
        let project = (value as? String) ?? ((value as? [String: Any])?["id"] as? String)
        guard let project, (1...256).contains(project.utf8.count) else { return nil }
        return project
    }

    struct Summary: Decodable {
        struct Group: Decodable {
            let displayName: String?
            let buckets: [Bucket]?
        }
        struct Bucket: Decodable {
            struct Remaining: Decodable { let remainingFraction: Double? }
            let bucketId: String?
            let window: String?
            let disabled: Bool?
            let remainingFraction: Double?
            let remaining: Remaining?
            let resetTime: String?
        }
        let groups: [Group]?
    }

    static let idPrefix = "antigravity_"

    /// One limit per bucket that reports how much is left. A bucket without a fraction is unknown, never 0 % or
    /// 100 %; a reply with no usable bucket gives no limits, which the provider reports as an error.
    static func limits(from data: Data, warning: Double, critical: Double) throws -> [UsageLimit] {
        let summary = try JSONDecoder().decode(Summary.self, from: data)
        var seen = Set<String>()
        return (summary.groups ?? []).flatMap { group -> [UsageLimit] in
            let name = String((group.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            return (group.buckets ?? []).compactMap { bucket in
                guard bucket.disabled != true, let bucketID = bucket.bucketId, (1...64).contains(bucketID.utf8.count),
                      let fraction = bucket.remainingFraction ?? bucket.remaining?.remainingFraction, fraction.isFinite
                else { return nil }
                let id = idPrefix + window(of: bucket, id: bucketID) + "#" + bucketID
                guard seen.insert(id).inserted else { return nil }
                let used = (1 - min(1, max(0, fraction))) * 100
                return UsageLimit(id: id, label: name.isEmpty ? "Antigravity" : name, percentUsed: used,
                                  resetsAt: AntigravityCredential.parseDate(bucket.resetTime),
                                  severity: Severity.from(percent: used, warning: warning, critical: critical))
            }
        }
    }

    /// `5h`, `weekly` or another window; read from the bucket, or from its id (`3p-5h`) when the field is missing.
    private static func window(of bucket: Summary.Bucket, id: String) -> String {
        let raw = (bucket.window ?? id.split(separator: "-").last.map(String.init) ?? "").lowercased()
        switch raw {
        case "5h", "weekly": return raw
        default: return "other"
        }
    }
}
