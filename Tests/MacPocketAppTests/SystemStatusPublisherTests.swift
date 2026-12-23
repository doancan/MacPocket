import Foundation
@testable import MacPocketCore
import MacPocketShared
import Synchronization
import XCTest
@testable import MacPocketApp

@MainActor
final class SystemStatusPublisherTests: XCTestCase {
    private struct Refused: Error {}

    /// Stands in for macOS and the disk.
    @MainActor private final class Desktop {
        var installed: Bool? = true
        var checks = 0, reloads = 0
        nonisolated let written = Mutex<[SystemStatusSnapshot]>([])
        nonisolated let refuses = Mutex(false)

        var environment: SystemStatusPublisher.Environment {
            .init(isInstalled: { self.checks += 1; return self.installed },
                  write: { snapshot in
                      if self.refuses.withLock({ $0 }) { throw Refused() }
                      self.written.withLock { $0.append(snapshot) }
                  },
                  writeNow: { snapshot in self.written.withLock { $0.append(snapshot) } },
                  reload: { self.reloads += 1 })
        }
        var writes: [SystemStatusSnapshot] { written.withLock { $0 } }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func system(at offset: TimeInterval, cpu: Double = 30) -> SystemSnapshot {
        SystemSnapshot(capturedAt: now.addingTimeInterval(offset), hardwareModel: "", logicalCPUCount: 8, cpuUserPercent: cpu, cpuSystemPercent: 0,
                       cpuIdlePercent: nil, physicalMemoryBytes: 1_000, freeMemoryBytes: 0, wiredMemoryBytes: 0, compressedMemoryBytes: 0,
                       uptimeSeconds: 60, thermalState: "nominal", volumes: [],
                       power: PowerSnapshot(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil, lowPowerMode: false))
    }

    func testWithoutTheWidgetNothingIsWrittenAndMacOSIsAskedOnceAMinute() async {
        let desktop = Desktop()
        desktop.installed = false
        let publisher = SystemStatusPublisher(environment: desktop.environment)
        for offset in stride(from: 0.0, to: 600, by: 5) { await publisher.publish(system(at: offset), awake: nil) }
        publisher.stop()
        XCTAssertEqual(desktop.writes, [])
        XCTAssertEqual(desktop.reloads, 0)
        XCTAssertEqual(desktop.checks, 10)
    }

    func testANewWidgetGetsReadingsAndTheTrendWithinAMinute() async {
        let desktop = Desktop()
        desktop.installed = false
        let publisher = SystemStatusPublisher(environment: desktop.environment)
        for offset in stride(from: 0.0, through: 900, by: 5) { await publisher.publish(system(at: offset), awake: nil) }
        desktop.installed = true
        for offset in stride(from: 905.0, through: 960, by: 5) { await publisher.publish(system(at: offset), awake: nil) }
        XCTAssertEqual(desktop.reloads, 1)
        XCTAssertEqual(desktop.writes.first?.history.count, 3)
    }

    func testAnUnchangedMacKeepsTheFileFreshWithoutReloading() async {
        let desktop = Desktop()
        let publisher = SystemStatusPublisher(environment: desktop.environment)
        for offset in stride(from: 0.0, to: 3_600, by: 5) { await publisher.publish(system(at: offset), awake: nil) }
        XCTAssertEqual(desktop.reloads, 1)
        XCTAssertEqual(desktop.writes.count, 12)
    }

    func testNoAnswerFromMacOSCountsAsAWidget() async {
        let desktop = Desktop()
        desktop.installed = nil
        await SystemStatusPublisher(environment: desktop.environment).publish(system(at: 0), awake: nil)
        XCTAssertEqual(desktop.reloads, 1)
    }

    func testAFileThatCannotBeWrittenReloadsNothingAndIsTriedAgain() async {
        let desktop = Desktop()
        desktop.refuses.withLock { $0 = true }
        let publisher = SystemStatusPublisher(environment: desktop.environment)
        await publisher.publish(system(at: 0), awake: nil)
        XCTAssertEqual(desktop.reloads, 0)
        desktop.refuses.withLock { $0 = false }
        await publisher.publish(system(at: 5), awake: nil)
        XCTAssertEqual(desktop.reloads, 1)
    }

    func testPausingAndQuittingAreSaidOnce() async {
        let desktop = Desktop()
        let publisher = SystemStatusPublisher(environment: desktop.environment)
        await publisher.pause(now: now)
        XCTAssertEqual(desktop.writes, [], "nothing was read yet")
        await publisher.publish(system(at: 0), awake: nil)
        for offset in stride(from: 5.0, to: 60, by: 5) { await publisher.pause(now: now.addingTimeInterval(offset)) }
        publisher.stop()
        XCTAssertEqual(desktop.writes.map(\.monitoring), [.active, .paused, .stopped])
        XCTAssertEqual(desktop.writes.map(\.date), [now, now, now], "the readings keep the time they were taken")
        XCTAssertEqual(desktop.reloads, 3)
    }

    func testAWriteOnItsWayAtQuitDoesNotReplaceTheLastOne() async {
        let stored = Mutex<[SystemStatusSnapshot.Monitoring]>([]), started = Mutex(false), disk = DispatchSemaphore(value: 0)
        let publisher = SystemStatusPublisher(environment: .storing(isInstalled: { true }, reload: {}, store: { snapshot in
            if snapshot.monitoring == .active {
                started.withLock { $0 = true }
                disk.wait()
            }
            stored.withLock { $0.append(snapshot.monitoring) }
        }))
        let reading = system(at: 0)
        let publishing = Task { await publisher.publish(reading, awake: nil) }
        while !started.withLock({ $0 }) { await Task.yield() }
        // The slow write ends while the app is quitting.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { disk.signal() }
        publisher.stop()
        await publishing.value
        XCTAssertEqual(stored.withLock { $0 }, [.active, .stopped], "the widget would go on showing a running MacPocket")
    }

    func testKeepAwakeShowsOnTheNextRefresh() async {
        let desktop = Desktop()
        let publisher = SystemStatusPublisher(environment: desktop.environment)
        await publisher.publish(system(at: 0), awake: nil)
        await publisher.publish(system(at: 5), awake: AwakeSession(startedAt: now, endsAt: nil, keepDisplayAwake: true))
        XCTAssertEqual(desktop.reloads, 2)
        XCTAssertEqual(desktop.writes.last?.keepAwake, .init(active: true, endsAt: nil))
    }

    func testATapOpensThePageOfItsReading() {
        let pages = Dictionary(uniqueKeysWithValues: SystemStatusReading.allCases.map { ($0, SystemStatusLink.Destination.reading($0).page) })
        XCTAssertEqual(pages, [.processor: .performance, .memory: .performance, .uptime: .performance, .disk: .diskManager, .battery: .power,
                               .temperature: .power, .fan: .power, .keepAwake: .power, .network: .network])
        XCTAssertEqual(SystemStatusLink.Destination.overview.page, .overview)
    }
}
