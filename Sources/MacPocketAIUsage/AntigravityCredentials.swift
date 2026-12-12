import CryptoKit
import Foundation
import LocalAuthentication
import Security
import UsageCore

/// The Google sign-in that Antigravity (the app and its `agy` CLI) keeps in the login Keychain.
struct AntigravityCredential: Sendable, CustomStringConvertible {
    static let keychainService = "gemini"
    static let keychainAccount = "antigravity"
    static let valuePrefix = "go-keyring-base64:"
    static let maximumSize = 64 * 1024

    let accessToken: String?
    let expiresAt: Date?
    let refreshToken: String
    /// A hash of the signed-in address (of the refresh token when there is none), so another account changes it.
    let accountFingerprint: String
    /// Names the stored refresh token without holding it, so a revoked one is recognised until it changes.
    let refreshTokenFingerprint: String

    var description: String { "AntigravityCredential(expiresAt: \(expiresAt.map(String.init(describing:)) ?? "nil"))" }

    func accessToken(validAt date: Date) -> String? {
        guard let accessToken, let expiresAt, expiresAt > date else { return nil }
        return accessToken
    }

    /// Parses the go-keyring value: the prefix, then base64 of `{"token": {...}, "id_token_email": ...}`.
    static func parse(_ raw: Data) throws -> AntigravityCredential {
        guard raw.count <= maximumSize, let text = String(data: raw, encoding: .utf8) else { throw TokenReaderError.malformed }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix(valuePrefix), let json = Data(base64Encoded: String(value.dropFirst(valuePrefix.count))) else {
            throw TokenReaderError.malformed
        }
        struct Stored: Decodable {
            struct Token: Decodable {
                let access_token: String?
                let refresh_token: String?
                let expiry: String?
            }
            let token: Token?
            let id_token_email: String?
        }
        guard let stored = try? JSONDecoder().decode(Stored.self, from: json),
              let refresh = stored.token?.refresh_token, isHeaderSafe(refresh) else { throw TokenReaderError.malformed }
        let access = stored.token?.access_token.flatMap { isHeaderSafe($0) ? $0 : nil }
        let refreshFingerprint = hash("antigravity-refresh\n" + refresh)
        // Without the e-mail the refresh token stands for the account, so another sign-in never reuses a session.
        let email = (stored.id_token_email ?? "").lowercased()
        let fingerprint = email.isEmpty ? refreshFingerprint : hash("antigravity\n" + email)
        return AntigravityCredential(accessToken: access, expiresAt: parseDate(stored.token?.expiry),
                                     refreshToken: refresh, accountFingerprint: fingerprint,
                                     refreshTokenFingerprint: refreshFingerprint)
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// RFC 3339 as Go writes it, with up to nine fractional digits, which `ISO8601DateFormatter` does not read.
    static func parseDate(_ text: String?) -> Date? {
        guard var text, !text.isEmpty else { return nil }
        if let dot = text.firstIndex(of: "."),
           let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            text.removeSubrange(dot..<zone)
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    static func isHeaderSafe(_ value: String) -> Bool {
        (1...4096).contains(value.utf8.count) && value.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }
}

/// Reads the item through /usr/bin/security, which Antigravity's own keyring trusts, so no prompt appears.
struct AntigravityKeychainReader: Sendable {
    private static let itemNotFound: Int32 = 44
    let run: SecurityCLITokenReader.Runner

    func read() throws -> AntigravityCredential {
        let result: (status: Int32, output: Data)
        do {
            result = try run(URL(fileURLWithPath: "/usr/bin/security"), ["find-generic-password",
                "-s", AntigravityCredential.keychainService, "-a", AntigravityCredential.keychainAccount, "-w"])
        } catch {
            throw TokenReaderError.accessDenied
        }
        switch result.status {
        case 0: return try AntigravityCredential.parse(result.output)
        case Self.itemNotFound: throw TokenReaderError.notFound
        default: throw TokenReaderError.accessDenied
        }
    }

    /// Asks only for the item's attributes: no secret and no authentication UI.
    static func isSignedIn() -> Bool {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AntigravityCredential.keychainService,
            kSecAttrAccount as String: AntigravityCredential.keychainAccount,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context]
        var result: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }
}

/// The OAuth client Antigravity signs in with. Its id and secret ship inside Antigravity's own binaries, so they
/// are read from the installed copy instead of being part of MacPocket (ADR 0018).
struct AntigravityOAuthClient: Sendable, Equatable, CustomStringConvertible {
    /// The public id of Antigravity's personal Google account sign-in.
    static let consumerClientID = "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com"

    let clientID: String
    /// Every secret found in the binary; the binary holds several clients and their pairing is not visible in it.
    let secretCandidates: [String]

    var description: String { "AntigravityOAuthClient(\(clientID), candidates: \(secretCandidates.count))" }
}

/// One installed Antigravity binary and the client it identifies as.
struct AntigravityArtifact: Sendable {
    let url: URL
    /// `cli` for `agy`, `hub` for the app.
    let product: String
    let version: String

    /// Cloud Code returns every model group only to a client that names itself and its version, as Antigravity does.
    var userAgent: String? {
        guard (1...32).contains(version.utf8.count), version.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
        #if arch(arm64)
        return "antigravity/\(product)/\(version) darwin/arm64"
        #else
        return "antigravity/\(product)/\(version) darwin/amd64"
        #endif
    }
}

/// The installed Antigravity a refresh uses: its OAuth client, the binary's cache key and its User-Agent.
struct AntigravityInstall: Sendable {
    let client: AntigravityOAuthClient
    let cacheKey: String
    let userAgent: String
}

enum AntigravityClientDiscovery {
    static let maximumCandidates = 8
    private static let secretPrefix = Data("GOCSPX-".utf8)
    private static let secretBodyLength = 28
    private static let clientIDMarker = Data(AntigravityOAuthClient.consumerClientID.utf8)

    /// The installed Antigravity binaries that carry its OAuth client: the `agy` CLI from Homebrew and the
    /// language server inside Antigravity.app, each with the client name Cloud Code expects from it.
    static func candidateArtifacts(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [AntigravityArtifact] {
        let fm = FileManager.default
        var artifacts: [AntigravityArtifact] = []
        for caskroom in ["/opt/homebrew/Caskroom/antigravity-cli", "/usr/local/Caskroom/antigravity-cli"] {
            for folder in (try? fm.contentsOfDirectory(atPath: caskroom))?.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) ?? [] {
                // Homebrew names the folder "<version>,<build>".
                let version = String(folder.prefix { $0 != "," })
                artifacts.append(AntigravityArtifact(url: URL(fileURLWithPath: caskroom).appending(path: folder).appending(path: "antigravity"),
                                                     product: "cli", version: version))
            }
        }
        for applications in [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")] {
            let app = applications.appending(path: "Antigravity.app")
            let version = Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            artifacts.append(AntigravityArtifact(url: app.appending(path: "Contents/Resources/bin/language_server"),
                                                 product: "hub", version: version))
        }
        return artifacts.filter { $0.userAgent != nil && fm.isReadableFile(atPath: $0.url.path) }
    }

    /// The consumer client with the secrets found next to its id; nil when the artifact does not carry the id.
    static func parse(_ data: Data) -> AntigravityOAuthClient? {
        guard data.range(of: clientIDMarker) != nil else { return nil }
        var secrets: [String] = []
        var search = data.startIndex..<data.endIndex
        while let match = data.range(of: secretPrefix, in: search) {
            search = match.upperBound..<data.endIndex
            let end = match.upperBound + secretBodyLength
            // A Go binary packs its strings without separators, so the fixed length marks the end, not the next byte.
            guard end <= data.endIndex, data[match.upperBound..<end].allSatisfy(isSecretByte),
                  let secret = String(data: data[match.lowerBound..<end], encoding: .ascii),
                  !secrets.contains(secret) else { continue }
            secrets.append(secret)
            if secrets.count == maximumCandidates { break }
        }
        return secrets.isEmpty ? nil : AntigravityOAuthClient(clientID: AntigravityOAuthClient.consumerClientID,
                                                             secretCandidates: secrets)
    }

    private static func isSecretByte(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || byte == 0x2D || byte == 0x5F
    }

    /// The client of the first installed binary that has one. Each binary is read once per path, size and date;
    /// mapping it keeps a 200+ MB file out of memory.
    static func discover(artifacts: [AntigravityArtifact] = candidateArtifacts()) -> AntigravityInstall? {
        for artifact in artifacts {
            // File attributes, not URL resource values: those are cached on the URL and would miss an update.
            guard let userAgent = artifact.userAgent,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: artifact.url.path),
                  let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date else { continue }
            let key = "\(artifact.url.path)|\(size)|\(modified.timeIntervalSince1970)"
            let client: AntigravityOAuthClient?
            if let cached = cache.value(for: key) {
                client = cached
            } else {
                client = (try? Data(contentsOf: artifact.url, options: .alwaysMapped)).flatMap(parse)
                cache.set(client, for: key)
            }
            if let client { return AntigravityInstall(client: client, cacheKey: key, userAgent: userAgent) }
        }
        return nil
    }

    static let cache = LockedCache<AntigravityOAuthClient?>()
}

/// A small lock-protected dictionary shared by every provider instance; providers are rebuilt on settings changes.
final class LockedCache<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Value] = [:]

    func value(for key: String) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    func set(_ value: Value, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = value
    }

    func remove(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = nil
    }
}
