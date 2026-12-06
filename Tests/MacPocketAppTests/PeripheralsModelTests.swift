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
        let (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let model = PeripheralsModel(readUSB: { [] }, readThunderbolt: { await report.read() },
                                     hardwareChanges: { changes }, defaults: isolatedDefaults())
        let task = Task { await model.run() }
        defer { task.cancel(); continuation.finish() }
        let first = await eventually { model.ports.first?.isConnected == false }
        XCTAssertTrue(first)

        await report.set([port("1", devices: ["PRO-G40"])])
        continuation.yield()
        let plugged = await eventually { model.ports.first?.devices.map(\.name) == ["PRO-G40"] }
        XCTAssertTrue(plugged)

        await report.set([port("1")])
        continuation.yield()
        let unplugged = await eventually { model.ports.first?.isConnected == false }
        XCTAssertTrue(unplugged)
    }

    /// A plug-in that happens while System Information is still running must lead to another read.
    func testChangeDuringRunningReadIsNotDropped() async {
        let report = ThunderboltReportStub()
        await report.set([port("1")])
        await report.hold()
        let (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let model = PeripheralsModel(readUSB: { [] }, readThunderbolt: { await report.read() },
                                     hardwareChanges: { changes }, defaults: isolatedDefaults())
        let task = Task { await model.run() }
        defer { task.cancel(); continuation.finish() }
        let holding = await eventually { await report.waiting }
        XCTAssertTrue(holding)

        await report.set([port("1", devices: ["Dock"])])
        continuation.yield()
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
