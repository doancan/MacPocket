import Foundation
import Darwin
import NetworkExtension
import Security
import MacPocketNetworkPolicy

/// The system owns this process. No host UI, capture or browsing code is linked into the provider.
final class MacPocketFilterDataProvider: NEFilterDataProvider {
    private let rules = AppNetworkPolicyHolder()
    private var configurationObservation: NSKeyValueObservation?

    override func startFilter(completionHandler: @escaping @Sendable (Error?) -> Void) {
        guard rules.update(from: filterConfiguration.vendorConfiguration) else {
            completionHandler(NSError(domain: "MacPocket.NetworkFilter", code: 1))
            return
        }
        // "Apply Rules" while the filter runs saves a new configuration; the system then updates this property
        // and expects the provider to observe it, rather than restarting the filter.
        configurationObservation = observe(\.filterConfiguration, options: [.new]) { [rules] provider, _ in
            rules.update(from: provider.filterConfiguration.vendorConfiguration)
        }
        let rule = NEFilterRule(networkRule: NENetworkRule(remoteNetworkEndpoint: nil, remotePrefix: 0, localNetworkEndpoint: nil, localPrefix: 0, protocol: .any, direction: .any), action: .filterData)
        apply(NEFilterSettings(rules: [rule], defaultAction: .allow), completionHandler: completionHandler)
    }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping @Sendable () -> Void) {
        configurationObservation?.invalidate()
        configurationObservation = nil
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        rules.policy.action(for: ApplicationSigningIdentity.read(auditToken: flow.sourceAppAuditToken)) == .deny ? .drop() : .allow()
    }

}
NEProvider.startSystemExtensionMode()
dispatchMain()
