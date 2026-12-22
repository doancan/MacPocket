import Foundation
import Darwin
import IOKit
import SystemConfiguration

/// Network throughput computed from interface byte counters. No network calls are made: only local
/// `getifaddrs` entries, the 64-bit interface statistics (`sysctl` `IFMIB_IFDATA`) and the System Configuration
/// primary-interface key are read.
public struct NetworkSnapshot: Codable, Sendable, Equatable {
    /// Download rate over the last sampling interval; nil until two samples exist.
    public let receivedBytesPerSecond: Double?
    /// Upload rate over the last sampling interval; nil until two samples exist.
    public let sentBytesPerSecond: Double?
    /// BSD name of the interface carrying the default route (e.g. "en0").
    public let primaryInterface: String?
    /// IPv4 address of the primary interface (local network address only).
    public let localIPv4: String?
    /// Cumulative bytes since this monitor started (reset-safe).
    public let totalReceivedBytes: UInt64
    public let totalSentBytes: UInt64

    public init(receivedBytesPerSecond: Double?, sentBytesPerSecond: Double?, primaryInterface: String?,
                localIPv4: String?, totalReceivedBytes: UInt64 = 0, totalSentBytes: UInt64 = 0) {
        self.receivedBytesPerSecond = receivedBytesPerSecond
        self.sentBytesPerSecond = sentBytesPerSecond
        self.primaryInterface = primaryInterface
        self.localIPv4 = localIPv4
        self.totalReceivedBytes = totalReceivedBytes
        self.totalSentBytes = totalSentBytes
    }

    public var combinedBytesPerSecond: Double? {
        guard let received = receivedBytesPerSecond, let sent = sentBytesPerSecond else { return nil }
        return received + sent
    }
}

/// Cumulative counters for one interface at one moment.
public struct InterfaceCounters: Equatable, Sendable {
    public let name: String
    public let receivedBytes: UInt64
    public let sentBytes: UInt64

    public init(name: String, receivedBytes: UInt64, sentBytes: UInt64) {
        self.name = name
        self.receivedBytes = receivedBytes
        self.sentBytes = sentBytes
    }
}

/// Pure delta arithmetic, kept separate from the system reads so it can be unit tested.
public enum CounterDelta {
    /// Bytes transferred between two readings of a 64-bit cumulative counter.
    ///
    /// A 64-bit byte counter does not wrap in practice, so a decrease means the counter restarted
    /// (interface down/up, sleep, VPN reconnect, driver reload). That interval contributes 0: how much of
    /// the new value was moved inside the interval is unknown, and dropping one interval is a far smaller
    /// error than the spike that counting it could add to the running totals.
    public static func bytes(previous: UInt64, current: UInt64) -> UInt64 {
        current >= previous ? current - previous : 0
    }

    /// Received/sent byte rates between two counter sets. Interfaces that appear in only one set are
    /// ignored (newly attached or removed), so attaching an adapter never produces a spike.
    public static func rates(previous: [InterfaceCounters], current: [InterfaceCounters],
                             interval: TimeInterval) -> (received: Double, sent: Double, receivedBytes: UInt64, sentBytes: UInt64)? {
        guard interval > 0 else { return nil }
        let old = Dictionary(previous.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var received: UInt64 = 0
        var sent: UInt64 = 0
        for counters in current {
            guard let before = old[counters.name] else { continue }
            received &+= bytes(previous: before.receivedBytes, current: counters.receivedBytes)
            sent &+= bytes(previous: before.sentBytes, current: counters.sentBytes)
        }
        return (Double(received) / interval, Double(sent) / interval, received, sent)
    }

    /// Interfaces counted toward throughput: physical Ethernet/Wi-Fi (`en*`) and cellular (`pdp_ip*`).
    /// Tunnels, bridges and peer-to-peer links are skipped because they re-carry `en*` traffic.
    public static func countsTowardThroughput(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }
}

public enum LocalNetwork {
    /// This Mac's IPv4 address on the default-route interface, the one other devices on the network reach it at.
    public static func ipv4Address() -> String? {
        NetworkSampler.primaryInterfaceName().flatMap { NetworkSampler.readInterfaces(includingCounters: false).ipv4[$0] }
    }

    /// The resolvers macOS asks by default, from the local System Configuration store (no network I/O).
    public static func dnsServers() -> [String] {
        dnsServers(from: SCDynamicStoreCopyValue(nil, "State:/Network/Global/DNS" as CFString) as? [String: Any])
    }

    /// The `ServerAddresses` of a DNS state entry, in order, without blanks or repeats.
    public static func dnsServers(from state: [String: Any]?) -> [String] {
        guard let addresses = state?["ServerAddresses"] as? [String] else { return [] }
        var seen = Set<String>()
        return addresses.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// Samples interface counters on each call. Not thread-safe by itself; owned by `SystemMonitor`.
struct NetworkSampler {
    private var baseline = SampleBaseline<[InterfaceCounters]>()
    private var lastRates: (received: Double, sent: Double)?
    private(set) var totalReceived: UInt64 = 0
    private(set) var totalSent: UInt64 = 0
    private var primaryCache: (name: String?, measuredAt: Date)?
    private static let primaryRefreshInterval: TimeInterval = 10

    mutating func sample(now: Date = Date()) -> NetworkSnapshot {
        let reading = Self.readInterfaces(includingCounters: true)
        let counters = reading.counters
        let rates = throughput(counters, at: now)
        if primaryCache == nil || now.timeIntervalSince(primaryCache!.measuredAt) >= Self.primaryRefreshInterval {
            primaryCache = (Self.primaryInterfaceName(), now)
        }
        let primary = primaryCache?.name ?? counters.max(by: { $0.receivedBytes < $1.receivedBytes })?.name
        return NetworkSnapshot(receivedBytesPerSecond: rates?.received, sentBytesPerSecond: rates?.sent,
                               primaryInterface: primary, localIPv4: primary.flatMap { reading.ipv4[$0] },
                               totalReceivedBytes: totalReceived, totalSentBytes: totalSent)
    }

    /// Received/sent rates of `counters` against the baseline, adding the transferred bytes to the totals.
    /// A read right after the last one repeats its rates; one after a long gap counts the bytes but gives no rate.
    mutating func throughput(_ counters: [InterfaceCounters], at now: Date) -> (received: Double, sent: Double)? {
        guard case let .measured(previous, interval) = baseline.advance(to: counters, at: now) else { return lastRates }
        let rates = CounterDelta.rates(previous: previous, current: counters, interval: interval)
        totalReceived &+= rates?.receivedBytes ?? 0
        totalSent &+= rates?.sentBytes ?? 0
        lastRates = rates.flatMap { interval <= SampleInterval.maximumForRate ? ($0.received, $0.sent) : nil }
        return lastRates
    }

    /// One `getifaddrs` pass: AF_LINK entries name the interfaces whose 64-bit counters are read (only those that
    /// count toward throughput, and only when `includingCounters`), AF_INET entries carry the addresses.
    static func readInterfaces(includingCounters: Bool) -> (counters: [InterfaceCounters], ipv4: [String: String]) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return ([], [:]) }
        defer { freeifaddrs(head) }
        var counters: [InterfaceCounters] = []
        var ipv4: [String: String] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = entry.pointee.ifa_addr else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            switch Int32(address.pointee.sa_family) {
            case AF_LINK where includingCounters && CounterDelta.countsTowardThroughput(name):
                // An interface whose statistics cannot be read is left out, never filled in from the 32-bit
                // `ifa_data` counters: mixing widths would look like a reset on the next sample.
                let link = UnsafeRawBufferPointer(start: address, count: Int(address.pointee.sa_len))
                guard let index = InterfaceStatistics.linkIndex(from: link),
                      let interfaceCounters = InterfaceStatistics.read(name: name, index: index) else { continue }
                counters.append(interfaceCounters)
            case AF_INET where ipv4[name] == nil:
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    ipv4[name] = String(decoding: host.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                }
            default: break
            }
        }
        return (counters, ipv4)
    }

    /// Reads the default-route interface from the local System Configuration store (no network I/O).
    static func primaryInterfaceName() -> String? {
        let key = "State:/Network/Global/IPv4" as CFString
        guard let value = SCDynamicStoreCopyValue(nil, key) as? [String: Any] else { return nil }
        return value["PrimaryInterface"] as? String
    }
}

/// Aggregate disk throughput from IOKit block storage driver statistics.
public struct DiskIOSnapshot: Codable, Sendable, Equatable {
    public let readBytesPerSecond: Double?
    public let writeBytesPerSecond: Double?

    public init(readBytesPerSecond: Double?, writeBytesPerSecond: Double?) {
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
    }
}

struct DiskIOSampler {
    private var baseline = SampleBaseline<[InterfaceCounters]>()
    private var last = DiskIOSnapshot(readBytesPerSecond: nil, writeBytesPerSecond: nil)

    mutating func sample(now: Date = Date()) -> DiskIOSnapshot {
        throughput(Self.readDrivers(), at: now)
    }

    /// Read/write rates of the driver counters against the baseline. A read right after the last one repeats
    /// its rates; one after a long gap gives none.
    mutating func throughput(_ current: [InterfaceCounters], at now: Date) -> DiskIOSnapshot {
        guard case let .measured(previous, interval) = baseline.advance(to: current, at: now) else { return last }
        let rates = interval <= SampleInterval.maximumForRate
            ? CounterDelta.rates(previous: previous, current: current, interval: interval) : nil
        last = DiskIOSnapshot(readBytesPerSecond: rates?.received, writeBytesPerSecond: rates?.sent)
        return last
    }

    /// Each IOBlockStorageDriver publishes cumulative "Bytes (Read)" / "Bytes (Write)" counters.
    /// Reusing `InterfaceCounters`: received = read, sent = written, keyed by registry entry ID.
    static func readDrivers() -> [InterfaceCounters] {
        guard let matching = IOServiceMatching("IOBlockStorageDriver") else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [InterfaceCounters] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            guard let property = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any] else { continue }
            let read = (property["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            let written = (property["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            result.append(InterfaceCounters(name: String(entryID), receivedBytes: read, sentBytes: written))
        }
        return result
    }
}

/// Reads an interface's 64-bit byte counters from `net.link.generic.ifdata`.
///
/// `getifaddrs` and the `NET_RT_IFLIST2` routing dump only give apps the low 32 bits of each byte counter, so
/// they wrap every 4 GiB; the interface MIB returns the full `if_data64` values.
enum InterfaceStatistics {
    /// The interface index stored in a link-layer `sockaddr_dl`, or nil when it is missing or truncated.
    static func linkIndex(from bytes: UnsafeRawBufferPointer) -> UInt16? {
        guard let offset = MemoryLayout<sockaddr_dl>.offset(of: \sockaddr_dl.sdl_index),
              bytes.count >= offset + MemoryLayout<UInt16>.size else { return nil }
        let index = bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
        return index == 0 ? nil : index
    }

    static func read(name: String, index: UInt16) -> InterfaceCounters? {
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
        var statistics = ifmibdata()
        var size = MemoryLayout<ifmibdata>.size
        guard sysctl(&mib, u_int(mib.count), &statistics, &size, nil, 0) == 0 else { return nil }
        return withUnsafeBytes(of: statistics) { counters(name: name, from: UnsafeRawBufferPointer(rebasing: $0.prefix(size))) }
    }

    /// Counters from the bytes the kernel returned, or nil when it returned less than a whole `ifmibdata`.
    static func counters(name: String, from bytes: UnsafeRawBufferPointer) -> InterfaceCounters? {
        guard bytes.count >= MemoryLayout<ifmibdata>.size else { return nil }
        let data = bytes.loadUnaligned(as: ifmibdata.self).ifmd_data
        return InterfaceCounters(name: name, receivedBytes: data.ifi_ibytes, sentBytes: data.ifi_obytes)
    }
}
