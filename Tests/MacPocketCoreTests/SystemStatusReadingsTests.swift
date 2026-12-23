import Foundation
import MacPocketShared
import Testing
@testable import MacPocketCore

@Suite struct SystemStatusReadingsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func system(at offset: TimeInterval = 0, cpu: Double? = 30, freeBytes: Int64 = 40, battery: Double? = 80, pressure: Int = 1,
                        celsius: Double = 50) -> SystemSnapshot {
        var snapshot = SystemSnapshot(
            capturedAt: now.addingTimeInterval(offset), hardwareModel: "Mac16,1", logicalCPUCount: 8, cpuUserPercent: cpu, cpuSystemPercent: cpu.map { _ in 5 },
            cpuIdlePercent: nil, physicalMemoryBytes: 1_000, freeMemoryBytes: 0, wiredMemoryBytes: 100, compressedMemoryBytes: 100,
            uptimeSeconds: 7_200, thermalState: "nominal",
            volumes: [VolumeSnapshot(name: "Backup of Ayşe", path: "/Volumes/Backup", totalBytes: 10, availableBytes: 1),
                      VolumeSnapshot(name: "Macintosh HD", path: "/", totalBytes: 100, availableBytes: freeBytes)],
            power: PowerSnapshot(source: "Battery Power", batteryPresent: battery != nil, chargePercent: battery, isCharging: false, lowPowerMode: false))
        snapshot.appMemoryBytes = 300
        snapshot.memoryPressureLevel = pressure
        snapshot.temperatures = [TemperatureReading(name: "PMU tdie1", celsius: celsius), TemperatureReading(name: "PMU tdie2", celsius: celsius - 5)]
        snapshot.fans = [FanSnapshot(rpm: 1_200, minimumRPM: nil, maximumRPM: 6_000), FanSnapshot(rpm: 1_500, minimumRPM: nil, maximumRPM: 6_000)]
        snapshot.network = NetworkSnapshot(receivedBytesPerSecond: 900, sentBytesPerSecond: 100, primaryInterface: "en0", localIPv4: "192.168.1.23")
        return snapshot
    }

    private func status(_ system: SystemSnapshot, awake: AwakeSession? = nil) -> SystemStatusSnapshot {
        SystemStatusSnapshot(system: system, awake: awake, history: [])
    }

    @Test func theReadingsAreTheAppsOwn() {
        let snapshot = status(system())
        #expect(snapshot.processorPercent == 35)
        #expect(snapshot.memory == .init(usedBytes: 500, totalBytes: 1_000, level: .normal))
        #expect(snapshot.disk == .init(freeBytes: 40, totalBytes: 100, level: .normal), "the startup disk, not the first one listed")
        #expect(snapshot.battery == .init(percent: 80, charging: false, level: .normal))
        #expect(snapshot.temperature == .init(celsius: 50, level: .normal))
        #expect(snapshot.fan == .init(rpm: 1_500, fraction: 0.25))
        #expect(snapshot.keepAwake == .init(active: false, endsAt: nil))
        #expect(status(system(battery: nil)).battery == nil)
    }

    @Test func theLevelsComeFromTheStatusScale() {
        #expect(status(system(freeBytes: 10)).disk?.level == .warning)
        #expect(status(system(freeBytes: 5)).disk?.level == .critical)
        #expect(status(system(battery: 20)).battery?.level == .warning)
        #expect(status(system(pressure: 4)).memory?.level == .critical)
        #expect(status(system(celsius: 95)).temperature?.level == .critical)
    }

    @Test func nothingPersonalReachesTheFile() throws {
        let text = String(decoding: try status(system()).encoded(), as: UTF8.self)
        for secret in ["Ayşe", "Macintosh", "192.168", "en0", "Mac16", "Volumes", "tdie"] { #expect(!text.contains(secret)) }
    }

    // MARK: History

    @Test func aPointIsTheAverageOfItsMinutes() {
        var history = SystemStatusHistory()
        for (offset, cpu) in [(0.0, 5.0), (150, 15), (300, 95)] { history.add(status(system(at: offset, cpu: cpu))) }
        #expect(history.samples.map(\.processorPercent) == [15], "10 and 20 with the system's 5; the third reading starts the next point")
        #expect(history.samples.first?.date == now)
    }

    @Test func theHistoryStaysBoundedAndSurvivesAClockSetBack() {
        var history = SystemStatusHistory()
        for step in 0...100 { history.add(status(system(at: Double(step) * 300))) }
        #expect(history.samples.count == SystemStatusSnapshot.maximumSamples)
        for step in 0...2 { history.add(status(system(at: -9_000 + Double(step) * 300))) }
        #expect(history.samples.map(\.date) == history.samples.map(\.date).sorted())
        #expect((history.samples.last?.date ?? .distantFuture) < now)
    }

    // MARK: Reloads

    private func reloads(_ old: SystemSnapshot, _ new: SystemSnapshot, awake: AwakeSession? = nil) -> Bool {
        SystemStatusReloadPolicy.reloads(from: status(old), reloaded: old.capturedAt, to: status(new, awake: awake), now: new.capturedAt)
    }

    @Test func anOrdinaryChangeWaitsAQuarterOfAnHour() {
        #expect(SystemStatusReloadPolicy.reloads(from: nil, reloaded: nil, to: status(system()), now: now))
        #expect(!reloads(system(), system(at: 14 * 60, cpu: 90)))
        #expect(reloads(system(), system(at: 15 * 60, cpu: 90)))
        #expect(!reloads(system(), system(at: 6 * 3_600, cpu: 32)), "nothing worth a redraw")
    }

    @Test func aWarningComesSoonerThanItsEnd() {
        #expect(!reloads(system(), system(at: 4 * 60, celsius: 96)))
        #expect(reloads(system(), system(at: 5 * 60, celsius: 96)))
        #expect(!reloads(system(celsius: 96), system(at: 5 * 60)))
        #expect(reloads(system(celsius: 96), system(at: 15 * 60)))
    }

    @Test func keepAwakeAndPausingShowAtOnce() {
        #expect(reloads(system(), system(at: 5), awake: AwakeSession(startedAt: now, endsAt: nil, keepDisplayAwake: true)))
        var paused = status(system(at: 5))
        paused.monitoring = .paused
        #expect(SystemStatusReloadPolicy.reloads(from: status(system()), reloaded: now, to: paused, now: now))
    }

    /// The worst ordinary day: every reading changes all the time, for sixteen hours in use.
    @Test func aBusyDayStaysWithinTheReloadBudget() {
        var shown: SystemStatusSnapshot?, reloaded: Date?, count = 0
        for offset in stride(from: 0.0, to: 16 * 3_600, by: 5) {
            let snapshot = status(system(at: offset, cpu: offset.truncatingRemainder(dividingBy: 10) == 0 ? 5 : 90))
            guard SystemStatusReloadPolicy.reloads(from: shown, reloaded: reloaded, to: snapshot, now: snapshot.date) else { continue }
            (shown, reloaded, count) = (snapshot, snapshot.date, count + 1)
        }
        #expect((60...70).contains(count))
    }
}
