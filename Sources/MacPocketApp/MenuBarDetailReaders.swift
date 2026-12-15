import MacPocketCore
import SwiftUI

/// The reads a popover page makes on its own while it is on screen, beside the shared system sample. Live by
/// default; render tests substitute fixed values so no test touches the hardware or the network.
struct MenuBarDetailReaders: Sendable {
    /// Battery wear; changes over weeks, so the Power page reads it once each time it opens.
    var batteryHealth: @Sendable () -> BatteryHealthSummary? = { PowerInspector.overview().batteryHealth }
    /// The joined Wi-Fi network. Reads the interface only; never scans and never asks for Location access.
    var wifiLink: @Sendable () -> WiFiLink? = { WiFiReader.link() }
    var publicIP: PublicIPService = .shared
    /// Per-process disk rates since the sampler's previous call.
    var diskActivity: @Sendable (ProcessDiskActivitySampler) async -> ProcessDiskActivity = { await $0.sample() }
}

extension EnvironmentValues {
    @Entry var menuBarDetailReaders = MenuBarDetailReaders()
}

/// The public IP address for the Network popover and Ağ Yönetimi › Genel Durum, kept for `PublicIPState.lifetime`
/// so opening either again does not ask again.
@MainActor
@Observable
final class PublicIPService {
    nonisolated static let shared = PublicIPService(fetch: { try await PublicIPLookup.fetch() })
    /// How often a surface showing the address checks whether the cached answer has expired; asking happens only
    /// once it has (`PublicIPState.lifetime`).
    nonisolated static let checkInterval = Duration.seconds(30)

    private(set) var state = PublicIPState()
    /// The network a request is under way for. Only a request for the same network waits for it: a network change
    /// asks at once, even while the previous network's request is still being cancelled.
    private(set) var loadingNetwork: String?
    var loading: Bool { loadingNetwork != nil }
    @ObservationIgnored private let fetch: @Sendable () async throws -> String
    @ObservationIgnored private let now: @Sendable () -> Date

    nonisolated init(fetch: @escaping @Sendable () async throws -> String, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fetch = fetch
        self.now = now
    }

    func refreshIfDue(on network: String) async {
        guard loadingNetwork != network, state.isDue(on: network, now: now()) else { return }
        loadingNetwork = network
        defer { if loadingNetwork == network { loadingNetwork = nil } }
        let result: PublicIPState.Result
        do { result = .address(try await fetch()) }
        catch is CancellationError { return }
        catch { result = .failed }
        // The popover closing mid-request is not a failure worth waiting a minute for.
        guard !Task.isCancelled else { return }
        state.record(result, on: network, at: now())
    }
}
