import Foundation
import Security
import LocalAuthentication
import CryptoKit
import UsageCore

public struct ClaudeKeychainEntry: Identifiable, Equatable, Sendable {
    public let service: String
    public let account: String
    public var id: String { service + ":" + account }
}

public enum AIUsageCredentials {
    /// Only attributes are requested; no passwords/tokens and no authentication UI.
    public static func claudeEntries() -> [ClaudeKeychainEntry] {
        #if DEBUG
        if AIUsageFixtures.requested { return [] }
        #endif
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll,
            kSecUseAuthenticationContext as String: context]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let entries = result as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let service = entry[kSecAttrService as String] as? String,
                  service.hasPrefix("Claude Code-credentials"),
                  let account = entry[kSecAttrAccount as String] as? String else { return nil }
            return ClaudeKeychainEntry(service: service, account: account)
        }.sorted { $0.service < $1.service }
    }

    /// Whether a Claude Code keychain item with this service exists: one attributes-only lookup instead of listing
    /// every generic password.
    public static func claudeEntryExists(service: String) -> Bool {
        #if DEBUG
        if AIUsageFixtures.requested { return false }
        #endif
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context]
        var result: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }

    public static func claudeServiceCandidate(directory: String) -> String {
        let digest = SHA256.hash(data: Data(directory.utf8)).map { String(format: "%02x", $0) }.joined()
        return "Claude Code-credentials-" + digest.prefix(8)
    }

    /// The service is bound only to the directory-specific namespace seen in metadata. A changed CLI
    /// naming convention never falls back to a different account's keychain entry.
    struct ProfileReader: TokenReader {
        let directory: String
        let service: String?
        func readClaudeToken() throws -> ClaudeToken {
            if let service {
                do { return try SecurityCLITokenReader(service: service, run: boundedSecurityRead).readClaudeToken() }
                catch TokenReaderError.notFound { /* macOS can fall back to a profile credential file. */ }
            } else {
                let candidate = AIUsageCredentials.claudeServiceCandidate(directory: directory)
                if AIUsageCredentials.claudeEntryExists(service: candidate) {
                    return try SecurityCLITokenReader(service: candidate, run: boundedSecurityRead).readClaudeToken()
                }
            }
            return try ClaudeFileReader(fileURL: URL(fileURLWithPath: directory).appending(path: ".credentials.json")).readClaudeToken()
        }
    }

    public struct ClaudeFileReader: TokenReader {
        public let fileURL: URL
        public init(fileURL: URL) { self.fileURL = fileURL }
        public func readClaudeToken() throws -> ClaudeToken {
            let data = try readPrivateFile(fileURL)
            struct Credential: Decodable { struct OAuth: Decodable { let accessToken: String; let expiresAt: Double? }; let claudeAiOauth: OAuth }
            guard let decoded = try? JSONDecoder().decode(Credential.self, from: data),
                  !decoded.claudeAiOauth.accessToken.isEmpty else { throw TokenReaderError.malformed }
            return ClaudeToken(accessToken: decoded.claudeAiOauth.accessToken,
                expiresAt: decoded.claudeAiOauth.expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) })
        }
    }

    static func readPrivateFile(_ url: URL) throws -> Data {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard FileManager.default.fileExists(atPath: url.path) else { throw TokenReaderError.notFound }
        guard values?.isRegularFile == true, let size = values?.fileSize, size <= 256 * 1024,
              let handle = try? FileHandle(forReadingFrom: url) else { throw TokenReaderError.accessDenied }
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 256 * 1024 + 1), data.count <= 256 * 1024 else { throw TokenReaderError.malformed }
        return data
    }

    static let boundedSecurityRead: SecurityCLITokenReader.Runner = { executable, arguments in
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                if process.isRunning, process.processIdentifier > 1 { kill(process.processIdentifier, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: watchdog)
        defer { watchdog.cancel() }
        var data = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 16 * 1024), !chunk.isEmpty {
            data.append(chunk)
            if data.count > 256 * 1024 { process.terminate(); throw TokenReaderError.malformed }
        }
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}

public enum AIUsageProviderFactory {
    public static func make(_ account: AIUsageAccount, settings: AIUsageSettings,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser) -> any UsageProvider {
        if let folder = ClaudeSessionRenewal.folder(of: account.source, home: home),
           ClaudeProfileRouting.routesToOtherProvider(folder) { return ClaudeProfileRouting.Provider() }
        let http = AIUsageHTTPClient()
        let (warning, critical) = (settings.warning, settings.critical)
        let anthropic = URL(string: "https://api.anthropic.com")!
        let renewer = settings.renewsExpiredSessions ? ClaudeSessionRenewal.renewer(for: account.source, home: home) : nil
        switch account.source {
        case .claudeKeychain(let service, let user):
            return ClaudeUsageProvider(tokenReader: SecurityCLITokenReader(service: service, account: user, run: AIUsageCredentials.boundedSecurityRead),
                httpClient: http, baseURL: anthropic, warningThreshold: warning, criticalThreshold: critical,
                renewer: renewer, renewsOnRateLimit: false)
        case .claudeProfile(let directory, let service):
            return ProfileDirectoryGuard(directory: directory, wrapped: ClaudeUsageProvider(
                tokenReader: AIUsageCredentials.ProfileReader(directory: directory, service: service),
                httpClient: http, baseURL: anthropic, warningThreshold: warning, criticalThreshold: critical,
                renewer: renewer, renewsOnRateLimit: false))
        case .codexFile(let path):
            return OpenAIUsageProvider(authReader: FileCodexAuthReader(fileURL: URL(fileURLWithPath: path)),
                httpClient: http, baseURL: URL(string: "https://chatgpt.com")!, warningThreshold: warning, criticalThreshold: critical)
        case .grokFile(let path):
            let url = URL(fileURLWithPath: path)
            return XAIUsageProvider(authReader: FileGrokAuthReader(fileURL: url), httpClient: http,
                versionURL: url.deletingLastPathComponent().appending(path: "version.json"), warningThreshold: warning, criticalThreshold: critical)
        case .antigravityKeychain:
            let reader = AntigravityKeychainReader(run: AIUsageCredentials.boundedSecurityRead)
            return AntigravityUsageProvider(readCredential: { try reader.read() }, discoverInstall: { AntigravityClientDiscovery.discover() },
                http: http, sessionKey: account.source.identity, warningThreshold: warning, criticalThreshold: critical)
        case .zaiKey(let reference, let region):
            return ZAIUsageProvider(keyReader: AIUsageStoredKeyReader(secrets: AIUsageKeyStore(), reference: reference),
                httpClient: http, region: region, warningThreshold: warning, criticalThreshold: critical)
        }
    }
}

/// Checks the profile folder before any credential is read. The Keychain entry outlives a deleted folder,
/// so without this a vanished profile would read as "sign in" (or even keep working) instead of "folder missing".
/// Nothing is removed: the folder may be on a disk that is only unmounted for now.
struct ProfileDirectoryGuard: UsageProvider {
    let directory: String
    let wrapped: any UsageProvider
    var id: ProviderID { wrapped.id }
    var minimumInterval: TimeInterval { wrapped.minimumInterval }
    var manualMinimumInterval: TimeInterval { wrapped.manualMinimumInterval }
    func credentialFingerprint() -> String? { wrapped.credentialFingerprint() }
    func fetch() async throws -> FetchOutcome {
        var isDirectory: ObjCBool = false
        // fileExists follows symlinks, so a dangling link counts as missing too.
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            return FetchOutcome(snapshot: UsageSnapshot(provider: id, fetchedAt: Date(), limits: [], status: .sourceMissing),
                                requestSent: false)
        }
        return try await wrapped.fetch()
    }
}

/// Lets Claude Code renew an expired token of one account by itself, with one small headless reply, so MacPocket
/// never writes a credential. Only an expired token starts it (not a 429), at most once an hour per account.
enum ClaudeSessionRenewal {
    static let defaultService = "Claude Code-credentials"
    static let timeout: TimeInterval = 90
    /// A profile chosen in the app's own environment, or a key that lets the reply succeed without renewing.
    static let removedVariables = ["CLAUDE_CONFIG_DIR", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
                                   "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDECODE"]
    /// Where a Claude Code installed with npm finds `node`; the app's own PATH is launchd's short default.
    static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    static func renewer(for source: AIUsageSource,
                        home: URL = FileManager.default.homeDirectoryForCurrentUser) -> TokenRenewer? {
        guard let folder = folder(of: source, home: home), !ClaudeProfileRouting.routesToOtherProvider(folder),
              let environment = environment(for: source, base: ProcessInfo.processInfo.environment) else { return nil }
        return ClaudeCodeRenewer(run: { executable, arguments in
            await ProcessRunner.run(executable: executable, arguments: arguments, timeout: timeout,
                                    environment: withSearchPath(environment, for: executable)).exitCode
        }, attempts: attempts(for: source))
    }

    /// The environment Claude Code runs in for this sign-in, or nil when running it could renew another account:
    /// a profile's Keychain entry is named after its folder path exactly as written, so the entry must match it.
    static func environment(for source: AIUsageSource, base: [String: String]) -> [String: String]? {
        var environment = base
        for name in removedVariables { environment[name] = nil }
        switch source {
        case .claudeKeychain(let service, _):
            return service == defaultService ? environment : nil
        case .claudeProfile(let directory, let service):
            guard let service, service == AIUsageCredentials.claudeServiceCandidate(directory: directory) else { return nil }
            environment["CLAUDE_CONFIG_DIR"] = directory
            return environment
        case .codexFile, .grokFile, .antigravityKeychain, .zaiKey:
            return nil
        }
    }

    /// The configuration folder Claude Code reads for this sign-in: the profile's own, or `~/.claude`.
    static func folder(of source: AIUsageSource, home: URL) -> URL? {
        switch source {
        case .claudeKeychain: home.appending(path: ".claude")
        case .claudeProfile(let directory, _): URL(fileURLWithPath: directory)
        case .codexFile, .grokFile, .antigravityKeychain, .zaiKey: nil
        }
    }

    /// Puts the folder of the located `claude` first, then the usual tool folders, ahead of the inherited PATH.
    static func withSearchPath(_ environment: [String: String], for executable: URL) -> [String: String] {
        var environment = environment
        let inherited = environment["PATH"].map { $0.split(separator: ":").map(String.init) } ?? []
        var seen = Set<String>()
        let folders = ([executable.deletingLastPathComponent().path] + searchPaths + inherited).filter { seen.insert($0).inserted }
        environment["PATH"] = folders.joined(separator: ":")
        return environment
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var attemptsBySource: [String: RenewAttempts] = [:]
    /// Rebuilding a provider after a settings change must not reset the hourly gap.
    static func attempts(for source: AIUsageSource) -> RenewAttempts {
        lock.lock()
        defer { lock.unlock() }
        if let existing = attemptsBySource[source.identity] { return existing }
        let created = RenewAttempts()
        attemptsBySource[source.identity] = created
        return created
    }
}

/// Sends a request body; only the Antigravity provider needs it, so the vendored GET-only protocol stays unchanged.
protocol AIUsagePostClient: Sendable {
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse)
}

/// Every request goes to an exact URL from the allowlist, without cookies, caches or redirects, and with a size cap.
public final class AIUsageHTTPClient: NSObject, UsageHTTPClient, AIUsagePostClient, URLSessionTaskDelegate, @unchecked Sendable {
    public static let allowedURLs: Set<String> = [
        "https://api.anthropic.com/api/oauth/usage",
        "https://chatgpt.com/backend-api/wham/usage",
        "https://cli-chat-proxy.grok.com/v1/billing?format=credits",
        "https://oauth2.googleapis.com/token",
        "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist",
        "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary",
        ZAIRegion.global.quotaURL.absoluteString,
        ZAIRegion.china.quotaURL.absoluteString
    ]
    static let maximumBodySize = 16 * 1024
    static let maximumResponseSize = 512 * 1024
    private func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }
    public func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        try await send(url, method: "GET", headers: headers, body: nil)
    }
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        guard body.count <= Self.maximumBodySize else { throw URLError(.dataLengthExceedsMaximum) }
        return try await send(url, method: "POST", headers: headers, body: body)
    }
    private func send(_ url: URL, method: String, headers: [String: String], body: Data?) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard Self.allowedURLs.contains(url.absoluteString) else { throw URLError(.unsupportedURL) }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { bytes.task.cancel(); throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.maximumResponseSize else { bytes.task.cancel(); throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return (data, response)
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? { nil }
}
