import UserNotifications
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport
import MacPocketUI

private actor Machine {
    struct ReadFailed: Error {}

    var load = 1.0, cpu = 10.0
    var measures = true, fails = false
    private(set) var now = Date(timeIntervalSince1970: 1_000_000)
    /// Samples that account for the CPU, which run `ps`, and plain ones.
    private(set) var processSamples = 0
    private(set) var plainSamples = 0
    private var step: TimeInterval = 2
    private var baselineAt: Date?

    func set(load: Double, cpu: Double) { self.load = load; self.cpu = cpu }
    func measureNothing() { measures = false }
    func fail() { fails = true }

    func setStep(_ seconds: TimeInterval) { step = seconds }

    /// `step` passes between two reads.
    func system() throws -> SystemSnapshot {
        now += step
        return try JSONDecoder().decode(SystemSnapshot.self, from: Data("""
            {"capturedAt":\(now.timeIntervalSinceReferenceDate),"hardwareModel":"Fixture","logicalCPUCount":10,"physicalMemoryBytes":1024,\
            "freeMemoryBytes":768,"wiredMemoryBytes":100,"compressedMemoryBytes":0,\
            "cpuUserPercent":\(cpu),"cpuSystemPercent":0,"loadAverages":[\(load),1,1],"uptimeSeconds":100,"thermalState":"nominal","volumes":[],\
            "power":{"source":"AC","batteryPresent":false,"lowPowerMode":false}}
            """.utf8))
    }

    /// Like `ProcessMonitor.snapshot`: the next accounted sample starts over.
    func plain() -> ProcessSnapshot {
        plainSamples += 1
        baselineAt = nil
        return snapshot(measured: false)
    }

    /// Like `ProcessMonitor.snapshotAccountingForCPU`: it measures from the accounted sample before, unless that was a moment ago.
    func accounted() throws -> ProcessSnapshot {
        processSamples += 1
        if fails { throw ReadFailed() }
        if let baselineAt, now.timeIntervalSince(baselineAt) < SampleInterval.minimum { return snapshot(measured: false) }
        defer { baselineAt = now }
        return snapshot(measured: measures && baselineAt != nil)
    }

    private func snapshot(measured: Bool) -> ProcessSnapshot {
        let compiler = ProcessEntry(pid: 9, name: "tsc", user: "u", state: "running", cpuPercent: 420, cpuSampleAvailable: true, residentBytes: 1,
                                    memorySampleAvailable: true, threadCount: 1, parentPID: 1, command: "/usr/bin/tsc",
                                    identity: ProcessIdentity(pid: 9, startSeconds: 1, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501,
                                                              executablePath: "/usr/bin/tsc"), canTerminate: true)
        var snapshot = ProcessSnapshot(capturedAt: now, processes: [compiler], listedProcessCount: 1, unreadableProcessCount: 0)
        snapshot.unattributedCPUPercent = measured ? 2 : nil
        return snapshot
    }
}

/// Finding out who keeps the CPU busy runs `ps`: it happens only while the CPU is busy or an alert is due.
@MainActor final class CPUCauseSamplingTests: XCTestCase {
    private var sent: [UNNotificationRequest] = []

    private func fixture() throws -> (PocketModel, Machine) {
        let machine = Machine(), defaults = temporaryDefaults()
        defaults.set(true, forKey: ResourceAlertSettings.enabledKey(.sustainedCPU))
        defaults.set(2, forKey: ResourceAlertSettings.cpuMinutesKey)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket.CPUCauseSamplingTests." + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        sent = []
        let model = PocketModel(startMonitoring: false, readSystemSnapshot: { try await machine.system() },
                                readProcessSnapshot: { await machine.plain() },
                                readCPUUsersSnapshot: { try await machine.accounted() }, readSleepHolders: { [] },
                                historyStore: PowerHistoryStore(url: directory.appendingPathComponent("history.json")),
                                alerts: PocketAlertNotifier(defaults: defaults) { [weak self] in self?.sent += $0 })
        return (model, machine)
    }

    private func refresh(_ model: PocketModel, times: Int) async {
        for _ in 0..<times { await model.refresh() }
        XCTAssertNil(model.error)
    }

    /// Refreshes until the alert's condition is met: two minutes above the threshold.
    private func refreshUntilTheAlertIsDue(_ model: PocketModel, _ machine: Machine) async {
        await machine.set(load: 5, cpu: 95)
        await refresh(model, times: 61)
    }

    func testACalmCPUIsNeverSampled() async throws {
        let (model, machine) = try fixture()
        await refresh(model, times: 300)
        let samples = await machine.processSamples
        XCTAssertEqual(samples, 0, "ten minutes")
        XCTAssertNil(model.cpuCause)
        XCTAssertEqual(sent, [])
    }

    func testABusyCPUIsMeasuredOnceAMinuteForTheHealthText() async throws {
        let (model, machine) = try fixture()
        await machine.set(load: 12, cpu: 60)
        await refresh(model, times: 1)
        XCTAssertNil(model.cpuCause, "one sample measures nothing")
        await refresh(model, times: 1)
        XCTAssertEqual(model.cpuCause?.subject, "tsc")
        XCTAssertTrue(model.processes.isEmpty, "no list shows them")
        await refresh(model, times: 148)
        let samples = await machine.processSamples
        XCTAssertEqual(samples, 10, "five minutes, two samples a minute")
        XCTAssertEqual(model.cpuCause?.subject, "tsc", "the name stays between two measurements")
        await machine.set(load: 1, cpu: 10)
        await refresh(model, times: 60)
        let calm = await machine.processSamples
        XCTAssertEqual(calm, 10)
        XCTAssertNil(model.cpuCause, "an old name is dropped")
    }

    func testTheAlertNamesTheCauseOneRefreshLater() async throws {
        let (model, machine) = try fixture()
        await refreshUntilTheAlertIsDue(model, machine)
        let before = await machine.processSamples
        XCTAssertEqual(before, 1)
        XCTAssertEqual(sent, [])
        await refresh(model, times: 1)
        XCTAssertEqual(sent.map(\.identifier), ["MacPocket.alert.sustainedCPU"])
        XCTAssertTrue(sent.first?.content.body.contains("tsc (\(pocketPercent(42)))") == true, sent.first?.content.body ?? "")
        await refresh(model, times: 300)
        let after = await machine.processSamples
        XCTAssertEqual(after, 2, "once per alert, not on every refresh")
        XCTAssertEqual(sent.count, 1)
    }

    /// The Memory and Disk lists take plain samples on every refresh.
    func testAnotherListDoesNotHideTheCause() async throws {
        let (model, machine) = try fixture()
        model.menuBarProcessesWanted = true
        await refreshUntilTheAlertIsDue(model, machine)
        await refresh(model, times: 1)
        XCTAssertTrue(sent.first?.content.body.contains("tsc") == true, sent.first?.content.body ?? "nothing was sent")
        XCTAssertNil(model.unattributedCPUPercent, "that list does not show it")
        let accounted = await machine.processSamples, plain = await machine.plainSamples
        XCTAssertEqual(accounted, 2)
        XCTAssertEqual(accounted + plain, 62, "one sample a refresh, of either kind")
    }

    func testAnotherListDoesNotHideTheCauseFromTheHealthText() async throws {
        let (model, machine) = try fixture()
        model.menuBarProcessesWanted = true
        await machine.set(load: 12, cpu: 60)
        await refresh(model, times: 150)
        XCTAssertEqual(model.cpuCause?.subject, "tsc")
        let accounted = await machine.processSamples
        XCTAssertEqual(accounted, 10, "still two a minute")
    }

    /// Opening a popover or ending a process refreshes at once.
    func testARefreshRightAfterTheFirstSampleDoesNotLoseTheCause() async throws {
        let (model, machine) = try fixture()
        await refreshUntilTheAlertIsDue(model, machine)
        await machine.setStep(0.1)
        await refresh(model, times: 3)
        XCTAssertEqual(sent, [], "nothing was measured yet")
        await machine.setStep(2)
        await refresh(model, times: 1)
        XCTAssertEqual(sent.count, 1)
        XCTAssertTrue(sent.first?.content.body.contains("tsc") == true, sent.first?.content.body ?? "")
    }

    func testTheAlertNamesNobodyWhenNothingWasMeasured() async throws {
        let (model, machine) = try fixture()
        await machine.measureNothing()
        await refreshUntilTheAlertIsDue(model, machine)
        await refresh(model, times: 1)
        XCTAssertEqual(sent.count, 1)
        XCTAssertFalse(sent.first?.content.body.contains("tsc") ?? true)
    }

    func testAFailedSampleDoesNotHoldTheAlertBack() async throws {
        let (model, machine) = try fixture()
        await machine.fail()
        await refreshUntilTheAlertIsDue(model, machine)
        XCTAssertEqual(sent.count, 1)
        XCTAssertNil(model.error)
    }

    func testPausingSendsTheWaitingAlert() async throws {
        let (model, machine) = try fixture()
        await refreshUntilTheAlertIsDue(model, machine)
        model.paused = true
        XCTAssertEqual(sent.count, 1)
    }

    func testANameIsNotKeptAcrossAPause() async throws {
        let (model, machine) = try fixture()
        await machine.set(load: 12, cpu: 60)
        await refresh(model, times: 2)
        XCTAssertNotNil(model.cpuCause)
        model.paused = true
        XCTAssertNil(model.cpuCause)
    }

    /// A benchmark's own load is no news, and sampling would slow it down.
    func testNothingIsSampledDuringABenchmark() async throws {
        let (model, machine) = try fixture()
        model.suppressResourceAlerts = true
        await machine.set(load: 20, cpu: 100)
        await refresh(model, times: 100)
        let samples = await machine.processSamples
        XCTAssertEqual(samples, 0)
        XCTAssertEqual(sent, [])
    }

    func testAVisibleListAnswersWithoutAnotherSample() async throws {
        let (model, machine) = try fixture()
        model.menuBarProcessesWanted = true
        model.menuBarCPUUsersWanted = true
        await refreshUntilTheAlertIsDue(model, machine)
        let samples = await machine.processSamples
        XCTAssertEqual(samples, 61, "the list's own, one per refresh")
        XCTAssertEqual(sent.count, 1, "nothing to wait for")
        XCTAssertEqual(model.cpuCause?.subject, "tsc")
    }
}
