import Foundation
import os
import LocalAuthentication
import Security
import UsageCore

/// Where the API keys the user types in are kept. The settings hold only the reference that names the entry.
public protocol AIUsageSecrets: Sendable {
    func save(_ key: String, for reference: UUID) throws
    /// Throws `TokenReaderError.notFound` when no key is stored for the reference.
    func read(_ reference: UUID) throws -> String
    func delete(_ reference: UUID)
}

/// A generic password per account in the login Keychain, which is never synced to iCloud.
public struct AIUsageKeyStore: AIUsageSecrets {
    public static let service = "MacPocket AI Usage"
    /// Longer than any provider's key; anything bigger is a paste mistake.
    static let maximumKeyLength = 512

    public init() {}

    /// The key as it will be stored, or nil when the text cannot be one: empty, too long, or containing spaces or
    /// control characters (a key is a single printable token).
    public static func validated(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...maximumKeyLength).contains(key.utf8.count),
              key.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && $0.value < 127 }) else { return nil }
        return key
    }

    private func query(_ reference: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
         kSecAttrAccount as String: reference.uuidString]
    }

    public func save(_ key: String, for reference: UUID) throws {
        guard let key = Self.validated(key) else { throw TokenReaderError.malformed }
        SecItemDelete(query(reference) as CFDictionary)
        var item = query(reference)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrLabel as String] = Self.service
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    public func read(_ reference: UUID) throws -> String {
        let context = LAContext()
        context.interactionNotAllowed = true
        var request = query(reference)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        switch SecItemCopyMatching(request as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data, let key = String(data: data, encoding: .utf8).flatMap(Self.validated) else {
                throw TokenReaderError.malformed
            }
            return key
        case errSecItemNotFound: throw TokenReaderError.notFound
        default: throw TokenReaderError.accessDenied
        }
    }

    public func delete(_ reference: UUID) {
        let status = SecItemDelete(query(reference) as CFDictionary)
        // Removing the account cannot be undone by the user, so a key left behind is reported rather than retried.
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        Self.log.error("Couldn't delete a stored AI usage key: OSStatus \(status, privacy: .public)")
    }

    private static let log = Logger(subsystem: "com.doancan.MacPocket.aiUsage", category: "keychain")
}

/// Hands the provider the key of one account at the moment of each request.
struct AIUsageStoredKeyReader: ZAIKeyReader {
    let secrets: any AIUsageSecrets
    let reference: UUID
    func readZAIKey() throws -> String { try secrets.read(reference) }
}
