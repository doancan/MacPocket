import XCTest
import MacPocketCore
@testable import MacPocketApp

private actor DiskListFixture {
    private(set) var reads = 0
    var drives: [EjectDrive] = []
    private var blocked = false
    private var continuation: CheckedContinuation<Void, Never>?
    func set(_ drives: [EjectDrive]) { self.drives = drives }
    func block() { blocked = true }
    func unblock() { blocked = false; continuation?.resume(); continuation = nil }
    func load() async -> [EjectDrive] {
        reads += 1
        let snapshot = drives
        if blocked { await withCheckedContinuation { continuation = $0 } }
        return snapshot
    }
}

@MainActor private final class DiskEventsFixture {
    var callbacks: [UUID: @MainActor () -> Void] = [:]
    private(set) var stops = 0
    func observe(_ receive: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)? {
        let id = UUID()
        callbacks[id] = receive
        receive()
        return { self.callbacks[id] = nil; self.stops += 1 }
    }
    func fire() { for callback in callbacks.values { callback() } }
}

@MainActor final class USBEjectObservationTests: XCTestCase {
    private func fixture() -> (USBEjectModel, DiskListFixture, DiskEventsFixture) {
        let reader = DiskListFixture(), events = DiskEventsFixture()
        return (USBEjectModel(loadDrives: { await reader.load() }, observeChanges: events.observe), reader, events)
    }
    private func wait(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<800 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }
    private func drive(identity: String) -> EjectDrive {
        EjectDrive(id: "disk99", identity: identity, name: "Fixture", connection: "USB", capacity: 1000, volumes: [])
    }

    func testUnchangedDiskListDoesNotPollAndCancellationRemovesObserver() async {
        let (model, reader, events) = fixture()
        let task = Task { await model.run() }
        let loaded = await wait { model.loaded }
        XCTAssertTrue(loaded)
        try? await Task.sleep(for: .milliseconds(3200))
        let reads = await reader.reads
        XCTAssertEqual(reads, 1)
        task.cancel()
        await task.value
        XCTAssertEqual(events.stops, 1)
        XCTAssertTrue(events.callbacks.isEmpty)
    }

    func testEventBurstDuringReadKeepsOneFollowupWithLatestDiskIdentity() async {
        let (model, reader, events) = fixture()
        await reader.set([drive(identity: "old")])
        await reader.block()
        let task = Task { await model.run() }
        let started = await wait { await reader.reads == 1 }
        XCTAssertTrue(started)
        await reader.set([drive(identity: "new")])
        for _ in 0..<100 { events.fire() }
        await reader.unblock()
        let updated = await wait { model.drives.first?.identity == "new" }
        XCTAssertTrue(updated)
        let reads = await reader.reads
        XCTAssertEqual(reads, 2)
        task.cancel()
        await task.value
    }

    func testReusedBSDIDClearsSelectionButUnchangedIdentityKeepsIt() async {
        let (model, reader, events) = fixture()
        await reader.set([drive(identity: "old")])
        let task = Task { await model.run() }
        let initial = await wait { model.loaded }
        XCTAssertTrue(initial)
        model.selection = ["disk99"]
        model.expanded = ["disk99"]
        events.fire()
        let unchanged = await wait { await reader.reads == 2 }
        XCTAssertTrue(unchanged)
        XCTAssertEqual(model.selection, ["disk99"])
        await reader.set([drive(identity: "replacement")])
        events.fire()
        let replaced = await wait { model.drives.first?.identity == "replacement" }
        XCTAssertTrue(replaced)
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertTrue(model.expanded.isEmpty)
        task.cancel()
        await task.value
    }

    func testEventDuringManualRefreshIsNotLost() async {
        let (model, reader, events) = fixture()
        let task = Task { await model.run() }
        let initial = await wait { model.loaded }
        XCTAssertTrue(initial)
        await reader.block()
        let manual = Task { await model.refresh() }
        let started = await wait { await reader.reads == 2 }
        XCTAssertTrue(started)
        await reader.set([drive(identity: "new")])
        events.fire()
        // Let the stream consume the event while the manual read is still suspended.
        for _ in 0..<20 { await Task.yield() }
        await reader.unblock()
        await manual.value
        let updated = await wait { model.drives.first?.identity == "new" }
        XCTAssertTrue(updated)
        let reads = await reader.reads
        XCTAssertEqual(reads, 3)
        task.cancel()
        await task.value
    }

    func testRestartDuringCancelledReadReceivesPendingInitialRefresh() async {
        let (model, reader, events) = fixture()
        await reader.block()
        let old = Task { await model.run() }
        let started = await wait { await reader.reads == 1 }
        XCTAssertTrue(started)
        old.cancel()
        let replacement = Task { await model.run() }
        let subscribed = await wait { events.callbacks.count == 2 }
        XCTAssertTrue(subscribed)
        for _ in 0..<20 { await Task.yield() }
        await reader.set([drive(identity: "latest")])
        await reader.unblock()
        await old.value
        let updated = await wait { model.drives.first?.identity == "latest" }
        XCTAssertTrue(updated)
        replacement.cancel()
        await replacement.value
        XCTAssertEqual(events.stops, 2)
    }

    func testUnavailableObservationFallsBackToPeriodicDiscovery() async {
        let reader = DiskListFixture()
        let model = USBEjectModel(loadDrives: { await reader.load() }, observeChanges: { _ in nil })
        let task = Task { await model.run() }
        let refreshed = await wait { await reader.reads == 2 }
        XCTAssertTrue(refreshed)
        task.cancel()
        await task.value
    }
}

private final class EjectLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var identities: [String] { lock.withLock { stored } }
    func append(_ identity: String) { lock.withLock { stored.append(identity) } }
}

@MainActor final class USBEjectActionTests: XCTestCase {
    private func drive(_ id: String, identity: String) -> EjectDrive {
        EjectDrive(id: id, identity: identity, name: identity, connection: "USB", capacity: 1000, volumes: [])
    }

    private func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    /// The success line belongs to the eject that just happened, not to the card for good.
    func testTheEjectNoticeGoesAwayAfterAFewSeconds() async {
        let reader = DiskListFixture()
        await reader.set([drive("disk4", identity: "a")])
        let model = USBEjectModel(loadDrives: { await reader.load() }, observeChanges: { _ in nil },
                                  ejectDrive: { _ in }, noticeLifetime: .milliseconds(40))
        await model.refresh()
        await model.eject(["disk4"])
        XCTAssertNotNil(model.success, "the refresh that follows the eject keeps the notice")
        let cleared = await wait { model.success == nil }
        XCTAssertTrue(cleared)
    }

    /// "Tümünü Çıkar" ejects what its confirmation listed; a drive plugged in meanwhile (even one that reuses
    /// a BSD id) is not ejected without being shown.
    func testEjectAllActsOnTheDrivesTheConfirmationShowed() async {
        let reader = DiskListFixture()
        await reader.set([drive("disk4", identity: "a"), drive("disk5", identity: "b")])
        let ejected = EjectLog()
        let model = USBEjectModel(loadDrives: { await reader.load() }, observeChanges: { _ in nil },
                                  ejectDrive: { ejected.append($0.identity) })
        await model.refresh()
        let shown = model.drives
        await reader.set([drive("disk4", identity: "a"), drive("disk5", identity: "replacement"), drive("disk6", identity: "new")])
        await model.refresh()
        await model.eject(shown)
        XCTAssertEqual(ejected.identities, ["a"])
    }

    /// Regression: an enclosure that stays attached after a successful eject came back as a normal drive with an
    /// Eject button, which read as "the eject failed". It now stays marked as safe to unplug.
    func testAnEjectedDriveThatStaysAttachedIsShownAsEjectedUntilUnpluggedOrMountedAgain() async {
        let reader = DiskListFixture()
        let mounted = EjectDrive(id: "disk6", identity: "ssd", name: "SSD", connection: "USB", capacity: 1000,
                                 volumes: [EjectVolume(id: "disk7s1", name: "SSD", mountPath: "/Volumes/SSD")])
        let unmounted = EjectDrive(id: "disk6", identity: "ssd", name: "SSD", connection: "USB", capacity: 1000,
                                   volumes: [EjectVolume(id: "disk7s1", name: "SSD", mountPath: nil)])
        await reader.set([mounted])
        let model = USBEjectModel(loadDrives: { await reader.load() }, observeChanges: { _ in nil }, ejectDrive: { _ in
            await reader.set([unmounted])
        })
        await model.refresh()
        XCTAssertFalse(model.isEjected(mounted))
        await model.eject(["disk6"])
        XCTAssertTrue(model.isEjected(unmounted), "still attached after the eject: safe to unplug, not ejectable again")

        await reader.set([mounted])
        await model.refresh()
        XCTAssertFalse(model.isEjected(mounted), "mounting a volume again makes it a normal drive")

        await model.eject(["disk6"])
        await reader.set([])
        await model.refresh()
        await reader.set([unmounted])
        await model.refresh()
        XCTAssertFalse(model.isEjected(unmounted), "a replugged drive starts fresh")
    }
    // @unchecked Sendable: `users` is only written by the test between awaited model calls.
    private final class UsageFixture: @unchecked Sendable {
        var users: [DiskUser] = []
    }

    private func ejectFixture(failing error: USBEjectError, usage: UsageFixture) async -> (USBEjectModel, EjectDrive) {
        let reader = DiskListFixture()
        let drive = EjectDrive(id: "disk99", identity: "fixture", name: "Fixture", connection: "USB", capacity: 1000,
                               volumes: [EjectVolume(id: "disk99s1", name: "Fixture", mountPath: "/Volumes/Fixture")])
        await reader.set([drive])
        let model = USBEjectModel(loadDrives: { await reader.load() }, observeChanges: { _ in nil },
                                  ejectDrive: { _ in throw error },
                                  readUsage: { _ in DiskUsageReport(users: usage.users, limited: false) })
        await model.refresh()
        return (model, drive)
    }

    func testABusyRefusalWithNoAppInSightPointsAtSystemServices() async {
        let usage = UsageFixture()
        let (model, drive) = await ejectFixture(failing: .busy, usage: usage)
        await model.eject([drive.id])
        let failure = model.failures[drive.id] ?? ""
        XCTAssertTrue(failure.contains("Spotlight"), failure)
        XCTAssertFalse(model.isEjected(drive))
    }

    func testTheRefusalGoesOnceTheAppThatBlockedTheEjectQuits() async {
        let usage = UsageFixture()
        usage.users = [DiskUser(pid: 42, command: "Preview", files: ["/Volumes/Fixture/a.pdf"])]
        let (model, drive) = await ejectFixture(failing: .busy, usage: usage)
        await model.eject([drive.id])
        XCTAssertNotNil(model.failures[drive.id])
        XCTAssertEqual(model.usage[drive.id]?.users.map(\.pid), [42])
        usage.users = []
        await model.applicationQuit()
        XCTAssertNil(model.failures[drive.id])
        XCTAssertEqual(model.usage[drive.id]?.users.isEmpty, true)
    }
}
