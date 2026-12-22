import AppKit
@preconcurrency import Carbon
import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher
import MacPocketTestSupport

@MainActor private final class RegistrationLease: SwitcherNativeKeyOwning {
    var isActive = true,isRunning = true,mayStop = true
    var stopped: () -> Void = {}
    func pulse() -> Bool { isActive && isRunning }
    func stop() -> Bool {
        stopped()
        if mayStop { isActive = false;isRunning = false }
        return mayStop
    }
    func stopInBackground() async -> Bool { stop() }
}

/// Holds each guardian start until the test opens it, and tells the test when a start is waiting.
@MainActor private final class AcquireGate {
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivalWaiter: (count: Int, continuation: CheckedContinuation<Void, Never>)?
    private var arrivals = 0
    func pass() async {
        await withCheckedContinuation { continuation in
            held.append(continuation)
            arrivals += 1
            if let waiter = arrivalWaiter, arrivals >= waiter.count {
                arrivalWaiter = nil
                waiter.continuation.resume()
            }
        }
    }
    func waitForArrivals(_ count: Int) async {
        guard arrivals < count else { return }
        await withCheckedContinuation { arrivalWaiter = (count, $0) }
    }
    func open() {
        let waiting = held
        held = []
        waiting.forEach { $0.resume() }
    }
}

@MainActor private final class RegistrationHarness {
    let defaults: UserDefaults
    var events: [String] = []
    var failIDs = Set<UInt32>()
    var failAcquire = false
    var gate: AcquireGate?
    var acquisitions = 0
    var handles: [EventHotKeyRef:UInt32] = [:]
    var leases: [RegistrationLease] = []
    var application: SwitcherForegroundApplication?
    var controller: WindowSwitcherHotkeyController!
    let appHost = RecordingSwitcherHost()
    init(defaults: UserDefaults) {
        self.defaults = defaults
        defaults.set(true,forKey: "switcher.globalEnabled")
        SwitcherShortcutStore.save([.init(keyCode: 48,modifiers: .command),.defaultOptionTab],defaults)
        let registration = SwitcherHotkeyRegistration(register: { [unowned self] _,_,id in
            events.append("register:\(id.id)")
            if failIDs.contains(id.id) { return (-9878,nil) }
            let ref = EventHotKeyRef(bitPattern: Int(id.id)+0x100)!
            handles[ref] = id.id
            return (noErr,ref)
        },unregister: { [unowned self] ref in
            events.append("unregister:\(handles.removeValue(forKey: ref) ?? 0)")
        },acquireNative: { [unowned self] in
            events.append("acquire")
            acquisitions += 1
            if let gate { await gate.pass() }
            if failAcquire { throw SwitcherNativeKeyError.unavailable }
            // The real lease refuses to start while an earlier guardian runs; a fake that allowed it would hide an overlap.
            if leases.contains(where: \.isRunning) { events.append("overlap");throw SwitcherNativeKeyError.unavailable }
            let lease = RegistrationLease()
            lease.stopped = { [weak self] in self?.events.append("restore") }
            leases.append(lease)
            return lease
        })
        controller = WindowSwitcherHotkeyController(model: WindowSwitcherModel(resumeFrozen: { _ in }, defaults: defaults), host: appHost.host,
            exceptionApplication: { [weak self] in self?.application },gestureSettings: defaults,
            registration: registration,shortcutSettings: defaults)
    }
    var ids: Set<UInt32> { Set(handles.values) }
    func start() { controller.beginRegistrationAudit() }
    func settle() async { await controller.nativeKeysSettledForAudit() }
    func useExceptionApplication(_ excluded: Bool) {
        application = .init(processID: 100,launchedAt: nil,bundleIdentifier: "com.example.Editor",applicationPath: "/Applications/Editor.app",name: "Editor")
        let exceptions: [SwitcherExceptionRule] = excluded ? [.init(target: .bundleIdentifier,value: "com.example.Editor",shortcuts: .alwaysDisable)] : []
        precondition(SwitcherExceptionStore.save(exceptions,defaults))
        controller.refreshRegistrationForAudit()
    }
    static let commandTab = SwitcherShortcut(keyCode: 48,modifiers: .command)
    func close() { controller.stopForModule() }
}

@MainActor final class SwitcherRegistrationTests: XCTestCase {
    func testOrdinaryShortcutNeedsNeitherNativeLeaseNorWatch() {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        SwitcherShortcutStore.save([.defaultOptionTab],h.defaults)
        h.start()
        XCTAssertEqual(h.ids,[1,2])
        XCTAssertEqual(h.acquisitions,0)
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyTimer"],0)
        XCTAssertEqual(h.appHost.shortcutReports.last, [SwitcherShortcutReport(index: 0, combo: KeyCombo(keyCode: 48, modifiers: .option), registered: true)],
                       "Settings › Kısayollar lists the registered shortcut")
        h.controller.stopForModule()
        XCTAssertTrue(h.controller.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
        XCTAssertEqual(h.appHost.shortcutReports.last, [], "stopping removes the switcher's shortcuts from the list")
    }

    func testEitherCarbonFailureRollsBackSuccessfulHalfAndNeverAcquiresNativeKeys() async {
        for failed: UInt32 in [1,2] {
            let h = RegistrationHarness(defaults: temporaryDefaults())
            defer { h.close() }
            h.failIDs = [failed]
            h.start()
            await h.settle()
            XCTAssertEqual(h.ids,[3,4])
            XCTAssertEqual(h.acquisitions,0)
            XCTAssertTrue(h.events.contains("unregister:\(failed == 1 ? 2 : 1)"))
            XCTAssertEqual(h.appHost.shortcutReports.last?.map(\.registered), [false, true], "the refused shortcut is listed as not working")
        }
    }

    func testBothCarbonRegistrationsPrecedeAcquireAndRestorePrecedesTheNextAcquire() async throws {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        XCTAssertEqual(Array(h.events.filter { !["register:3","register:4"].contains($0) }.prefix(3)),["register:1","register:2","acquire"],
                       "the guardian starts only after both ⌘Tab Carbon keys are registered")
        XCTAssertEqual(h.ids,[1,2,3,4])
        h.events = []
        XCTAssertTrue(h.controller.setRecording(true))
        XCTAssertFalse(h.controller.ownsNativeKeys(for: RegistrationHarness.commandTab), "⌘Tab stops being the switcher's as soon as the stop is asked for")
        XCTAssertTrue(h.ids.isEmpty)
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyTimer"],0)
        await h.settle()
        XCTAssertEqual(h.events.filter { $0 == "restore" }.count,1)
        XCTAssertTrue(h.controller.setRecording(false))
        await h.settle()
        XCTAssertEqual(h.acquisitions,2)
        XCTAssertEqual(h.events.filter { ["restore","acquire"].contains($0) },["restore","acquire"])
        h.events = []
        h.controller.stopForModule()
        XCTAssertFalse(h.events.contains("restore"),"turning the module off does not wait on the main actor")
        XCTAssertTrue(h.ids.isEmpty)
        await h.settle()
        XCTAssertEqual(h.events.filter { $0 == "restore" }.count,1)
        XCTAssertTrue(h.controller.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testAnotherRecorderTakesTheKeysAwayWithoutLockingTheSettings() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        XCTAssertEqual(h.ids,[1,2,3,4])
        let reportsBefore = h.appHost.shortcutReports.count
        h.controller.setSuspendedForShortcutRecording(true)
        XCTAssertTrue(h.ids.isEmpty, "the recorder elsewhere sees ⌘Tab and ⌥Tab")
        XCTAssertFalse(h.controller.recordingShortcut, "the switcher's own settings stay usable")
        XCTAssertFalse(h.controller.ownsNativeKeys(for: RegistrationHarness.commandTab))
        await h.settle()
        h.controller.setSuspendedForShortcutRecording(false)
        await h.settle()
        XCTAssertEqual(h.ids,[1,2,3,4])
        XCTAssertGreaterThan(h.appHost.shortcutReports.count, reportsBefore)
        XCTAssertEqual(h.appHost.shortcutReports.last?.map(\.registered), [true, true])
    }

    func testQuitStopsTheGuardianBeforeReturning() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        h.start()
        await h.settle()
        h.events = []
        h.controller.stopForModule(quitting: true)
        XCTAssertEqual(h.events.first,"restore","⌘Tab is back with macOS before MacPocket exits")
        XCTAssertFalse(h.leases[0].isRunning)
        XCTAssertTrue(h.ids.isEmpty)
        XCTAssertTrue(h.controller.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testAcquisitionFailureRollsBackPairAndExplicitRetryCanRecover() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.failAcquire = true
        h.start()
        await h.settle()
        XCTAssertEqual(h.ids,[3,4])
        XCTAssertTrue(h.controller.canRetryNativeKeys)
        h.controller.refreshRegistrationForAudit()
        h.controller.checkNativeKeysForAudit()
        await h.settle()
        XCTAssertEqual(h.acquisitions,1)
        h.failAcquire = false
        h.controller.retryNativeKeys()
        await h.settle()
        XCTAssertEqual(h.ids,[1,2,3,4])
        XCTAssertEqual(h.acquisitions,2)
        XCTAssertFalse(h.controller.canRetryNativeKeys)
    }

    func testUnexpectedGuardianDeathIsRetakenAFewTimesThenWaitsForExplicitRetry() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        for retry in 1...SwitcherNativeKeyRecovery.maximumRetries {
            h.leases.last?.isActive = false
            h.leases.last?.isRunning = false
            h.controller.checkNativeKeysForAudit()
            await h.settle()
            XCTAssertEqual(h.acquisitions, 1 + retry, "a lost takeover is taken back by itself")
            XCTAssertEqual(h.ids, [1,2,3,4])
            XCTAssertFalse(h.controller.canRetryNativeKeys)
        }
        h.leases.last?.isActive = false
        h.leases.last?.isRunning = false
        h.controller.checkNativeKeysForAudit()
        await h.settle()
        XCTAssertEqual(h.ids, [3,4], "past the hourly limit ⌘Tab stays with macOS")
        XCTAssertTrue(h.controller.canRetryNativeKeys)
        XCTAssertEqual(h.appHost.notices.map(\.symbol), ["command"], "the person is told ⌘Tab went back to macOS")
        h.controller.checkNativeKeysForAudit()
        h.controller.refreshRegistrationForAudit()
        await h.settle()
        XCTAssertEqual(h.acquisitions, 1 + SwitcherNativeKeyRecovery.maximumRetries)
        h.controller.retryNativeKeys()
        await h.settle()
        XCTAssertEqual(h.acquisitions, 2 + SwitcherNativeKeyRecovery.maximumRetries)
        XCTAssertEqual(h.ids, [1,2,3,4])
    }

    func testEditingCommandProfileToOrdinaryRestoresAndStopsWatch() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        h.events = []
        h.controller.saveShortcuts([.defaultOptionTab])
        await h.settle()
        XCTAssertEqual(h.events.filter { $0 == "restore" }.count,1)
        XCTAssertEqual(h.ids,[1,2])
        XCTAssertEqual(h.acquisitions,1)
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyTimer"],0)
    }

    func testUnrestoredOldGuardianPreventsOverlappingOwnerAndCanRecover() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        h.leases[0].mayStop = false
        XCTAssertTrue(h.controller.setRecording(true))
        await h.settle()
        XCTAssertTrue(h.ids.isEmpty)
        XCTAssertTrue(h.controller.setRecording(false))
        await h.settle()
        XCTAssertEqual(h.acquisitions,1)
        XCTAssertEqual(h.ids,[3,4])
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyLease"],1,"the unconfirmed guardian is still tracked")
        h.leases[0].mayStop = true
        h.controller.retryNativeKeys()
        await h.settle()
        XCTAssertEqual(h.acquisitions,2)
        XCTAssertEqual(h.ids,[1,2,3,4])
        XCTAssertFalse(h.events.contains("overlap"))
    }

    func testGlobalDisableStopsWatchAndRestoresTheGuardian() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        h.events = []
        h.defaults.set(false,forKey: "switcher.globalEnabled")
        h.controller.refreshRegistrationForAudit()
        XCTAssertTrue(h.ids.isEmpty)
        await h.settle()
        XCTAssertEqual(h.events.filter { $0 == "restore" }.count,1)
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyTimer"],0)
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyLease"],0)
    }

    func testApplicationExceptionRestoresAndRemovingItResumesRegistration() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        h.events = []
        h.useExceptionApplication(true)
        XCTAssertTrue(h.ids.isEmpty)
        XCTAssertEqual(h.controller.suspendedForApplication,"Editor")
        await h.settle()
        XCTAssertEqual(h.events.filter { $0 == "restore" }.count,1)
        h.useExceptionApplication(false)
        await h.settle()
        XCTAssertEqual(h.acquisitions,2)
        XCTAssertEqual(h.ids,[1,2,3,4])
    }

    func testRegistrationReturnsWhileTheGuardianIsStillStarting() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        let gate = AcquireGate()
        h.gate = gate
        h.start()
        await gate.waitForArrivals(1)
        // The start is held at the gate, yet configure has returned and the main actor runs this line.
        XCTAssertTrue(h.leases.isEmpty)
        XCTAssertEqual(h.ids,[1,2,3,4],"the Carbon pairs do not wait for the guardian")
        XCTAssertFalse(h.controller.ownsNativeKeys(for: RegistrationHarness.commandTab))
        gate.open()
        await h.settle()
        XCTAssertTrue(h.controller.ownsNativeKeys(for: RegistrationHarness.commandTab))
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyLease"],1)
    }

    func testExceptionFlipStopsWithoutWaitingOnTheMainActor() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        h.start()
        await h.settle()
        h.events = []
        h.useExceptionApplication(true)
        XCTAssertFalse(h.events.contains("restore"),"the guardian stops on the queue, after configure returns")
        await h.settle()
        XCTAssertFalse(h.leases[0].isRunning)
    }

    func testRapidFlipsEndWithTheNewestStateAndStopTheLateGuardian() async throws {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        let gate = AcquireGate()
        h.gate = gate
        h.start()
        await gate.waitForArrivals(1)
        h.useExceptionApplication(true)
        h.useExceptionApplication(false)
        gate.open()
        await gate.waitForArrivals(2)
        XCTAssertEqual(h.leases.count,1)
        XCTAssertFalse(h.leases[0].isRunning,"the start that landed after the flips is stopped before the next one begins")
        gate.open()
        await h.settle()
        XCTAssertEqual(h.leases.count,2)
        XCTAssertEqual(h.leases.filter(\.isRunning).count,1,"exactly one guardian is alive")
        XCTAssertTrue(try XCTUnwrap(h.leases.last).isActive)
        XCTAssertEqual(h.events.filter { ["acquire","restore","overlap"].contains($0) },["acquire","restore","acquire"])
        XCTAssertEqual(h.ids,[1,2,3,4])
        XCTAssertTrue(h.controller.ownsNativeKeys(for: RegistrationHarness.commandTab))
        XCTAssertFalse(h.controller.canRetryNativeKeys)
    }

    func testRapidFlipsEndingSuspendedLeaveNoGuardian() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        let gate = AcquireGate()
        h.gate = gate
        h.start()
        await gate.waitForArrivals(1)
        h.useExceptionApplication(true)
        h.useExceptionApplication(false)
        h.useExceptionApplication(true)
        gate.open()
        await h.settle()
        XCTAssertEqual(h.acquisitions,1,"a start queued for a state that is gone again never runs")
        XCTAssertFalse(h.leases[0].isRunning)
        XCTAssertTrue(h.ids.isEmpty)
        XCTAssertEqual(h.controller.moduleDiagnosticResources["nativeKeyLease"],0)
        XCTAssertFalse(h.controller.canRetryNativeKeys)
    }

    func testModuleStopWhileTheGuardianIsStartingStopsItWhenItLands() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        let gate = AcquireGate()
        h.gate = gate
        h.start()
        await gate.waitForArrivals(1)
        h.close()
        gate.open()
        await h.settle()
        XCTAssertEqual(h.leases.count,1)
        XCTAssertFalse(h.leases[0].isRunning,"a start that lands after the module stopped is stopped at once")
        XCTAssertTrue(h.controller.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testFailedStartForAStateNoLongerWantedOffersNoRetry() async {
        let h = RegistrationHarness(defaults: temporaryDefaults())
        defer { h.close() }
        let gate = AcquireGate()
        h.gate = gate
        h.failAcquire = true
        h.start()
        await gate.waitForArrivals(1)
        h.useExceptionApplication(true)
        gate.open()
        await h.settle()
        XCTAssertFalse(h.controller.canRetryNativeKeys)
        XCTAssertEqual(h.controller.suspendedForApplication,"Editor")
    }
}
