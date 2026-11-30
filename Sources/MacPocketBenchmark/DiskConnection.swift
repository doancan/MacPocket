import MacPocketCore
import Foundation
import IOKit

/// How a volume's drive reaches the Mac: the bus, the PCIe link the drive negotiated against what it and
/// its enclosure support, and the Thunderbolt or USB link in between. Explains why a drive can measure slower
/// than its box says (a PCIe 4.0 SSD in a PCIe 3.0 enclosure, a fast SSD behind a 10 Gb/s USB link).
public struct DiskConnection: Codable, Equatable, Sendable {
    public enum Bus: String, Codable, Sendable {
        /// Apple silicon's built-in SSD controller, on the chip's fabric (no PCIe link to report).
        case appleFabric
        case pcie
        case usb
        case sata
        case other
    }

    public struct PCIeLink: Codable, Equatable, Sendable {
        /// PCIe generation: 1 (2.5 GT/s) … 5 (32 GT/s).
        public let generation: Int
        public let lanes: Int

        public init(generation: Int, lanes: Int) {
            self.generation = generation
            self.lanes = lanes
        }

        /// Decodes the Link Capabilities or Link Status register: speed in bits 3…0, width in bits 9…4.
        /// Nil for values a real link can't have (tunnel ports report placeholders such as 15 × 63).
        public init?(register: Int) {
            let generation = register & 0xF, lanes = (register >> 4) & 0x3F
            guard (1...6).contains(generation), [1, 2, 4, 8, 12, 16, 32].contains(lanes) else { return nil }
            self.init(generation: generation, lanes: lanes)
        }

        /// Payload bandwidth in bytes per second after line encoding (8b/10b to Gen 2, 128b/130b after).
        public var bytesPerSecond: Double {
            let perLane: Double = switch generation {
            case 1: 2.5e9 * 0.8 / 8
            case 2: 5e9 * 0.8 / 8
            case 3: 8e9 * 128 / 130 / 8
            case 4: 16e9 * 128 / 130 / 8
            case 5: 32e9 * 128 / 130 / 8
            default: 64e9 * 242 / 256 / 8
            }
            return perLane * Double(lanes)
        }

        /// "PCIe 4.0 ×4"
        public var label: String { "PCIe \(generation).0 ×\(lanes)" }
    }

    public enum ThunderboltGeneration: String, Codable, Sendable {
        case thunderbolt3, usb4, thunderbolt5

        /// From the router's "Thunderbolt Version" (0x10 Thunderbolt 3, 0x20 USB4 / Thunderbolt 4, 0x40 and up
        /// USB4 v2 / Thunderbolt 5).
        public init(version: Int) {
            self = version >= 0x40 ? .thunderbolt5 : version >= 0x20 ? .usb4 : .thunderbolt3
        }

        public var label: String {
            switch self {
            case .thunderbolt3: "Thunderbolt 3"
            case .usb4: "USB4 / Thunderbolt 4"
            case .thunderbolt5: "Thunderbolt 5"
            }
        }

        /// The theoretical ceiling for PCIe data through the tunnel: 32 Gb/s for Thunderbolt 3 and USB4 /
        /// Thunderbolt 4 (the same as PCIe 3.0 ×4), 64 Gb/s for Thunderbolt 5. Real transfers land 15–25 % lower
        /// because of protocol overhead.
        public var pcieTunnelBytesPerSecond: Double {
            switch self {
            case .thunderbolt3, .usb4: 32e9 / 8
            case .thunderbolt5: 64e9 / 8
            }
        }
    }

    public var bus: Bus
    public var isExternal: Bool
    /// The drive's own name, e.g. "WD_BLACK SN850XE 2000GB".
    public var deviceModel: String?
    /// The fastest link the drive supports.
    public var deviceMaximumLink: PCIeLink?
    /// The link the drive is running at now.
    public var negotiatedLink: PCIeLink?
    /// The fastest link the port above the drive supports (inside an enclosure: the enclosure's bridge).
    public var slotMaximumLink: PCIeLink?
    public var thunderbolt: ThunderboltGeneration?
    /// The Thunderbolt device the drive sits in, e.g. "SanDisk Professional PRO-G40".
    public var enclosureName: String?
    /// USB link speed in bits per second (5, 10, 20 Gb/s…).
    public var usbLinkBitsPerSecond: Double?

    public init(bus: Bus, isExternal: Bool, deviceModel: String? = nil, deviceMaximumLink: PCIeLink? = nil,
                negotiatedLink: PCIeLink? = nil, slotMaximumLink: PCIeLink? = nil, thunderbolt: ThunderboltGeneration? = nil,
                enclosureName: String? = nil, usbLinkBitsPerSecond: Double? = nil) {
        self.bus = bus
        self.isExternal = isExternal
        self.deviceModel = deviceModel
        self.deviceMaximumLink = deviceMaximumLink
        self.negotiatedLink = negotiatedLink
        self.slotMaximumLink = slotMaximumLink
        self.thunderbolt = thunderbolt
        self.enclosureName = enclosureName
        self.usbLinkBitsPerSecond = usbLinkBitsPerSecond
    }

    /// USB payload after encoding: 8b/10b at 5 Gb/s, 128b/132b at 10 Gb/s and above.
    public var usbBytesPerSecond: Double? {
        usbLinkBitsPerSecond.map { $0 * ($0 <= 5e9 ? 0.8 : 128.0 / 132.0) / 8 }
    }

    /// What limits the drive's transfer rate, slowest first.
    public enum Limit: Equatable, Sendable {
        /// The drive negotiated a slower PCIe link than it supports.
        case pcieLink(running: PCIeLink, capable: PCIeLink)
        case thunderboltTunnel(ThunderboltGeneration)
        case usb(bitsPerSecond: Double)
    }

    /// The tightest known theoretical ceiling on throughput, in bytes per second, and what sets it. Nil when
    /// nothing limits it below the drive's own link (the internal SSD, or a drive running at its full link).
    public var ceiling: (bytesPerSecond: Double, limit: Limit)? {
        var candidates: [(Double, Limit)] = []
        if let negotiatedLink, let deviceMaximumLink, negotiatedLink.bytesPerSecond < deviceMaximumLink.bytesPerSecond {
            candidates.append((negotiatedLink.bytesPerSecond, .pcieLink(running: negotiatedLink, capable: deviceMaximumLink)))
        }
        if let thunderbolt {
            let tunnel = thunderbolt.pcieTunnelBytesPerSecond
            if tunnel < negotiatedLink?.bytesPerSecond ?? .infinity { candidates.append((tunnel, .thunderboltTunnel(thunderbolt))) }
        }
        if let usbLinkBitsPerSecond, let bytes = usbBytesPerSecond { candidates.append((bytes, .usb(bitsPerSecond: usbLinkBitsPerSecond))) }
        return candidates.min { $0.0 < $1.0 }.map { (bytesPerSecond: $0.0, limit: $0.1) }
    }

    /// The fastest the connection allows: the ceiling, or else the negotiated PCIe link.
    public var linkBytesPerSecond: Double? { ceiling?.bytesPerSecond ?? negotiatedLink?.bytesPerSecond }
}

// MARK: - Reading the I/O Registry

extension DiskConnection {
    /// Reads the connection of the drive holding `volumePath`. Nil when the volume isn't backed by a local
    /// device (network shares, disk images without a physical store).
    public static func read(volumePath: String) -> DiskConnection? {
        bsdName(volumePath: volumePath).flatMap(read(bsdName:))
    }

    /// The BSD name ("disk3s1s1") of the device a volume is mounted from; nil for network shares.
    public static func bsdName(volumePath: String) -> String? {
        // The startup disk's root is a sealed snapshot; its data volume shares the same physical store.
        let path = volumePath == "/" ? "/System/Volumes/Data" : volumePath
        var stats = statfs()
        guard statfs(path, &stats) == 0 else { return nil }
        let device = withUnsafeBytes(of: stats.f_mntfromname) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard device.hasPrefix("/dev/") else { return nil }
        return String(device.dropFirst(5))
    }

    /// The registry entry ID of the block storage device (the drive itself) under a BSD name — the same ID
    /// `DiskHealthReader` reports, so a health reading can be matched to its volumes exactly.
    public static func storageDeviceID(bsdName: String) -> UInt64? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        while entry != 0 {
            if IOObjectConformsTo(entry, "IOBlockStorageDevice") != 0 {
                var id: UInt64 = 0
                let found = IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS
                IOObjectRelease(entry)
                return found ? id : nil
            }
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = status == KERN_SUCCESS ? parent : 0
        }
        return nil
    }

    public static func read(bsdName: String) -> DiskConnection? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard media != 0 else { return nil }
        var chain: [[String: Any]] = []
        var entry = media
        IOObjectRetain(entry)
        // Walk up the service plane to the root, keeping only the properties the analysis needs.
        while entry != 0 {
            chain.append(Self.properties(of: entry))
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = status == KERN_SUCCESS ? parent : 0
        }
        IOObjectRelease(media)
        var connection = analyze(chain: chain)
        if let controller = connection?.thunderboltControllerIndex {
            let router = thunderboltRouter(controller: controller)
            connection?.connection.thunderbolt = router.map { ThunderboltGeneration(version: $0.version) }
            connection?.connection.enclosureName = router?.name
        }
        return connection?.connection
    }

    private static let wantedKeys = ["Protocol Characteristics", "Device Characteristics", "Model Number", "IOPCIExpressLinkCapabilities",
                                     "IOPCIExpressLinkStatus", "UsbLinkSpeed", "USB Product Name", "kUSBProductString"]

    private static func properties(of entry: io_registry_entry_t) -> [String: Any] {
        var values: [String: Any] = [:]
        var className = [CChar](repeating: 0, count: 128)
        IOObjectGetClass(entry, &className)
        values["class"] = String(decoding: className.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var name = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(entry, &name)
        values["name"] = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        values["isPCIDevice"] = IOObjectConformsTo(entry, "IOPCIDevice") != 0
        values["isUSBDevice"] = IOObjectConformsTo(entry, "IOUSBHostDevice") != 0
        for key in wantedKeys {
            if let value = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                values[key] = value
            }
        }
        return values
    }

    /// The analysis over the registry path from the media up to the root, nearest first. Pure, so it can be
    /// tested with recorded paths.
    static func analyze(chain: [[String: Any]]) -> (connection: DiskConnection, thunderboltControllerIndex: Int?)? {
        guard let protocolInfo = chain.lazy.compactMap({ $0["Protocol Characteristics"] as? [String: Any] }).first else { return nil }
        let interconnect = protocolInfo["Physical Interconnect"] as? String ?? ""
        let location = protocolInfo["Physical Interconnect Location"] as? String ?? ""
        let bus: Bus = switch interconnect {
        case "Apple Fabric": .appleFabric
        case "PCI-Express", "PCI": .pcie
        case "USB": .usb
        case "SATA": .sata
        default: .other
        }
        var connection = DiskConnection(bus: bus, isExternal: location == "External")
        connection.deviceModel = chain.lazy.compactMap { ($0["Model Number"] as? String)?.trimmingCharacters(in: .whitespaces) }.first
            ?? chain.lazy.compactMap { ($0["Device Characteristics"] as? [String: Any])?["Product Name"] as? String }.first?
                .trimmingCharacters(in: .whitespaces)

        // PCIe devices past a USB device (the path runs from the drive up) are the host's USB controller —
        // in a Thunderbolt dock, say — whose link says nothing about the drive.
        let pciDevices = chain.prefix { $0["isUSBDevice"] as? Bool != true }.filter { $0["isPCIDevice"] as? Bool == true }
        if let drive = pciDevices.first {
            connection.deviceMaximumLink = (drive["IOPCIExpressLinkCapabilities"] as? NSNumber).flatMap { PCIeLink(register: $0.intValue) }
            connection.negotiatedLink = (drive["IOPCIExpressLinkStatus"] as? NSNumber).flatMap { PCIeLink(register: $0.intValue) }
        }
        // Only the port right above the drive is trustworthy: further up, Thunderbolt tunnel ports report
        // placeholder link values.
        if pciDevices.count > 1 {
            connection.slotMaximumLink = (pciDevices[1]["IOPCIExpressLinkCapabilities"] as? NSNumber).flatMap { PCIeLink(register: $0.intValue) }
        }
        if let usb = chain.first(where: { $0["isUSBDevice"] as? Bool == true }) {
            connection.usbLinkBitsPerSecond = (usb["UsbLinkSpeed"] as? NSNumber)?.doubleValue
            if connection.bus != .usb { connection.bus = .usb }
            connection.enclosureName = (usb["USB Product Name"] as? String) ?? (usb["kUSBProductString"] as? String)
        }
        // External PCIe on Apple silicon arrives through a Thunderbolt PCIe controller "apciecN", paired with the
        // Thunderbolt controller "acioN" that owns the link.
        var controller: Int?
        if connection.bus == .pcie, connection.isExternal,
           let name = chain.lazy.compactMap({ $0["name"] as? String }).first(where: { $0.hasPrefix("apciec") }) {
            let digits = name.dropFirst("apciec".count).prefix { $0.isNumber }
            controller = Int(digits)
        }
        return (connection, controller)
    }

    /// The first device router behind Thunderbolt controller `acio<index>`: its name and Thunderbolt version.
    static func thunderboltRouter(controller index: Int) -> (name: String?, version: Int)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOThunderboltSwitch"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var best: (depth: Int, name: String?, version: Int)?
        while case let router = IOIteratorNext(iterator), router != 0 {
            defer { IOObjectRelease(router) }
            guard belongs(router, toController: "acio\(index)") else { continue }
            func value(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(router, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            let vendor = value("Device Vendor Name") as? String, model = value("Device Model Name") as? String
            let version = (value("Thunderbolt Version") as? NSNumber)?.intValue ?? 0
            // The host's own router is Apple's ("iOS"); the drive's enclosure is the first router below it.
            if vendor == "Apple Inc." && model == "iOS" { continue }
            let depth = Self.depth(of: router)
            if best == nil || depth < best?.depth ?? .max {
                let name = [vendor, model].compactMap { $0 }.joined(separator: " ")
                best = (depth, name.isEmpty ? nil : name, version)
            }
        }
        return best.map { ($0.name, $0.version) }
    }

    private static func belongs(_ entry: io_registry_entry_t, toController controller: String) -> Bool {
        var current = entry
        IOObjectRetain(current)
        defer { if current != 0 { IOObjectRelease(current) } }
        while current != 0 {
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(current, &name)
            if String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) == controller { return true }
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            current = status == KERN_SUCCESS ? parent : 0
        }
        return false
    }

    private static func depth(of entry: io_registry_entry_t) -> Int {
        var depth = 0, current = entry
        IOObjectRetain(current)
        while current != 0 {
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            current = status == KERN_SUCCESS ? parent : 0
            depth += 1
        }
        return depth
    }
}
