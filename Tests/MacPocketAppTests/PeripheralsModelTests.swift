import Synchronization
import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

/// Stands in for System Information: each read can be held open to simulate its multi-second run.
private actor ThunderboltReportStub {
    private var ports: [ThunderboltPort] = []
    private var holding = false
    private var pending: CheckedContinuation<Void, Never>?
    private(set) var reads = 0
    var waiting: Bool { pending != nil }

    func set(_ value: [ThunderboltPort]) { ports = value }
    func hold() { holding = true }
    func release() {
        holding = false
        pending?.resume()
        pending = nil
    }
    /// Like System Information, a read describes the hardware as it was when the read started.
    func read() async -> [ThunderboltPort] {
        reads += 1
        let snapshot = ports
        if holding { await withCheckedContinuation { pending = $0 } }
        return snapshot
    }
}

@MainActor final class PeripheralsModelTests: XCTestCase {
    private func port(_ receptacle: String, devices: [String] = []) -> ThunderboltPort {
        ThunderboltPort(id: receptacle, receptacle: receptacle,
                        speed: ThunderboltLinkSpeed(gigabitsPerSecond: 40, isMaximum: devices.isEmpty),
                        devices: devices.map { ThunderboltDevice(id: $0, name: $0, vendor: nil, speed: nil, depth: 0) })
    }

    private func eventually(_ predicate: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private func isolatedDefaults() -> UserDefaults {
        let name = "PeripheralsModelTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name) ?? .standard
    }

    /// A Thunderbolt SSD adds no USB device; the registry change alone must refresh the port cards.
    func testThunderboltOnlyPlugInRefreshesPorts() async {
        let report = ThunderboltReportStub()
        await report.set([port("1")])
        let (changes, continuation) = AsyncStream.makeStream(of: PeripheralsModel.HardwareChange.self, bufferingPolicy: .bufferingNewest(1))
        let model = PeripheralsModel(readUSB: { [] }, readThunderbolt: { await report.read() },
                                     hardwareChanges: { changes }, defaults: isolatedDefaults())
        let task = Task { await model.run() }
        defer { task.cancel(); continuation.finish() }
        let first = await eventually { model.ports.first?.isConnected == false }
        XCTAssertTrue(first)

        await report.set([port("1", devices: ["PRO-G40"])])
        continuation.yield(.devices)
        let plugged = await eventually { model.ports.first?.devices.map(\.name) == ["PRO-G40"] }
        XCTAssertTrue(plugged)

        await report.set([port("1")])
        continuation.yield(.devices)
        let unplugged = await eventually { model.ports.first?.isConnected == false }
        XCTAssertTrue(unplugged)
    }

    /// A plug-in that happens while System Information is still running must lead to another read.
    func testChangeDuringRunningReadIsNotDropped() async {
        let report = ThunderboltReportStub()
        await report.set([port("1")])
        await report.hold()
        let (changes, continuation) = AsyncStream.makeStream(of: PeripheralsModel.HardwareChange.self, bufferingPolicy: .bufferingNewest(1))
        let model = PeripheralsModel(readUSB: { [] }, readThunderbolt: { await report.read() },
                                     hardwareChanges: { changes }, defaults: isolatedDefaults())
        let task = Task { await model.run() }
        defer { task.cancel(); continuation.finish() }
        let holding = await eventually { await report.waiting }
        XCTAssertTrue(holding)

        await report.set([port("1", devices: ["Dock"])])
        continuation.yield(.devices)
        await report.release()

        let refreshed = await eventually { model.ports.first?.devices.map(\.name) == ["Dock"] }
        XCTAssertTrue(refreshed, "The read that was running started before the dock arrived; only a second read sees it")
        let reads = await report.reads
        XCTAssertEqual(reads, 2)
    }

    /// Yenile while a read runs, then a plug-in: the queued request runs once the first read ends.
    func testManualReloadDuringReadQueuesOneMoreRead() async {
        let report = ThunderboltReportStub()
        await report.hold()
        let model = PeripheralsModel(readUSB: { [] }, readThunderbolt: { await report.read() },
                                     hardwareChanges: { AsyncStream { $0.finish() } }, defaults: isolatedDefaults())
        let first = Task { await model.reload() }
        let holding = await eventually { await report.waiting }
        XCTAssertTrue(holding)
        await model.reload()
        await model.reload()
        await report.set([port("2", devices: ["SSD"])])
        await report.release()
        await first.value

        XCTAssertEqual(model.ports.map(\.receptacle), ["2"])
        XCTAssertFalse(model.refreshing)
        let reads = await report.reads
        XCTAssertEqual(reads, 2)
    }

    /// A disk appearing (a mounted image, a drive's media) changes no port; System Information must not rerun.
    func testDiskOnlyChangeDoesNotRereadThunderbolt() async {
        let report = ThunderboltReportStub()
        let (changes, continuation) = AsyncStream.makeStream(of: PeripheralsModel.HardwareChange.self, bufferingPolicy: .bufferingNewest(1))
        let model = PeripheralsModel(readUSB: { [] }, readThunderbolt: { await report.read() },
                                     hardwareChanges: { changes }, defaults: isolatedDefaults())
        let task = Task { await model.run() }
        defer { task.cancel(); continuation.finish() }
        let first = await eventually { model.thunderboltLoaded }
        XCTAssertTrue(first)

        continuation.yield(.disks)
        continuation.yield(.devices)
        let reread = await eventually { await report.reads == 2 }
        XCTAssertTrue(reread)
        continuation.yield(.disks)
        try? await Task.sleep(for: .milliseconds(100))
        let reads = await report.reads
        XCTAssertEqual(reads, 2)
    }

    /// Yenile and a hardware change can read USB at the same time; the older list must not land last.
    func testOlderUSBReadCannotOverwriteANewerOne() async {
        func usb(_ id: UInt64) -> USBDevice {
            USBDevice(id: id, parentID: nil, name: "Device \(id)", vendor: nil, vendorID: 0, productID: 0, linkSpeed: nil,
                      powerMilliamps: nil, deviceClass: 0, interfaceClasses: [])
        }
        let olderList = [usb(1)], newerList = [usb(2)]
        let firstRead = DispatchSemaphore(value: 0)
        let calls = Mutex(0)
        let model = PeripheralsModel(readUSB: {
            let call = calls.withLock { $0 += 1; return $0 }
            guard call == 1 else { return newerList }
            firstRead.wait()
            return olderList
        }, readThunderbolt: { [] }, hardwareChanges: { AsyncStream { $0.finish() } }, defaults: isolatedDefaults())
        let older = Task { await model.reload() }
        let started = await eventually { calls.withLock { $0 } == 1 }
        XCTAssertTrue(started)
        await model.reload()
        XCTAssertEqual(model.devices.map(\.id), [2])
        firstRead.signal()
        await older.value
        XCTAssertEqual(model.devices.map(\.id), [2])
    }

    func testSelectingADeviceInspectsItsCableAndUnpluggingClearsIt() async {
        func usb(_ id: UInt64) -> USBDevice {
            USBDevice(id: id, parentID: nil, name: "SSD", vendor: nil, vendorID: 0, productID: 0, linkSpeed: nil,
                      powerMilliamps: nil, deviceClass: 0, interfaceClasses: [8])
        }
        let nodes: [CableRegistryNode] = [.init(id: 7, name: "SSD", kind: .usb), .init(id: 8, parents: [7], name: "Media", kind: .media)]
        let inventory = CableInventory(nodes: nodes, connections: CableTopology.connections(in: nodes), endpoints: [
            .init(id: "disk", name: "Project", kind: .storage, registryIDs: [8], active: true)
        ])
        let attached = Mutex([usb(7)])
        let impact = CableImpactModel(read: { inventory }, scan: { connection, inventory, _, _ in
            CableImpactReport(connectionID: connection.id, capturedAt: .now,
                              affected: CableTopology.affected(connection: connection, inventory: inventory),
                              diskUsers: [:], sessions: [:], issues: [])
        }, stillPresent: { _ in true }, registry: { .init(nodes: nodes, complete: true) })
        let model = PeripheralsModel(readUSB: { attached.withLock { $0 } }, readThunderbolt: { [] },
                                     hardwareChanges: { AsyncStream { $0.finish() } }, impact: impact,
                                     defaults: isolatedDefaults())
        await model.reload()
        await model.select(.usbDevice(registryID: 7))
        XCTAssertEqual(impact.selectedID, "7")
        let reported = await eventually { impact.report?.affected.map(\.id) == ["disk"] }
        XCTAssertTrue(reported)

        attached.withLock { $0 = [] }
        await model.reload()
        XCTAssertNil(model.selection)
        XCTAssertNil(impact.target)
        XCTAssertNil(impact.report)
    }

    func testFailedReadShowsErrorAndRecovers() async {
        let failing = Mutex(true)
        let model = PeripheralsModel(readUSB: { [] }, readThunderbolt: {
            if failing.withLock({ $0 }) { throw NSError(domain: "Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"]) }
            return []
        }, hardwareChanges: { AsyncStream { $0.finish() } }, defaults: isolatedDefaults())
        await model.reload()
        XCTAssertEqual(model.error, "boom")
        XCTAssertTrue(model.thunderboltLoaded)
        failing.withLock { $0 = false }
        await model.reload()
        XCTAssertNil(model.error)
    }
}
