import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

/// A Logitech mouse at the byte level: it answers HID++ requests from its own state and remembers its diverts, as the
/// hardware does. ReprogControls is at index 2, Thumbwheel at 3, WirelessDeviceStatus at 4.
private final class FakeMouse: @unchecked Sendable {
    // Used from the engine's queue and, between its steps, from the test.
    let controls: [(cid: UInt16, flags: UInt8)] = [(0x50, 0x01), (0x53, 0x31), (0xC3, 0x31), (0xC4, 0x31)]
    var diverted: Set<UInt16> = []
    var wheelDiverted = false
    /// Divert writes, in order: the control ID (0 for the thumb wheel) and the new state.
    var writes: [String] = []
    /// Requests left unanswered before the mouse starts to answer.
    var silentRequests = 0
    var kind: UInt8 = 3
    var opened = 0
    var closed = 0

    func answer(_ request: HIDPPMessage) -> HIDPPReply? {
        if silentRequests > 0 { silentRequests -= 1; return nil }
        let p = request.parameters
        func word(_ value: UInt16) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xFF)] }
        func cid() -> UInt16 { UInt16(p[0]) << 8 | UInt16(p[1]) }
        let answer: [UInt8]
        switch (request.featureIndex, request.function) {
        case (0, 0): answer = [cid() == 1 ? 1 : 0] // FeatureSet at index 1
        case (0, 1): answer = [4, 5, p[2]]
        case (1, 0): answer = [5]
        case (1, 1): answer = word([0x0001, 0x1B04, 0x2150, 0x1D4B, 0x0005][Int(p[0]) - 1]) + [0, 1]
        case (5, 0): answer = [0]
        case (5, 2): answer = [kind]
        case (2, 0): answer = [UInt8(controls.count)]
        case (2, 1): answer = word(controls[Int(p[0])].cid) + [0, 0, controls[Int(p[0])].flags, 0, 0, 0, 0]
        case (2, 2): answer = word(cid()) + [diverted.contains(cid()) ? 1 : 0]
        case (2, 3):
            let on = p[2] & 1 != 0
            if on { diverted.insert(cid()) } else { diverted.remove(cid()) }
            writes.append(String(format: "%02X", cid()) + (on ? "+" : "-"))
            answer = Array(p.prefix(5))
        case (3, 0): answer = [0, 20, 0, 120, 0, 0]
        case (3, 1): answer = [wheelDiverted ? 1 : 0, 0]
        case (3, 2):
            wheelDiverted = p[0] == 1
            writes.append(wheelDiverted ? "wheel+" : "wheel-")
            answer = [p[0], p[1]]
        default: return .error(.v2(6))
        }
        return .answer(answer + [UInt8](repeating: 0, count: 16 - answer.count))
    }
}

private final class FakeLink: LogitechLink, @unchecked Sendable {
    var slots: [UInt8: FakeMouse]
    let onClose: () -> Void
    init(slots: [UInt8: FakeMouse], onClose: @escaping () -> Void) { self.slots = slots; self.onClose = onClose }
    func exchange(_ request: HIDPPMessage, timeout: TimeInterval) -> HIDPPReply? { exchange(request, timeout: timeout, unless: { false }) }
    func exchange(_ request: HIDPPMessage, timeout: TimeInterval, unless stopped: () -> Bool) -> HIDPPReply? {
        guard !stopped() else { return nil }
        timeouts.append(timeout)
        whileWaiting?()
        if request.isShort, unansweredShortReports > 0 { unansweredShortReports -= 1; return nil }
        if shortOnlyReceiver, request.deviceIndex == 0xFF, !request.isShort { return nil }
        // A receiver answers for itself and for its empty slots with HID++ 1.0 errors.
        return slots[request.deviceIndex].map { $0.answer(request) } ?? .error(.v1(request.deviceIndex == 0xFF ? 1 : 8))
    }
    func cancelPending() { cancels += 1 }
    var timeouts: [TimeInterval] = []
    var cancels = 0
    var unansweredShortReports = 0
    var shortOnlyReceiver = false
    /// Runs inside every exchange, on the engine's queue.
    var whileWaiting: (() -> Void)?
    func close() { onClose() }
}

private final class FakeHardware: LogitechHardware, @unchecked Sendable {
    var accessGranted = true
    var mice: [UInt64: [UInt8: FakeMouse]] = [:]
    var transport = LogitechTransport.bluetooth
    private(set) var arrived: (@Sendable (LogitechHIDNode) -> Void)?
    private(set) var left: (@Sendable (UInt64) -> Void)?
    private(set) var received: [UInt64: @Sendable (HIDPPMessage) -> Void] = [:]
    var prepare: ((FakeLink) -> Void)?
    /// A receiver that leaves long reports to itself unanswered.
    var shortOnlyReceiver = false
    private(set) var links: [UInt64: FakeLink] = [:]
    private(set) var stops = 0

    func start(queue: DispatchQueue, arrived: @escaping @Sendable (LogitechHIDNode) -> Void, left: @escaping @Sendable (UInt64) -> Void) {
        self.arrived = arrived
        self.left = left
        for id in mice.keys.sorted() { arrived(node(id)) }
    }
    func stop() { stops += 1 }
    func node(_ id: UInt64) -> LogitechHIDNode { .init(id: id, productID: 0xB042, productName: "MX Master 4", transport: transport) }
    func open(_ node: LogitechHIDNode, received: @escaping @Sendable (HIDPPMessage) -> Void) -> (any LogitechLink)? {
        guard let slots = mice[node.id] else { return nil }
        for mouse in slots.values { mouse.opened += 1 }
        self.received[node.id] = received
        let link = FakeLink(slots: slots) { for mouse in slots.values { mouse.closed += 1 } }
        link.shortOnlyReceiver = shortOnlyReceiver
        prepare?(link)
        links[node.id] = link
        return link
    }
}

final class LogitechDeviceEngineTests: XCTestCase {
    private final class Recorder: @unchecked Sendable {
        var states: [LogitechDeviceEngine.State] = []
        var events: [LogitechDeviceEngine.Event] = []
        var delayed: [@Sendable () -> Void] = []
    }

    private let queue = DispatchQueue(label: "LogitechDeviceEngineTests")
    private let hardware = FakeHardware()
    private let recorder = Recorder()
    private lazy var ledger = LogitechDivertLedger(file: nil, bootSession: "boot")

    private func engine() -> LogitechDeviceEngine {
        LogitechDeviceEngine(hardware: hardware, ledger: ledger, queue: queue,
                             after: { [recorder] _, work in recorder.delayed.append(work) },
                             publish: { [recorder] in recorder.states.append($0) }, event: { [recorder] in recorder.events.append($0) })
    }

    /// Lets everything queued so far finish, events that hop twice included.
    private func settle() { for _ in 0..<3 { queue.sync {} } }

    /// Runs the work the engine postponed, as if its delay had passed.
    private func runDelayed() {
        queue.sync {
            let work = recorder.delayed
            recorder.delayed = []
            work.forEach { $0() }
        }
        settle()
    }

    private func send(_ bytes: [UInt8], from id: UInt64 = 1) {
        let length = bytes[0] == 0x10 ? 7 : 20
        hardware.received[id]?(HIDPPMessage(report: bytes + [UInt8](repeating: 0, count: length - bytes.count))!)
        settle()
    }

    private func only(_ controls: Set<UInt16>, wheel: Bool = false) -> LogitechDivertRequest {
        .only(.init(controls: controls, thumbWheel: wheel))
    }

    func testDiscoveryReadsTheMouseAndDivertsNothing() throws {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        settle()
        let device = try XCTUnwrap(recorder.states.last?.devices.first)
        XCTAssertEqual(device.profile.name, "MX Master 4")
        XCTAssertEqual(device.profile.assignableControls.map(\.cid), [0xC3, 0xC4])
        XCTAssertNotNil(device.profile.thumbWheel)
        XCTAssertEqual(recorder.states.last?.needsAccess, false)
        XCTAssertTrue(mouse.writes.isEmpty)
        engine.stop()
        settle()
        XCTAssertTrue(mouse.writes.isEmpty)
        XCTAssertEqual(mouse.closed, 1)
        XCTAssertEqual(recorder.states.last, .init())
    }

    func testOnlyWantedButtonsAreDivertedAndGivenBack() {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3, 0x1A0], wheel: true))
        settle()
        XCTAssertEqual(mouse.writes, ["C3+", "wheel+"], "a control this mouse lacks is not asked for")
        engine.setRequest(only([0xC3, 0x1A0], wheel: true))
        settle()
        XCTAssertEqual(mouse.writes.count, 2, "nothing changed")
        engine.setRequest(only([0xC4]))
        settle()
        XCTAssertEqual(mouse.diverted, [0xC4])
        XCTAssertFalse(mouse.wheelDiverted)
        engine.stop(wait: 5)
        XCTAssertEqual(mouse.diverted, [])
        XCTAssertEqual(mouse.closed, 1)
        XCTAssertEqual(hardware.stops, 1)
    }

    func testPressesAndTurnsAreReported() {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3], wheel: true))
        settle()
        send([0x11, 0xFF, 2, 0x00, 0x00, 0xC3])
        send([0x11, 0xFF, 2, 0x00, 0x00, 0xC3, 0x00, 0xC4]) // another program diverted the scroll mode button
        send([0x11, 0xFF, 2, 0x00])
        send([0x11, 0xFF, 2, 0x00, 0x00, 0xC3])
        XCTAssertEqual(recorder.events, [.pressed(0xC3), .pressed(0xC3)])
        recorder.events = []
        send([0x11, 0xFF, 3, 0x00, 0, 3, 0, 0, 1])
        send([0x11, 0xFF, 3, 0x00, 0, 3, 0, 0, 2])
        send([0x11, 0xFF, 3, 0x00, 0xFF, 0xFA, 0, 0, 2])
        XCTAssertEqual(recorder.events, [.thumbWheel(left: true), .thumbWheel(left: false)])
    }

    /// The device forgets its diverts when its link drops; it says so when it is back and gets them again.
    func testButtonsAreDivertedAgainAfterAReconnect() {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3], wheel: true))
        settle()
        mouse.diverted = []
        mouse.wheelDiverted = false
        send([0x11, 0xFF, 4, 0x00, 1, 1, 1])
        XCTAssertEqual(mouse.diverted, [], "the device gets a moment first")
        mouse.silentRequests = 1
        runDelayed()
        XCTAssertEqual(mouse.diverted, [], "still waking up")
        runDelayed()
        XCTAssertEqual(mouse.diverted, [0xC3])
        XCTAssertTrue(mouse.wheelDiverted)
    }

    func testADeviceThatComesBackIsReadAgain() {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3]))
        settle()
        queue.sync { hardware.left?(1) }
        XCTAssertEqual(recorder.states.last?.devices, [])
        XCTAssertEqual(mouse.closed, 1)
        mouse.diverted = []
        hardware.mice[2] = [0xFF: mouse]
        queue.sync { hardware.arrived?(hardware.node(2)) }
        XCTAssertEqual(mouse.diverted, [0xC3])
        XCTAssertEqual(recorder.states.last?.devices.count, 1)
    }

    func testASilentDeviceIsAskedAgainButNotForever() {
        let mouse = FakeMouse()
        mouse.silentRequests = 1
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        settle()
        XCTAssertEqual(recorder.states.last?.devices ?? [], [])
        runDelayed()
        XCTAssertEqual(recorder.states.last?.devices.count, 1)
        XCTAssertEqual(recorder.states.last?.unread, [])

        mouse.silentRequests = .max
        engine.setRequest(only([0xC3]))
        settle()
        for _ in 0..<10 { runDelayed() }
        XCTAssertTrue(recorder.delayed.isEmpty)
        XCTAssertEqual(mouse.writes, [])
    }

    /// A device that cannot be read is still listed, with the reason for the device information.
    func testADeviceThatNeverAnswersIsListedAsUnread() {
        let mouse = FakeMouse()
        mouse.silentRequests = .max
        hardware.mice = [1: [0xFF: mouse], 2: [:]]
        let engine = engine()
        engine.start()
        settle()
        XCTAssertEqual(recorder.states.last?.unread.map(\.id), [2], "the first is still being asked")
        for _ in 0..<5 { runDelayed() }
        XCTAssertEqual(recorder.states.last?.unread.map(\.id), [1, 2])
        XCTAssertEqual(recorder.states.last?.unread.first?.reason, "no answer to HID++ requests")
        XCTAssertEqual(recorder.states.last?.devices, [])
    }

    func testAReceiversDevicesAreFoundInTheirSlots() {
        let first = FakeMouse(), late = FakeMouse()
        hardware.transport = .usb
        hardware.mice = [1: [2: first]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3]))
        settle()
        XCTAssertEqual(recorder.states.last?.devices.map(\.profile.deviceIndex), [2])
        XCTAssertEqual(first.diverted, [0xC3])
        // A mouse that was asleep announces itself; its slot is read once it has settled.
        queue.sync { hardware.links[1]?.slots[3] = late }
        send([0x10, 3, 0x41, 0x10, 0x22, 0x42, 0xB0])
        XCTAssertEqual(recorder.delayed.count, 1)
        send([0x10, 3, 0x41, 0x10, 0x22, 0x42, 0xB0])
        XCTAssertEqual(recorder.delayed.count, 1, "asked once")
        runDelayed()
        XCTAssertEqual(recorder.states.last?.devices.map(\.profile.deviceIndex), [2, 3])
        XCTAssertEqual(late.diverted, [0xC3])
    }

    /// Whatever program diverted it: Options+, OpenLogi, a second MacPocket.
    func testAControlAnotherProgramHoldsIsLeftAlone() {
        let mouse = FakeMouse()
        mouse.diverted = [0xC3]
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3, 0xC4]))
        settle()
        XCTAssertEqual(recorder.states.last?.devices.first?.heldByOthers, .init(controls: [0xC3]))
        XCTAssertEqual(mouse.writes, ["C4+"])
        engine.stop(wait: 5)
        XCTAssertEqual(mouse.diverted, [0xC3])
    }

    /// Killed while it held diverts, MacPocket finds them in its own record, and only those are its to give back.
    func testAKilledMacPocketsDivertsAreReclaimed() {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let killed = engine()
        killed.start()
        killed.setRequest(only([0xC3], wheel: true))
        settle()
        XCTAssertEqual(mouse.diverted, [0xC3])
        mouse.diverted.insert(0xC4) // another program's
        let relaunched = engine()
        relaunched.start()
        settle()
        XCTAssertEqual(mouse.diverted, [0xC4])
        XCTAssertFalse(mouse.wheelDiverted)
        XCTAssertEqual(recorder.states.last?.devices.first?.heldByOthers, .init(controls: [0xC4]))
    }

    func testARecordFromBeforeARestartCountsForNothing() {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "record.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let old = LogitechDivertLedger(file: file, bootSession: "old")
        old.set(.init(controls: [0xC3]), for: "device")
        XCTAssertEqual(LogitechDivertLedger(file: file, bootSession: "old").diverts(for: "device"), .init(controls: [0xC3]))
        XCTAssertEqual(LogitechDivertLedger(file: file, bootSession: "new").diverts(for: "device"), .init())
        old.set(.init(), for: "device")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing is left once everything was given back")
        XCTAssertNotEqual(LogitechDivertLedger.currentBootSession() ?? "", "")
    }

    /// Without the boot's identifier a record could be from an earlier one, about other devices.
    func testWithoutABootIdentifierNothingIsWrittenOrTrusted() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "record.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let ledger = LogitechDivertLedger(file: file, bootSession: nil)
        ledger.set(.init(controls: [0xC3]), for: "device")
        XCTAssertEqual(ledger.diverts(for: "device"), .init(controls: [0xC3]), "still known while MacPocket runs")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        LogitechDivertLedger(file: file, bootSession: "").set(.init(controls: [0xC4]), for: "device")
        XCTAssertEqual(LogitechDivertLedger(file: file, bootSession: nil).diverts(for: "device"), .init())
    }

    /// Options+ gives its buttons back when it quits; they can be assigned here from then on.
    func testAButtonAnotherProgramGaveBackBecomesUsable() {
        let mouse = FakeMouse()
        mouse.diverted = [0xC3]
        mouse.wheelDiverted = true
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3], wheel: true))
        settle()
        XCTAssertEqual(mouse.writes, [])
        mouse.diverted = []
        mouse.wheelDiverted = false
        engine.refresh()
        settle()
        XCTAssertEqual(recorder.states.last?.devices.first?.heldByOthers, .init())
        XCTAssertEqual(mouse.diverted, [0xC3])
        XCTAssertTrue(mouse.wheelDiverted)
    }

    /// A Bluetooth keyboard's key presses come through the same connection, so it is closed once it was read.
    func testAKeyboardIsClosedAfterItWasRead() {
        let keyboard = FakeMouse()
        keyboard.kind = 0
        hardware.mice = [1: [0xFF: keyboard]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3], wheel: true))
        settle()
        XCTAssertEqual(recorder.states.last?.devices.first?.profile.kind, .keyboard, "still listed, for the device information")
        XCTAssertEqual(keyboard.closed, 1)
        engine.refresh()
        settle()
        XCTAssertEqual(keyboard.opened, 1, "and not opened again")
        XCTAssertEqual(keyboard.writes, [])
    }

    /// An answer that comes after MacPocket stopped waiting is no sign of a new device: only the device's own reports are.
    func testALateAnswerDoesNotStartAnotherRead() {
        let mouse = FakeMouse()
        hardware.transport = .usb
        hardware.mice = [1: [2: mouse]]
        let engine = engine()
        engine.start()
        settle()
        send([0x11, 3, 0x00, 0x1B, 4, 5, 0x5A])
        send([0x10, 3, 0x8F, 0x00, 0x1B, 0x08])
        send([0x10, 3, 0x41, 0x10, 0x62, 0x42, 0xB0]) // the link went down
        XCTAssertTrue(recorder.delayed.isEmpty)
    }

    func testAMouseThatStaysSilentAtFirstIsReadWhenItSpeaks() {
        let mouse = FakeMouse()
        mouse.silentRequests = .max
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        settle()
        for _ in 0..<6 { runDelayed() }
        XCTAssertEqual(recorder.states.last?.unread.count, 1)
        mouse.silentRequests = 0
        send([0x11, 0xFF, 4, 0x00, 1, 1, 1])
        runDelayed()
        XCTAssertEqual(recorder.states.last?.devices.count, 1)
        XCTAssertEqual(recorder.states.last?.unread, [])
    }

    func testADeviceThatOnlyAnnouncesItselfIsNotReadForever() {
        let mouse = FakeMouse()
        hardware.transport = .usb
        hardware.mice = [1: [2: mouse]]
        let engine = engine()
        engine.start()
        settle()
        var reads = 0
        for _ in 0..<30 {
            send([0x10, 3, 0x41, 0x10, 0x22, 0x42, 0xB0])
            reads += recorder.delayed.count
            runDelayed()
        }
        XCTAssertGreaterThan(reads, 0)
        XCTAssertLessThanOrEqual(reads, 5)
    }

    /// Another mouse may have been paired in the slot meanwhile; its features have other indexes.
    func testADeviceBackInItsSlotIsReadAgain() {
        let first = FakeMouse(), second = FakeMouse()
        second.kind = 0
        hardware.transport = .usb
        hardware.mice = [1: [2: first]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3]))
        settle()
        XCTAssertEqual(recorder.states.last?.devices.first?.profile.kind, .mouse)
        queue.sync { hardware.links[1]?.slots[2] = second }
        send([0x10, 2, 0x41, 0x10, 0x22, 0x61, 0x40])
        runDelayed()
        XCTAssertEqual(recorder.states.last?.devices.map(\.profile.kind), [.keyboard])
        XCTAssertEqual(second.writes, [])
    }

    /// Bluetooth devices may put 0 where 0xFF is expected.
    func testABluetoothReportWithDeviceIndexZeroCounts() {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3]))
        settle()
        send([0x11, 0x00, 2, 0x00, 0x00, 0xC3])
        XCTAssertEqual(recorder.events, [.pressed(0xC3)])
    }

    /// Quitting during a long read ends it, so the buttons of the devices read before it are given back in time.
    func testStoppingInterruptsAReadAndGivesTheButtonsBack() {
        let ready = FakeMouse(), slow = FakeMouse()
        hardware.mice = [1: [0xFF: ready]]
        let engine = engine()
        engine.start()
        engine.setRequest(only([0xC3]))
        settle()
        hardware.mice[2] = [0xFF: slow]
        let reading = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        var exchanges = 0
        hardware.prepare = { link in
            link.whileWaiting = {
                exchanges += 1
                if exchanges == 1 { reading.signal(); release.wait() }
            }
        }
        queue.async { [hardware] in hardware.arrived?(hardware.node(2)) }
        reading.wait()
        engine.stop()
        release.signal()
        settle()
        XCTAssertEqual(exchanges, 1, "no further question once MacPocket is quitting")
        XCTAssertEqual(hardware.links[2]?.cancels, 1)
        XCTAssertEqual(ready.diverted, [])
        XCTAssertEqual(slow.closed, 1)
    }

    /// Quitting while a silent device is asked about the buttons another program holds: one question at most is open.
    func testStoppingEndsTheQuestionsAboutHeldButtons() {
        let mouse = FakeMouse()
        mouse.diverted = [0xC3, 0xC4]
        mouse.wheelDiverted = true
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        settle()
        XCTAssertEqual(exchangesWhileStopping(engine, on: 1) { engine.refresh() }, 1)
        XCTAssertEqual(mouse.writes, [])
        XCTAssertEqual(mouse.closed, 1)
    }

    /// The same while two devices are being told about a new assignment: the second is not asked any more.
    func testStoppingEndsTheDivertingOfTheOtherDevices() {
        let first = FakeMouse(), second = FakeMouse()
        hardware.transport = .usb
        hardware.mice = [1: [1: first, 2: second]]
        let engine = engine()
        engine.start()
        settle()
        first.silentRequests = 1
        second.silentRequests = 1
        XCTAssertLessThanOrEqual(exchangesWhileStopping(engine, on: 1) { engine.setRequest(self.only([0xC3, 0xC4])) }, 3,
                                 "the open question, and giving back what that device may have taken")
        XCTAssertEqual(first.diverted.union(second.diverted), [])
    }

    /// Stops the engine while the first exchange `work` causes is still waiting; how many there were in the end.
    private func exchangesWhileStopping(_ engine: LogitechDeviceEngine, on id: UInt64, _ work: () -> Void) -> Int {
        let waiting = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        var exchanges = 0
        hardware.links[id]?.whileWaiting = {
            exchanges += 1
            if exchanges == 1 { waiting.signal(); release.wait() }
        }
        hardware.mice[id]?.values.forEach { $0.silentRequests = max($0.silentRequests, 1) }
        work()
        waiting.wait()
        engine.stop()
        release.signal()
        settle()
        return exchanges
    }

    /// Its refusal comes too late for the short question, and answers the long one.
    func testAReceiverThatAnswersLateIsStillAReceiver() {
        let mouse = FakeMouse()
        hardware.transport = .usb
        hardware.mice = [1: [2: mouse]]
        hardware.prepare = { $0.unansweredShortReports = 1 }
        let engine = engine()
        engine.start()
        settle()
        XCTAssertEqual(recorder.states.last?.devices.map(\.profile.deviceIndex), [2])
        XCTAssertEqual(mouse.closed, 0)
    }

    func testTheFirstQuestionMayTakeLongerToAnswer() throws {
        hardware.mice = [1: [0xFF: FakeMouse()]]
        let engine = engine()
        engine.start()
        settle()
        let timeouts = try XCTUnwrap(hardware.links[1]?.timeouts)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(timeouts.first), 4, "a sleeping mouse needs a moment to wake")
    }

    func testAReceiverIsAskedWithAShortReport() throws {
        hardware.transport = .usb
        hardware.mice = [1: [2: FakeMouse()]]
        hardware.shortOnlyReceiver = true
        let engine = engine()
        engine.start()
        settle()
        XCTAssertEqual(recorder.states.last?.devices.count, 1)
    }

    /// The buttons go back during secure input, or the thumb wheel would neither scroll nor act.
    @MainActor func testSecureInputGivesTheButtonsBack() async {
        final class Flag { var on = false }
        let secure = Flag()
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let defaults = temporaryDefaults()
        let service = MouseButtonService(defaults: defaults, usesHardware: false, executor: RecordingInputActions(defaults: defaults),
                                         logitechHardware: hardware, secureInput: { secure.on })
        service.start()
        defer { service.stopForModule(quitting: true) }
        for key in ["100", "101"] { service.settings.bindings[key] = .init(.copy) }
        service.settings.enabled = true
        await wait { mouse.wheelDiverted }
        secure.on = true
        service.refreshPermission() // what the check that runs every second calls
        await wait { !mouse.wheelDiverted }
        secure.on = false
        service.refreshPermission()
        await wait { mouse.wheelDiverted }
    }

    func testALeftoverDivertOfUnknownOriginIsLeftAlone() {
        let mouse = FakeMouse()
        mouse.diverted = [0xC3]
        mouse.wheelDiverted = true
        hardware.mice = [1: [0xFF: mouse]]
        let engine = engine()
        engine.start()
        settle()
        XCTAssertEqual(mouse.diverted, [0xC3])
        XCTAssertTrue(mouse.wheelDiverted)
        XCTAssertEqual(mouse.writes, [])
    }

    func testWithoutInputMonitoringNothingIsOpenedUntilItIsAllowed() {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        hardware.accessGranted = false
        let engine = engine()
        engine.start()
        settle()
        XCTAssertEqual(recorder.states.last, .init(devices: [], needsAccess: true))
        XCTAssertEqual(mouse.opened, 0)
        hardware.accessGranted = true
        engine.refresh()
        settle()
        XCTAssertEqual(recorder.states.last?.needsAccess, false)
        XCTAssertEqual(recorder.states.last?.devices.count, 1)
    }

    // MARK: - Service

    /// From an assignment to the press, through the service: the button is diverted only while the assignment can run.
    @MainActor func testAnAssignedButtonActsAndIsReleasedWithTheModule() async throws {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let defaults = temporaryDefaults()
        let actions = RecordingInputActions(defaults: defaults)
        let service = MouseButtonService(defaults: defaults, usesHardware: false, executor: actions, logitechHardware: hardware)
        service.start()
        XCTAssertFalse(service.logitech.isActive, "nothing needs the devices")
        let gesture = try XCTUnwrap(MouseButtonInput(logitechControl: 0xC3))
        service.settings.set(.init(.copy), for: gesture, application: nil)
        XCTAssertFalse(service.logitech.isActive, "assignments are switched off")
        service.settings.enabled = true
        XCTAssertTrue(service.logitech.isActive)
        await wait { mouse.diverted == [0xC3] }
        hardware.received[1]?(HIDPPMessage(deviceIndex: 0xFF, featureIndex: 2, function: 0, softwareID: 0, parameters: [0, 0xC3, 0, 0, 0, 0, 0, 0]))
        await wait { !actions.performed.isEmpty }
        XCTAssertEqual(actions.performed.map(\.action), [.copy])
        let started = ContinuousClock.now
        service.stopForModule(quitting: true)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1), "nothing waits for the main thread, which is waiting here")
        XCTAssertEqual(mouse.diverted, [])
        XCTAssertEqual(mouse.closed, 1)
    }

    @MainActor func testDetectingAButtonReportsALogitechControl() async throws {
        let mouse = FakeMouse()
        hardware.mice = [1: [0xFF: mouse]]
        let actions = RecordingInputActions(defaults: temporaryDefaults())
        let service = MouseButtonService(defaults: temporaryDefaults(), usesHardware: false, executor: actions, logitechHardware: hardware)
        service.start()
        defer { service.stopForModule(quitting: true) }
        service.pageVisible = true
        await wait { !service.logitech.inputs.isEmpty }
        XCTAssertEqual(service.logitech.inputs.compactMap(\.logitechControl), [0xC3, 0xC4])
        service.beginCapture()
        await wait { mouse.diverted == [0xC3, 0xC4] && mouse.wheelDiverted }
        hardware.received[1]?(HIDPPMessage(deviceIndex: 0xFF, featureIndex: 2, function: 0, softwareID: 0, parameters: [0, 0xC4, 0, 0, 0, 0, 0, 0]))
        await wait { !service.capturing }
        XCTAssertEqual(service.detected?.logitechControl, 0xC4)
        XCTAssertTrue(actions.performed.isEmpty)
        await wait { mouse.diverted.isEmpty && !mouse.wheelDiverted }
    }

    /// Waits for work that hops between the engine's queue and the main actor.
    @MainActor private func wait(until condition: () -> Bool, line: UInt = #line) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("timed out", line: line) }
            await Task.yield()
        }
    }
}

final class LogitechDivertRequestTests: XCTestCase {
    private func snapshot(_ bindings: [String: MouseButtonAction], profile: [String: MouseButtonAction] = [:]) -> MouseButtonTapHandler.Snapshot {
        var settings = MouseButtonSettings()
        settings.enabled = true
        settings.bindings = bindings.mapValues { .init($0) }
        settings.profiles = ["app": profile.mapValues { .init($0) }]
        return .init(settings: settings, frontmost: "app", accepting: true, honoursSecureInput: false, availableActions: [.copy, .paste])
    }
    private let gesture = "65731"

    func testOnlyControlsWithAnActionInTheAppInFrontAreWanted() {
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot([gesture: .copy, "3": .copy]), secureInput: false), .only(.init(controls: [0xC3])))
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot([gesture: .copy], profile: [gesture: .native]), secureInput: false), .only(.init()))
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot([:], profile: [gesture: .paste]), secureInput: false), .only(.init(controls: [0xC3])))
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot([gesture: .shelf]), secureInput: false), .only(.init()), "a module that is off")
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot([gesture: .copy]), secureInput: true), .only(.init()))
        var off = snapshot([gesture: .copy])
        off.accepting = false
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: off, secureInput: false), .only(.init()))
        off.capturing = true
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: off, secureInput: false), .everything)
    }

    /// A diverted wheel scrolls no more, so with one direction assigned it stays an ordinary wheel.
    func testTheThumbWheelIsWantedOnlyWithBothDirections() {
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot(["100": .copy]), secureInput: false), .only(.init()))
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot(["100": .copy, "101": .paste]), secureInput: false), .only(.init(thumbWheel: true)))
        XCTAssertEqual(MouseButtonTapHandler.logitechRequest(for: snapshot(["100": .copy, "101": .paste], profile: ["101": .native]), secureInput: false), .only(.init()))
    }

    func testDevicesAreNeededOnlyForLogitechAssignments() {
        XCTAssertFalse(snapshot(["3": .copy, "100": .copy]).settings.usesLogitechControls)
        XCTAssertTrue(snapshot([gesture: .copy]).settings.usesLogitechControls)
        XCTAssertFalse(snapshot([gesture: .native]).settings.usesLogitechControls)
        XCTAssertTrue(snapshot([:], profile: ["100": .copy, "101": .copy]).settings.usesLogitechControls)
    }
}

/// Waiting for an answer, without a device.
final class HIDPPExchangeTests: XCTestCase {
    private let ping = HIDPPMessage(deviceIndex: 0xFF, featureIndex: 0, function: 1, softwareID: 0xB, parameters: [0, 0, 0x5A])
    private var answer: HIDPPMessage { HIDPPMessage(deviceIndex: 0xFF, featureIndex: 0, function: 1, softwareID: 0xB, parameters: [4, 5, 0x5A]) }

    func testAnAnswerEndsTheWait() {
        let exchange = HIDPPExchange()
        let reply = exchange.run(ping, timeout: 5, unless: { false }) { _ in exchange.accept(self.answer) }
        guard case .answer(let bytes) = reply else { return XCTFail("no answer") }
        XCTAssertEqual(Array(bytes.prefix(3)), [4, 5, 0x5A])
        XCTAssertFalse(exchange.accept(answer), "nobody waits any more")
    }

    /// Quitting can begin after the last look at it and before the request counts as in flight.
    func testAStopWhileARequestBeginsIsNotMissed() {
        let exchange = HIDPPExchange()
        let started = ContinuousClock.now
        XCTAssertNil(exchange.run(ping, timeout: 3, unless: { exchange.cancel(); return false }) { _ in true })
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1))
    }

    func testNothingIsSentOnceStoppedOrClosed() {
        let exchange = HIDPPExchange()
        var sent = 0
        XCTAssertNil(exchange.run(ping, timeout: 3, unless: { true }) { _ in sent += 1; return true })
        XCTAssertTrue(exchange.close())
        XCTAssertFalse(exchange.close())
        XCTAssertNil(exchange.run(ping, timeout: 3, unless: { false }) { _ in sent += 1; return true })
        XCTAssertEqual(sent, 0)
    }
}
