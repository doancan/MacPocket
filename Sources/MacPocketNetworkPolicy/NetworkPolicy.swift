import Foundation

public enum AppNetworkAction: String, Codable, CaseIterable, Sendable { case allow, deny }
public struct AppNetworkIdentity: Codable, Hashable, Sendable {
    public let identifier: String
    public let teamIdentifier: String?
    public let codeHash: String?
    public init(identifier: String, teamIdentifier: String?, codeHash: String? = nil) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
        self.codeHash = teamIdentifier?.isEmpty == false ? nil : codeHash
    }
}
public struct AppNetworkRule: Codable, Equatable, Identifiable, Sendable {
    public var id: AppNetworkIdentity { identity }
    public let identity: AppNetworkIdentity
    public let name: String
    public var action: AppNetworkAction
    public var enabled: Bool
    public init(identity: AppNetworkIdentity, name: String, action: AppNetworkAction = .deny, enabled: Bool = true) {
        self.identity = identity
        self.name = name
        self.action = action
        self.enabled = enabled
    }
}
public struct AppNetworkPolicy: Codable, Equatable, Sendable {
    public var rules: [AppNetworkRule]
    public init(rules: [AppNetworkRule] = []) { self.rules = rules }
    /// Unknown applications and missing attribution pass. A rule never matches solely by a display name or
    /// PID. A team-signed rule also covers the app's own helpers, signed `<identifier>.<something>` by the same
    /// team: Electron and Chromium apps do their networking there. A rule for the exact identifier comes first,
    /// so an app the person allowed is not blocked by another app's rule whose identifier is a prefix of it. An
    /// ad hoc rule stays exact.
    public func action(for identity: AppNetworkIdentity?) -> AppNetworkAction {
        guard let identity else { return .allow }
        let exact = rules.filter { $0.enabled && $0.identity.identifier == identity.identifier && Self.signatureMatches($0.identity, identity) }
        let matches = exact.isEmpty ? rules.filter { rule in
            rule.enabled && rule.identity.teamIdentifier != nil && identity.identifier.hasPrefix(rule.identity.identifier + ".")
                && Self.signatureMatches(rule.identity, identity)
        } : exact
        return matches.contains(where: { $0.action == .deny }) ? .deny : .allow
    }

    /// The same developer team, or for an ad hoc rule the same code.
    private static func signatureMatches(_ rule: AppNetworkIdentity, _ identity: AppNetworkIdentity) -> Bool {
        if let team = rule.teamIdentifier { return !team.isEmpty && team == identity.teamIdentifier }
        guard let hash = rule.codeHash, !hash.isEmpty else { return false }
        return hash == identity.codeHash
    }
    /// More rules than this are refused when a policy is read.
    public static let maximumRules = 512

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 262_144 else { throw PolicyError.invalid }
        let policy = try JSONDecoder().decode(Self.self, from: data)
        guard policy.rules.count <= maximumRules, policy.rules.allSatisfy({ rule in
            !rule.identity.identifier.isEmpty && rule.identity.identifier.utf8.count <= 512 && rule.name.utf8.count <= 1024 &&
            (rule.identity.teamIdentifier?.isEmpty == false || rule.identity.codeHash?.isEmpty == false)
        }) else { throw PolicyError.invalid }
        guard Set(policy.rules.map(\.id)).count == policy.rules.count else { throw PolicyError.invalid }
        return policy
    }
    public enum PolicyError: Error { case invalid }
}
