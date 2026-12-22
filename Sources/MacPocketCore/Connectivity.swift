import CFNetwork
import CoreWLAN
import Foundation
import Network

/// Link and internet state for the network module. Everything except the ping is read locally; the ping sends
/// one ICMP echo to a public resolver and runs only while the user shows latency in the menu bar.
public struct ConnectivitySnapshot: Codable, Sendable, Equatable {
    public enum Link: String, Codable, Sendable { case wifi, ethernet, other, none }

    /// Whether macOS has a usable path to the internet; nil before the first path update.
    public var online: Bool?
    public var link: Link
    /// A VPN or tunnel interface carries traffic (Tailscale, WireGuard, IPsec, corporate VPNs).
    public var vpnActive: Bool
    /// Signal of the connected Wi-Fi network in dBm; nil when not on Wi-Fi, and when the sample was taken without it
    /// because nothing showed it.
    public var wifiRSSI: Int?
    /// Round trip of the last ping, nil when it hasn't run or failed.
    public var pingMilliseconds: Double?
    /// The last ping got no reply.
    public var pingFailed: Bool

    public init(online: Bool? = nil, link: Link = .none, vpnActive: Bool = false, wifiRSSI: Int? = nil,
                pingMilliseconds: Double? = nil, pingFailed: Bool = false) {
        self.online = online
        self.link = link
        self.vpnActive = vpnActive
        self.wifiRSSI = wifiRSSI
        self.pingMilliseconds = pingMilliseconds
        self.pingFailed = pingFailed
    }
}

public enum PingParser {
    /// "64 bytes from 1.1.1.1: icmp_seq=0 ttl=56 time=15.650 ms" → 15.65
    public static func milliseconds(_ output: String) -> Double? {
        guard let range = output.range(of: #"time[=<]\s*([0-9]+(?:\.[0-9]+)?)\s*ms"#, options: .regularExpression) else { return nil }
        let match = output[range]
        let digits = match.drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." }
        return Double(digits)
    }
}

public enum VPNDetector {
    /// Interface names of tunnels. `utun` alone is not enough: macOS keeps idle utun interfaces for iCloud
    /// and Continuity, so only interfaces that carry a network service (listed by the proxy settings) count.
    static let tunnelPrefixes = ["utun", "ipsec", "ppp", "tap", "tun", "wg"]

    public static func isActive(scopedInterfaces: [String]) -> Bool {
        scopedInterfaces.contains { name in tunnelPrefixes.contains { name.hasPrefix($0) } }
    }

    static func scopedInterfaces() -> [String] {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scoped = settings["__SCOPED__"] as? [String: Any] else { return [] }
        return Array(scoped.keys)
    }
}

/// Keeps the latest connectivity state. Path changes arrive from `NWPathMonitor`; the ping runs in the
/// background at most every `pingInterval` and only while enabled, so `sample` never blocks.
final class ConnectivityMonitor: @unchecked Sendable {
    /// The system reads behind a sample: each one is a round trip to another process.
    struct Readers: Sendable {
        /// Interfaces that carry a network service, from configd.
        var scopedInterfaces: @Sendable () -> [String]
        /// The Wi-Fi signal in dBm, from airportd; nil without a Wi-Fi interface.
        var wifiRSSI: @Sendable () -> Int?

        static let live = Readers(scopedInterfaces: VPNDetector.scopedInterfaces,
                                  wifiRSSI: { CWWiFiClient.shared().interface()?.rssiValue() })
    }

    static let pingHost = "1.1.1.1"
    /// A VPN can publish the network service that marks it a moment after the path change that announced it, so
    /// the VPN state is also read again after this long without one.
    static let vpnRecheckInterval: TimeInterval = 30
    private let pingInterval: TimeInterval = 10
    private let readers: Readers
    private let lock = NSLock()
    private let pathMonitor = NWPathMonitor()
    private typealias Path = (online: Bool, link: ConnectivitySnapshot.Link)
    private typealias Ping = (milliseconds: Double?, failed: Bool, at: Date)
    private typealias VPNReading = (active: Bool, readAt: Date)
    private var path: Path?
    private var ping: Ping?
    private var pinging = false
    /// The last VPN reading; dropped on every path change, the moment a tunnel can come or go.
    private var vpn: VPNReading?
    /// Counts path changes, so a VPN reading that a path change overtook is not kept.
    private var pathChanges = 0

    /// - Parameter observesPath: false leaves path changes to `pathChanged`, for tests.
    init(readers: Readers = .live, observesPath: Bool = true) {
        self.readers = readers
        guard observesPath else { return }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let link: ConnectivitySnapshot.Link = path.status != .satisfied ? .none
                : path.usesInterfaceType(.wifi) ? .wifi : path.usesInterfaceType(.wiredEthernet) ? .ethernet : .other
            self?.pathChanged(online: path.status == .satisfied, link: link)
        }
        pathMonitor.start(queue: DispatchQueue(label: "MacPocket.connectivity", qos: .utility))
    }

    deinit { pathMonitor.cancel() }

    func pathChanged(online: Bool, link: ConnectivitySnapshot.Link) {
        lock.withLock {
            path = (online, link)
            vpn = nil
            pathChanges += 1
        }
    }

    /// - Parameter readingWiFiSignal: whether anything shown needs `wifiRSSI`; the signal is not read otherwise.
    func sample(pingEnabled: Bool, readingWiFiSignal: Bool, now: Date = Date()) -> ConnectivitySnapshot {
        let state = lock.withLock { () -> (path: Path?, ping: Ping?, startPing: Bool, vpn: VPNReading?, pathChanges: Int) in
            let due = pingEnabled && !pinging && (self.ping.map { now.timeIntervalSince($0.at) >= pingInterval } ?? true)
            if due { pinging = true }
            if !pingEnabled { self.ping = nil }
            return (self.path, self.ping, due, self.vpn, self.pathChanges)
        }
        if state.startPing { runPing() }
        let link = state.path?.link ?? .none
        var rssi: Int?
        // A placeholder sample (0 or −128 dBm) is no reading; the menu bar shows unknown rather than a dead signal.
        if readingWiFiSignal, link == .wifi, let value = readers.wifiRSSI(), WiFiSignal.isPlausible(value) { rssi = value }
        return ConnectivitySnapshot(online: state.path?.online, link: link,
                                    vpnActive: vpnActive(cached: state.vpn, pathChanges: state.pathChanges, now: now),
                                    wifiRSSI: rssi, pingMilliseconds: state.ping?.milliseconds, pingFailed: state.ping?.failed ?? false)
    }

    private func vpnActive(cached: VPNReading?, pathChanges: Int, now: Date) -> Bool {
        // A clock set back makes the reading's age negative: read again rather than trust it.
        if let cached, now >= cached.readAt, now.timeIntervalSince(cached.readAt) < Self.vpnRecheckInterval { return cached.active }
        let active = VPNDetector.isActive(scopedInterfaces: readers.scopedInterfaces())
        lock.withLock { if self.pathChanges == pathChanges { vpn = (active, now) } }
        return active
    }

    private func runPing() {
        Task.detached(priority: .utility) { [weak self] in
            let result = try? await BoundedProcess.run("/sbin/ping", ["-c", "1", "-t", "2", "-q", Self.pingHost], timeout: 4)
            let milliseconds = result.flatMap { $0.status == 0 ? Self.roundTrip($0.output) : nil }
            self?.lock.withLock {
                self?.ping = (milliseconds, milliseconds == nil, Date())
                self?.pinging = false
            }
        }
    }

    /// `-q` prints only the summary: "round-trip min/avg/max/stddev = 15.650/15.650/15.650/0.000 ms".
    static func roundTrip(_ output: String) -> Double? {
        if let line = output.split(separator: "\n").first(where: { $0.contains("round-trip") || $0.contains("rtt") }),
           let values = line.split(separator: "=").last?.trimmingCharacters(in: .whitespaces).split(separator: "/"),
           values.count >= 2, let average = Double(values[1]) { return average }
        return PingParser.milliseconds(output)
    }
}
