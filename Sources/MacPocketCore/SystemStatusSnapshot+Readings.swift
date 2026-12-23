import Foundation
import MacPocketShared

extension SystemStatusLevel {
    init(_ level: MenuBarLevel) {
        self = switch level {
        case .normal: .normal
        case .warning: .warning
        case .critical: .critical
        }
    }
}

extension SystemStatusSnapshot {
    /// The widget's readings, taken from the ones the app already has, each judged on `StatusScale`.
    public init(system: SystemSnapshot, awake: AwakeSession?, history: [Sample]) {
        let volume = system.volumes.first { $0.path == "/" } ?? system.volumes.first
        let disk = volume.flatMap { volume -> Disk? in
            guard volume.totalBytes > 0 else { return nil }
            let free = min(volume.totalBytes, max(0, volume.availableBytes))
            let used = Double(volume.totalBytes - free) / Double(volume.totalBytes) * 100
            return Disk(freeBytes: free, totalBytes: volume.totalBytes, level: SystemStatusLevel(StatusScale.diskUsedPercent.level(used)))
        }
        let memory = system.usedMemoryBytes.map {
            Memory(usedBytes: Int64(clamping: $0), totalBytes: Int64(clamping: system.physicalMemoryBytes),
                   level: StatusScale.memoryPressure(system.memoryPressureLevel).map(SystemStatusLevel.init))
        }
        let battery = system.power.batteryPresent ? system.power.chargePercent.map {
            Battery(percent: $0, charging: system.power.isCharging == true, level: SystemStatusLevel(StatusScale.batteryPercent.level($0)))
        } : nil
        let network = system.network.flatMap { network -> Network? in
            guard let received = network.receivedBytesPerSecond, let sent = network.sentBytesPerSecond else { return nil }
            return Network(receivedBytesPerSecond: received, sentBytesPerSecond: sent)
        }
        self.init(
            date: system.capturedAt, processorPercent: system.cpuTotalPercent, memory: memory, disk: disk, battery: battery, network: network,
            temperature: system.temperatures.flatMap(TemperatureSummary.hottest).map {
                Temperature(celsius: $0.celsius, level: SystemStatusLevel(StatusScale.temperatureCelsius.level($0.celsius)))
            },
            fan: system.fans?.max { $0.rpm < $1.rpm }.map { Fan(rpm: $0.rpm, fraction: $0.fraction) },
            keepAwake: KeepAwake(active: awake?.active == true, endsAt: awake?.active == true ? awake?.endsAt : nil),
            uptimeSeconds: system.uptimeSeconds, history: history)
    }
}

/// Averages the readings of each few minutes into one point, for the widget's trend charts.
public struct SystemStatusHistory: Sendable {
    /// With `SystemStatusSnapshot.maximumSamples` points: the last three hours.
    public static let step: TimeInterval = 5 * 60

    private struct Average: Sendable {
        var sum = 0.0, count = 0
        mutating func add(_ value: Double?) {
            guard let value, value.isFinite else { return }
            sum += value; count += 1
        }
        var value: Double? { count > 0 ? sum / Double(count) : nil }
    }

    public private(set) var samples: [SystemStatusSnapshot.Sample] = []
    private var started: Date?
    private var processor = Average(), memory = Average(), battery = Average(), network = Average(), celsius = Average()

    public init() {}

    public mutating func add(_ snapshot: SystemStatusSnapshot) {
        if let started {
            let elapsed = snapshot.date.timeIntervalSince(started)
            if elapsed >= Self.step || elapsed < 0 { closePoint(at: started) }
        }
        if started == nil { started = snapshot.date }
        processor.add(snapshot.processorPercent)
        memory.add(snapshot.memory.map { $0.usedFraction * 100 })
        battery.add(snapshot.battery?.percent)
        network.add(snapshot.network?.combinedBytesPerSecond)
        celsius.add(snapshot.temperature?.celsius)
    }

    private mutating func closePoint(at date: Date) {
        // After the clock was set back, points from its future would never leave the chart.
        samples.removeAll { $0.date >= date }
        samples.append(.init(date: date, processorPercent: processor.value, memoryPercent: memory.value, batteryPercent: battery.value,
                             networkBytesPerSecond: network.value, celsius: celsius.value))
        samples.removeFirst(max(0, samples.count - SystemStatusSnapshot.maximumSamples))
        started = nil
        processor = Average(); memory = Average(); battery = Average(); network = Average(); celsius = Average()
    }
}

/// When the widget is worth redrawing. macOS allows a widget some 40 to 70 reloads a day, so an ordinary change waits
/// for a quarter of an hour to pass and all changes until then share one reload.
public enum SystemStatusReloadPolicy {
    public static let ordinaryInterval: TimeInterval = 15 * 60
    /// A reading that became a warning.
    public static let warningInterval: TimeInterval = 5 * 60

    /// - Parameters:
    ///   - shown: what the widget drew last; nil when it never drew anything.
    ///   - reloaded: when it was last asked to redraw.
    public static func reloads(from shown: SystemStatusSnapshot?, reloaded: Date?, to snapshot: SystemStatusSnapshot, now: Date) -> Bool {
        guard let shown, let reloaded else { return true }
        // Keep Awake and pausing change when a person acts, who then looks at the result.
        if shown.keepAwake != snapshot.keepAwake || shown.monitoring != snapshot.monitoring { return true }
        let elapsed = now.timeIntervalSince(reloaded)
        guard elapsed >= 0 else { return true }
        if elapsed >= warningInterval, worsened(from: shown, to: snapshot) { return true }
        return elapsed >= ordinaryInterval && changed(from: shown, to: snapshot)
    }

    private static func levels(_ snapshot: SystemStatusSnapshot) -> [SystemStatusLevel?] {
        [snapshot.memory?.level, snapshot.disk?.level, snapshot.battery?.level, snapshot.temperature?.level]
    }

    private static func rank(_ level: SystemStatusLevel?) -> Int {
        switch level {
        case nil, .normal: 0
        case .warning: 1
        case .critical: 2
        }
    }

    private static func worsened(from old: SystemStatusSnapshot, to new: SystemStatusSnapshot) -> Bool {
        zip(levels(old), levels(new)).contains { rank($0) < rank($1) }
    }

    private static func changed(from old: SystemStatusSnapshot, to new: SystemStatusSnapshot) -> Bool {
        /// A reading that came or went counts; one that is missing in both does not.
        func moved(_ old: Double?, _ new: Double?, by step: Double) -> Bool {
            guard let old, let new else { return (old == nil) != (new == nil) }
            return abs(new - old) >= step
        }
        func networkStep(_ rate: Double?) -> Double { max(100_000, (rate ?? 0) / 2) }
        let oldRate = old.network?.combinedBytesPerSecond, newRate = new.network?.combinedBytesPerSecond
        return levels(old) != levels(new) || old.battery?.charging != new.battery?.charging
            || moved(old.processorPercent, new.processorPercent, by: 5)
            || moved(old.memory.map { $0.usedFraction * 100 }, new.memory.map { $0.usedFraction * 100 }, by: 2)
            || moved(old.disk.map { Double($0.freeBytes) }, new.disk.map { Double($0.freeBytes) }, by: 1_000_000_000)
            || moved(old.battery?.percent, new.battery?.percent, by: 2)
            || moved(old.temperature?.celsius, new.temperature?.celsius, by: 3)
            || moved(old.fan?.rpm, new.fan?.rpm, by: 200)
            || moved(oldRate, newRate, by: networkStep(oldRate))
    }
}
