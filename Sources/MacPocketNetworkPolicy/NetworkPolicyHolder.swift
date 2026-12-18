import Foundation

/// The filter's rules in force. Flows are judged on the system's queues while a configuration change can
/// replace the rules at any time, so both go through a lock.
public final class AppNetworkPolicyHolder: @unchecked Sendable {
    public static let configurationKey = "policy"
    private let lock = NSLock()
    private var current: AppNetworkPolicy

    public init(_ policy: AppNetworkPolicy = AppNetworkPolicy()) { current = policy }

    public var policy: AppNetworkPolicy { lock.withLock { current } }

    /// Takes the rules from a filter configuration's vendor settings. Returns false and keeps the rules in force
    /// when they are missing or unreadable: a broken update must not lift every block.
    @discardableResult
    public func update(from vendorConfiguration: [String: Any]?) -> Bool {
        guard let data = vendorConfiguration?[Self.configurationKey] as? Data,
              let policy = try? AppNetworkPolicy.decode(data) else { return false }
        lock.withLock { current = policy }
        return true
    }
}
