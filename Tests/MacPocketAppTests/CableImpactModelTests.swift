import Synchronization
import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

private actor CableAuditInventory {
    var inventory: CableInventory
    var failing = false
    private(set) var reads = 0
    init(_ inventory: CableInventory) { self.inventory = inventory }
    func read() throws -> CableInventory {
        reads += 1
        if failing { throw NSError(domain: "Fixture", code: 1) }
        return inventory
    }
    func replace(_ value: CableInventory) { inventory = value }
    func fail() { failing = true }
    func recover() { failing = false }
}

private actor CableAuditGate {
    var pending: CheckedContinuation<Void, Never>?
    var released = false
    var waiting: Bool { pending != nil }
    func scan(_ connection: CableConnection, _ inventory: CableInventory, _ extra: Set<String>, _ manual: Set<String>) async throws -> CableImpactReport {
        let result = try await CableImpactScanner.scan(connection: connection, inventory: inventory, additionalConnections: extra, manualEndpoints: manual)
        if connection.id == "1" && !released { await withCheckedContinuation { pending = $0 } }
        return result
    }
    func release() { released = true; pending?.resume(); pending = nil }
}

private actor CableReadGate {
    private var pending: CheckedContinuation<Void, Never>?
    private var held = true
    var waiting: Bool { pending != nil }
    func read(_ inventory: CableInventory) async -> CableInventory {
        if held { await withCheckedContinuation { pending = $0 } }
        return inventory
    }
    func hold() { held = true }
    func release() { held = false; pending?.resume(); pending = nil }
}

@MainActor final class CableImpactModelTests: XCTestCase {
    private func fixture(replacement: Bool = false, reversed: Bool = false) -> CableInventory {
        let first: UInt64 = replacement ? 100 : 1
        var nodes: [CableRegistryNode] = [.init(id: first, name: "Dock A", kind: .usb), .init(id: 2, name: "Dock B", kind: .usb),
                                          .init(id: 11, parents: [first], name: "SSD", kind: .media)]
        if reversed { nodes.reverse() }
        return .init(nodes: nodes, connections: CableTopology.connections(in: nodes), endpoints: [
            .init(id: "disk", name: "SSD", kind: .storage, registryIDs: [11]),
            .init(id: "display", name: "Monitor", kind: .display)
        ])
    }
    private func eventually(_ predicate: () async -> Bool) async -> Bool {
        for _ in 0..<100 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
    func testLateResultCannotReplaceNewSelection() async {
        let inventory = fixture(), gate = CableAuditGate()
        addTeardownBlock { await gate.release() }
        let model = CableImpactModel(read: { inventory }, scan: { try await gate.scan($0, $1, $2, $3) }, stillPresent: { _ in true })
        await model.inspect(.usbDevice(registryID: 1))
        let waiting = await eventually { await gate.waiting }
        XCTAssertTrue(waiting)
        await model.inspect(.usbDevice(registryID: 2))
        let current = await eventually { model.report?.connectionID == "2" }
        XCTAssertTrue(current)
        await gate.release()
        await Task.yield()
        XCTAssertEqual(model.report?.connectionID, "2")
        XCTAssertFalse(model.scanning)
    }
    func testStopAndCancelRejectLateResults() async {
        for cancel in [false, true] {
            let inventory = fixture(), gate = CableAuditGate()
            let model = CableImpactModel(read: { inventory }, scan: { try await gate.scan($0, $1, $2, $3) }, stillPresent: { _ in true })
            await model.inspect(.usbDevice(registryID: 1))
            let waiting = await eventually { await gate.waiting }
            XCTAssertTrue(waiting)
            if cancel { model.cancel() } else { model.stop() }
            await gate.release()
            await Task.yield()
            XCTAssertNil(model.report)
            XCTAssertFalse(model.scanning)
            XCTAssertEqual(model.failure != nil, cancel)
        }
    }
    func testDisappearingDependencyInvalidatesWholeOldMap() async {
        let inventory = fixture()
        let model = CableImpactModel(read: { inventory }, stillPresent: { ids in !ids.contains(11) })
        await model.inspect(.usbDevice(registryID: 1))
        let finished = await eventually { !model.scanning }
        XCTAssertTrue(finished)
        XCTAssertNil(model.inventory)
        XCTAssertNil(model.report)
        XCTAssertNil(model.selectedID)
        XCTAssertNotNil(model.failure)
        XCTAssertTrue(model.affected.isEmpty)
    }
    func testFailureOnRefreshDoesNotLeaveLastInventoryLookingCurrent() async {
        let box = CableAuditInventory(fixture())
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true })
        await model.inspect(.usbDevice(registryID: 1))
        let completed = await eventually { model.report != nil }
        XCTAssertTrue(completed)
        await box.fail()
        await model.refresh()
        XCTAssertNil(model.inventory)
        XCTAssertNil(model.report)
        XCTAssertNotNil(model.failure)
    }
    /// A read that fails because hardware changed during it must not end the watching.
    func testWatchingRecoversAfterFailedRead() async {
        let box = CableAuditInventory(fixture())
        let hardware = Mutex(fixture().nodes)
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true },
                                     registry: { .init(nodes: hardware.withLock { $0 }, complete: true) })
        await box.fail()
        await model.inspect(.usbDevice(registryID: 1))
        XCTAssertNil(model.inventory)
        XCTAssertNotNil(model.failure)

        await box.recover()
        await model.refreshIfHardwareChanged()
        XCTAssertNotNil(model.inventory)
        XCTAssertNil(model.failure)
        XCTAssertEqual(model.selectedID, "1")
    }
    func testFailedReadIsRetriedOnceThenOnlyAfterHardwareChanges() async {
        let box = CableAuditInventory(fixture())
        let hardware = Mutex(fixture().nodes)
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true },
                                     registry: { .init(nodes: hardware.withLock { $0 }, complete: true) })
        await box.fail()
        await model.inspect(.usbDevice(registryID: 1))
        await model.refreshIfHardwareChanged()
        await model.refreshIfHardwareChanged()
        let afterRetry = await box.reads
        XCTAssertEqual(afterRetry, 2, "One retry, then no reads while nothing changes")

        hardware.withLock { $0 = fixture(replacement: true).nodes }
        await model.refreshIfHardwareChanged()
        let afterChange = await box.reads
        XCTAssertEqual(afterChange, 3)
    }
    func testUnchangedHardwareDoesNotReread() async {
        let box = CableAuditInventory(fixture())
        let nodes = fixture().nodes + [.init(id: 50, name: "IOResources")]
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true },
                                     registry: { .init(nodes: nodes, complete: true) })
        await model.inspect(.usbDevice(registryID: 1))
        await model.refreshIfHardwareChanged()
        let reads = await box.reads
        XCTAssertEqual(reads, 1, "Plain IOService entries are not a hardware change")
    }
    func testMappingNoticeClearsOnNextReadOrPairing() async {
        let box = CableAuditInventory(fixture())
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true })
        // Dock B keeps its registry entry when Dock A is replaced, so it stays selected throughout.
        await model.inspect(.usbDevice(registryID: 2))
        model.pairEndpoint("display", enabled: true)
        await box.replace(fixture(replacement: true))
        await model.refresh()
        XCTAssertNotNil(model.mappingNotice)
        await model.refresh()
        XCTAssertNil(model.mappingNotice, "A read that resets nothing clears the notice")

        model.pairEndpoint("display", enabled: true)
        await box.replace(fixture())
        await model.refresh()
        XCTAssertEqual(model.selectedID, "2")
        XCTAssertNotNil(model.mappingNotice)
        model.pairEndpoint("display", enabled: true)
        XCTAssertNil(model.mappingNotice, "Pairing again dismisses it")
    }
    func testNothingIsReadUntilSomethingIsInspected() async {
        let box = CableAuditInventory(fixture())
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true },
                                     registry: { .init(nodes: [], complete: true) })
        await model.refreshIfHardwareChanged()
        let before = await box.reads
        XCTAssertEqual(before, 0, "Opening the page alone runs no disk or process scan")
        XCTAssertNil(model.selectedID)

        await model.inspect(.usbDevice(registryID: 1))
        let after = await box.reads
        XCTAssertEqual(after, 1)
        XCTAssertEqual(model.selectedID, "1")
        let scanned = await eventually { model.report?.connectionID == "1" }
        XCTAssertTrue(scanned)
    }
    func testBuiltInDeviceHasNoConnectionAndIsNotReread() async {
        let box = CableAuditInventory(fixture())
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true })
        await model.inspect(.usbDevice(registryID: 1))
        await model.inspect(.usbDevice(registryID: 11))   // known to the registry, but not a removable connection
        XCTAssertNil(model.selectedID)
        XCTAssertNil(model.report)
        XCTAssertFalse(model.scanning)
        XCTAssertEqual(model.unresolvedTarget, .builtIn)
        let reads = await box.reads
        XCTAssertEqual(reads, 1)

        await model.inspect(.usbDevice(registryID: 77))   // plugged in after the last read
        let reread = await box.reads
        XCTAssertEqual(reread, 2)
        // Still unknown after a fresh read: it must not be described as part of the Mac.
        XCTAssertEqual(model.unresolvedTarget, .notFound)
        await model.inspect(nil)
        XCTAssertNil(model.target)
        XCTAssertNil(model.selectedID)
    }
    /// System Information names a Thunderbolt device by switch UID; the selection must survive a reconnect,
    /// which gives the switch a new registry entry.
    func testThunderboltTargetFollowsItsSwitchAcrossReconnects() async {
        func inventory(switchEntry: UInt64) -> CableInventory {
            let nodes: [CableRegistryNode] = [
                .init(id: switchEntry, name: "PRO-G40", kind: .thunderbolt, thunderboltUID: 0x036AC47D4D40D800),
                .init(id: 2, name: "iPad", kind: .usb)
            ]
            return .init(nodes: nodes, connections: CableTopology.connections(in: nodes), endpoints: [])
        }
        let box = CableAuditInventory(inventory(switchEntry: 500))
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true })
        await model.inspect(.thunderboltDevice(uid: 0x036AC47D4D40D800))
        XCTAssertEqual(model.selection?.name, "PRO-G40")
        await box.replace(inventory(switchEntry: 900))
        await model.refresh()
        XCTAssertEqual(model.selection?.roots, [900])
    }
    /// Picking another device while Yenile re-reads must not strand the inspector in its loading state.
    func testSelectingDuringARereadLetsTheReadFinish() async {
        let inventory = fixture(), gate = CableReadGate()
        addTeardownBlock { await gate.release() }
        let model = CableImpactModel(read: { await gate.read(inventory) }, stillPresent: { _ in true })
        await gate.release()
        await model.inspect(.usbDevice(registryID: 1))
        await gate.hold()
        let rereading = Task { await model.refresh() }
        let waiting = await eventually { await gate.waiting }
        XCTAssertTrue(waiting)
        await model.inspect(.usbDevice(registryID: 2))
        // Until the read resolves the new target, the previous device's answer must not stand in for it.
        XCTAssertNil(model.selection)
        XCTAssertNil(model.report)
        await gate.release()
        await rereading.value
        XCTAssertFalse(model.loading)
        XCTAssertEqual(model.selectedID, "2")
        let scanned = await eventually { model.report?.connectionID == "2" }
        XCTAssertTrue(scanned)
    }
    func testManualPairsRemainExplicitAndAreClearedOnHardwareReplacement() async {
        let box = CableAuditInventory(fixture())
        let model = CableImpactModel(read: { try await box.read() }, stillPresent: { _ in true })
        await model.inspect(.usbDevice(registryID: 1))
        model.pairEndpoint("display", enabled: true)
        let paired = await eventually { model.report?.affected.contains { $0.id == "display" && $0.evidence == .manual } == true }
        XCTAssertTrue(paired)
        await box.replace(fixture(reversed: true))
        await model.refresh()
        XCTAssertTrue(model.manualEndpoints["1"]?.contains("display") == true, "Registry iteration order is not a hardware change")
        await box.replace(fixture(replacement: true))
        await model.refresh()
        XCTAssertTrue(model.manualEndpoints.isEmpty)
        XCTAssertNotNil(model.mappingNotice)
        XCTAssertFalse(model.affected.contains { $0.id == "display" })
    }
    func testPeerConnectionAndEmptyInventoryNeverInventAnEffect() async {
        let inventory = fixture()
        let model = CableImpactModel(read: { inventory }, stillPresent: { _ in true })
        await model.inspect(.usbDevice(registryID: 2))
        model.pairConnection("1", enabled: true)
        XCTAssertEqual(model.affected.first?.evidence, .manual)
        model.pairConnection("1", enabled: false)
        XCTAssertTrue(model.affected.isEmpty)
        let empty = CableImpactModel(read: { .init(nodes: [], connections: [], endpoints: []) })
        await empty.refresh()
        XCTAssertTrue(empty.loaded)
        XCTAssertNil(empty.selection)
        XCTAssertNil(empty.report)
        XCTAssertFalse(empty.scanning)
        model.stop()
    }
}
