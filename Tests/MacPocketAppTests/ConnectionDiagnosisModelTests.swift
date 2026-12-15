import MacPocketCore
import XCTest
@testable import MacPocketApp

/// The shared diagnosis: one measurement at a time, joined by every caller, and the automatic run's gates. No test
/// pings anything; the measurement is a stand-in that waits until the test releases it.
@MainActor
final class ConnectionDiagnosisModelTests: XCTestCase {
    private let healthy = ConnectionMeasurement(
        hasLink: true, gateway: "192.168.1.1", router: ConnectionProbe(milliseconds: 3, loss: 0),
        internet: ConnectionProbe(milliseconds: 14, loss: 0), dns: ConnectionProbe(milliseconds: 22, loss: 0), wifiRSSI: -48)

    /// Counts measurements and holds each one until `release()`. Records whether the measuring task was cancelled
    /// by then, as the real pings would stop (`BoundedProcess` kills them on cancellation).
    @MainActor private final class GatedMeasure {
        private(set) var calls = 0
        private(set) var sawCancellation = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func measure(_ result: ConnectionMeasurement) async -> ConnectionMeasurement {
            calls += 1
            await withCheckedContinuation { waiting.append($0) }
            if Task.isCancelled { sawCancellation = true }
            return result
        }
        func release() {
            let pending = waiting
            waiting = []
            pending.forEach { $0.resume() }
        }
        var isWaiting: Bool { !waiting.isEmpty }
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
    }

    func testConcurrentRunsShareOneMeasurementAndBothSeeTheResult() async {
        let gate = GatedMeasure()
        let result = healthy
        let model = ConnectionDiagnosisModel(measure: { await gate.measure(result) })
        let first = Task { await model.run(); return model.measurement }
        await settle { gate.isWaiting }
        XCTAssertTrue(model.running)
        // ⌘R, the page's automatic run and a Shortcut arriving mid-run join the same measurement.
        let second = Task { await model.run(); return model.measurement }
        let automatic = Task { await model.runIfDue(visible: true) }
        await settle { false }
        gate.release()
        let firstSaw = await first.value
        let secondSaw = await second.value
        await automatic.value
        XCTAssertEqual(gate.calls, 1)
        XCTAssertEqual(firstSaw, result)
        XCTAssertEqual(secondSaw, result, "a caller that joined must not read an empty result")
        XCTAssertFalse(model.running)
    }

    func testCancelledCallerDoesNotCancelTheMeasurement() async {
        let gate = GatedMeasure()
        let result = healthy
        let model = ConnectionDiagnosisModel(measure: { await gate.measure(result) })
        // The page's task is cancelled when its tab is rebuilt; a waiting Shortcut still gets the result.
        let page = Task { await model.runIfDue(visible: true) }
        await settle { gate.isWaiting }
        page.cancel()
        let shortcut = Task { await model.run(); return model.measurement }
        await settle { false }
        gate.release()
        await page.value
        let shortcutSaw = await shortcut.value
        XCTAssertEqual(shortcutSaw, result)
        XCTAssertEqual(gate.calls, 1)
        XCTAssertFalse(gate.sawCancellation, "the measurement must outlive the page task that started it")
    }

    func testAutomaticRunMeasuresAgainOnAnotherNetwork() async {
        var calls = 0
        let result = healthy
        let model = ConnectionDiagnosisModel(measure: { calls += 1; return result })
        await model.runIfDue(visible: true, network: "en0|192.168.1.20|direct")
        await model.runIfDue(visible: true, network: "en0|192.168.1.20|direct")
        XCTAssertEqual(calls, 1)
        await model.runIfDue(visible: true, network: "en0|10.0.0.7|direct")
        XCTAssertEqual(calls, 2, "joined another network")
        await model.run()
        await model.runIfDue(visible: true, network: "en0|10.0.0.8|direct")
        XCTAssertEqual(calls, 3, "a run without a known network counts as fresh, not as a change")
    }

    func testAutomaticRunHappensOncePerSessionUntilTheResultIsStale() async {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var calls = 0
        let result = healthy
        let model = ConnectionDiagnosisModel(measure: { calls += 1; return result }, now: { clock })
        await model.runIfDue(visible: false)
        XCTAssertEqual(calls, 0, "a hidden window sends no pings")
        await model.runIfDue(visible: true)
        XCTAssertEqual(calls, 1, "first visible entry")
        XCTAssertEqual(model.measuredAt, clock)
        clock.addTimeInterval(60)
        await model.runIfDue(visible: true)
        XCTAssertEqual(calls, 1, "re-entering the tab with a fresh result")
        clock.addTimeInterval(ConnectionAutoDiagnosis.staleAfter)
        await model.runIfDue(visible: true)
        XCTAssertEqual(calls, 2, "stale result")
        await model.run()
        XCTAssertEqual(calls, 3, "the button always measures")
    }

    func testAutomaticRunsCanBeTurnedOffForScriptedLaunches() async {
        var calls = 0
        let result = healthy
        let model = ConnectionDiagnosisModel(measure: { calls += 1; return result })
        model.automaticRunsEnabled = false
        await model.runIfDue(visible: true)
        XCTAssertEqual(calls, 0)
        XCTAssertNil(model.measurement)
        await model.run()
        XCTAssertEqual(calls, 1, "a click still measures")
    }
}
