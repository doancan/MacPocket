import Darwin
import Foundation

/// A reading the Mac Status widget can show in one of its places.
public enum SystemStatusReading: String, CaseIterable, Sendable, Identifiable {
    case processor, memory, disk, battery, network, temperature, fan, keepAwake, uptime
    public var id: String { rawValue }
}

/// How a reading stands on MacPocket's one scale. The app judges it and writes the result, so the widget holds no
/// limits of its own.
public enum SystemStatusLevel: String, Codable, Sendable {
    case normal, warning, critical
}

/// The readings the Mac Status widget draws. The app writes them to one small file; the sandboxed widget only reads
/// it. Nothing in it names the Mac, its owner, a network or a program.
public struct SystemStatusSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    /// The widget's kind, which the app names when it asks the widget to reload.
    public static let widgetKind = "MacPocket.SystemStatus"
    static let fileName = "system-status.json"
    public static let maximumFileBytes = 64 * 1_024
    public static let maximumSamples = 36

    /// Whether the app was still taking readings when it wrote the file.
    public enum Monitoring: String, Codable, Sendable { case active, paused, stopped }

    public struct Memory: Codable, Equatable, Sendable {
        public let usedBytes: Int64, totalBytes: Int64, level: SystemStatusLevel?
        public init(usedBytes: Int64, totalBytes: Int64, level: SystemStatusLevel?) {
            self.usedBytes = usedBytes; self.totalBytes = totalBytes; self.level = level
        }
        public var usedFraction: Double { Double(usedBytes) / Double(totalBytes) }
    }

    public struct Disk: Codable, Equatable, Sendable {
        public let freeBytes: Int64, totalBytes: Int64, level: SystemStatusLevel?
        public init(freeBytes: Int64, totalBytes: Int64, level: SystemStatusLevel?) {
            self.freeBytes = freeBytes; self.totalBytes = totalBytes; self.level = level
        }
        public var freeFraction: Double { Double(freeBytes) / Double(totalBytes) }
    }

    public struct Battery: Codable, Equatable, Sendable {
        public let percent: Double, charging: Bool, level: SystemStatusLevel?
        public init(percent: Double, charging: Bool, level: SystemStatusLevel?) {
            self.percent = percent; self.charging = charging; self.level = level
        }
    }

    public struct Network: Codable, Equatable, Sendable {
        public let receivedBytesPerSecond: Double, sentBytesPerSecond: Double
        public init(receivedBytesPerSecond: Double, sentBytesPerSecond: Double) {
            self.receivedBytesPerSecond = receivedBytesPerSecond; self.sentBytesPerSecond = sentBytesPerSecond
        }
        public var combinedBytesPerSecond: Double { receivedBytesPerSecond + sentBytesPerSecond }
    }

    public struct Temperature: Codable, Equatable, Sendable {
        public let celsius: Double, level: SystemStatusLevel?
        public init(celsius: Double, level: SystemStatusLevel?) { self.celsius = celsius; self.level = level }
    }

    public struct Fan: Codable, Equatable, Sendable {
        /// `fraction` is the share of the fan's maximum speed; nil when the Mac reports no maximum.
        public let rpm: Double, fraction: Double?
        public init(rpm: Double, fraction: Double?) { self.rpm = rpm; self.fraction = fraction }
    }

    public struct KeepAwake: Codable, Equatable, Sendable {
        /// `endsAt` is nil while a session lasts until it is stopped.
        public let active: Bool, endsAt: Date?
        public init(active: Bool, endsAt: Date?) { self.active = active; self.endsAt = endsAt }
        public func isActive(at date: Date) -> Bool { active && endsAt.map { $0 > date } ?? true }
    }

    /// The averages of a few minutes, for the trend charts.
    public struct Sample: Codable, Equatable, Sendable {
        public let date: Date
        public let processorPercent: Double?, memoryPercent: Double?, batteryPercent: Double?
        public let networkBytesPerSecond: Double?, celsius: Double?
        public init(date: Date, processorPercent: Double?, memoryPercent: Double?, batteryPercent: Double?,
                    networkBytesPerSecond: Double?, celsius: Double?) {
            self.date = date
            self.processorPercent = processorPercent; self.memoryPercent = memoryPercent; self.batteryPercent = batteryPercent
            self.networkBytesPerSecond = networkBytesPerSecond; self.celsius = celsius
        }
    }

    public let version: Int
    public let date: Date
    public var monitoring: Monitoring
    public var processorPercent: Double?
    public var memory: Memory?
    public var disk: Disk?
    public var battery: Battery?
    public var network: Network?
    public var temperature: Temperature?
    public var fan: Fan?
    public var keepAwake: KeepAwake?
    public var uptimeSeconds: Double?
    public var history: [Sample]

    public init(date: Date, monitoring: Monitoring = .active, processorPercent: Double? = nil, memory: Memory? = nil,
                disk: Disk? = nil, battery: Battery? = nil, network: Network? = nil, temperature: Temperature? = nil,
                fan: Fan? = nil, keepAwake: KeepAwake? = nil, uptimeSeconds: Double? = nil, history: [Sample] = []) {
        version = Self.currentVersion
        self.date = date
        self.monitoring = monitoring
        self.processorPercent = processorPercent
        self.memory = memory
        self.disk = disk
        self.battery = battery
        self.network = network
        self.temperature = temperature
        self.fan = fan
        self.keepAwake = keepAwake
        self.uptimeSeconds = uptimeSeconds
        self.history = history
    }

    /// The same snapshot without values no Mac can have: each is dropped on its own, so the others still show.
    public var plausible: Self {
        func percent(_ value: Double?) -> Double? { value.flatMap { (0...100).contains($0) ? $0 : nil } }
        func positive(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 >= 0 && $0 < 1e15 ? $0 : nil } }
        func celsius(_ value: Double?) -> Double? { value.flatMap { (-40...150).contains($0) ? $0 : nil } }
        var result = self
        result.processorPercent = percent(processorPercent)
        result.memory = memory.flatMap { $0.totalBytes > 0 && (0...$0.totalBytes).contains($0.usedBytes) ? $0 : nil }
        result.disk = disk.flatMap { $0.totalBytes > 0 && (0...$0.totalBytes).contains($0.freeBytes) ? $0 : nil }
        result.battery = battery.flatMap { percent($0.percent) == nil ? nil : $0 }
        result.network = network.flatMap {
            positive($0.receivedBytesPerSecond) == nil || positive($0.sentBytesPerSecond) == nil ? nil : $0
        }
        result.temperature = temperature.flatMap { celsius($0.celsius) == nil ? nil : $0 }
        result.fan = fan.flatMap { fan in
            guard (0...20_000).contains(fan.rpm) else { return nil }
            return Fan(rpm: fan.rpm, fraction: fan.fraction.flatMap { (0...1).contains($0) ? $0 : nil })
        }
        result.uptimeSeconds = positive(uptimeSeconds)
        result.history = history.suffix(Self.maximumSamples).map {
            Sample(date: $0.date, processorPercent: percent($0.processorPercent), memoryPercent: percent($0.memoryPercent),
                   batteryPercent: percent($0.batteryPercent), networkBytesPerSecond: positive($0.networkBytesPerSecond),
                   celsius: celsius($0.celsius))
        }.sorted { $0.date < $1.date }
        return result
    }

    // MARK: - File

    public static var fileURL: URL { PocketIdentity.supportDirectory.appending(path: fileName, directoryHint: .notDirectory) }

    /// The file as the sandboxed widget reaches it: see `SystemDataSummary.realHomeFileURL()`.
    public static func realHomeFileURL() -> URL? {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appending(path: PocketIdentity.supportPathInHome).appending(path: fileName)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(plausible)
    }

    /// Nil for anything this version cannot read: a missing, damaged or oversized file, or one a newer MacPocket wrote.
    public static func decoded(from data: Data) -> Self? {
        guard data.count <= maximumFileBytes else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(Self.self, from: data), snapshot.version == currentVersion else { return nil }
        return snapshot.plausible
    }

    public static func load(fromFile url: URL) -> Self? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumFileBytes + 1) else { return nil }
        return decoded(from: data)
    }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }
}

/// The address a tap on the widget hands to MacPocket: the page of a reading, or Overview without one. Its scheme is
/// the app's own identifier, so MacPocket and MacPocket Dev never answer for each other.
public enum SystemStatusLink {
    private static let host = "system-status"

    public static func url(for reading: SystemStatusReading?, bundleIdentifier: String = PocketIdentity.appBundleIdentifier) -> URL? {
        var components = URLComponents()
        components.scheme = bundleIdentifier
        components.host = host
        components.path = reading.map { "/\($0.rawValue)" } ?? "/"
        return components.url
    }

    public enum Destination: Equatable, Sendable { case overview, reading(SystemStatusReading) }

    /// Nil for an address that is not the widget's. A reading this version does not know opens Overview.
    public static func destination(of url: URL, bundleIdentifier: String = PocketIdentity.appBundleIdentifier) -> Destination? {
        guard url.scheme?.lowercased() == bundleIdentifier.lowercased(), url.host() == host else { return nil }
        return SystemStatusReading(rawValue: url.lastPathComponent).map(Destination.reading) ?? .overview
    }
}
